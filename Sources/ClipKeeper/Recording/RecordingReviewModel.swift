import AVFoundation
import ClipKeeperCore
import Observation
import OSLog

/// Trạng thái cửa sổ "Xem lại video": bản sửa + lịch sử hoàn tác, đầu phát, trạng thái xuất.
///
/// Mọi thay đổi bản sửa đi qua `apply` / `undo` / `redo` → dựng lại bản xem trước (debounce `rebuildDelay`)
/// và gọi `onEditChanged`. Đầu phát lưu theo thời gian *bản xem trước* (`playheadOutput`); quy về bản thô
/// bằng `playheadSource`. Crop không áp vào bản xem trước — Task 9 vẽ lớp tối khi `isCropping`.
@MainActor
@Observable
final class RecordingReviewModel {
    private static let rebuildDelay: Duration = .milliseconds(200)
    private static let observeInterval = CMTime(value: 1, timescale: 30)
    private static let seekTimescale: CMTimeScale = 600
    /// Đầu phát cách cuối ít hơn mức này (giây) thì bấm Phát chạy lại từ đầu.
    private static let endTolerance = 0.05

    @ObservationIgnored let asset: AVURLAsset
    @ObservationIgnored let player = AVPlayer()

    // MARK: Bản sửa

    private var history: EditHistory<RecordingEdit>
    private(set) var edit: RecordingEdit
    /// Đoạn đang chọn (chỉ số trong `edit.segments`); tự bỏ khi không còn hợp lệ.
    var selectedSegment: Int?
    /// Đang chỉnh khung crop trên hình (Task 9 vẽ lớp phủ).
    var isCropping = false
    var canUndo: Bool { history.canUndo }
    var canRedo: Bool { history.canRedo }
    @ObservationIgnored var onEditChanged: (() -> Void)?

    // MARK: Phát

    /// Bản sửa ứng với item đang phát (khác `edit` trong lúc chờ dựng lại).
    private(set) var previewEdit: RecordingEdit
    private(set) var isPlaying = false
    /// Vị trí đầu phát (giây) trên bản xem trước.
    private(set) var playheadOutput: Double = 0
    private(set) var previewError: String?
    private var isScrubbing = false
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var rebuildTask: Task<Void, Never>?
    @ObservationIgnored private let logger = Logger(subsystem: "com.clipkeeper", category: "recording-review")

    // MARK: Xuất

    var format: VideoFormat { didSet { if format != oldValue { onFormatChanged?(format) } } }
    var isExporting = false
    var exportProgress: Double = 0
    @ObservationIgnored var onFormatChanged: ((VideoFormat) -> Void)?
    @ObservationIgnored var onSave: (() -> Void)?
    @ObservationIgnored var onCancelExport: (() -> Void)?

    init(asset: AVURLAsset, edit: RecordingEdit, format: VideoFormat = .mp4) {
        self.asset = asset
        self.edit = edit
        self.previewEdit = edit
        self.history = EditHistory(edit)
        self.format = format
        player.actionAtItemEnd = .pause
    }

    // MARK: - Hoàn tác

    /// Áp thay đổi lên bản sửa; không đổi gì thì không ghi lịch sử. Ghi mới xoá nhánh làm lại.
    func apply(_ change: (inout RecordingEdit) -> Void) {
        var next = edit
        change(&next)
        guard history.record(next) else { return }
        editDidChange()
    }

    func undo() {
        guard history.undo() else { return }
        editDidChange()
    }

    func redo() {
        guard history.redo() else { return }
        editDidChange()
    }

    private func editDidChange() {
        edit = history.current
        if let selected = selectedSegment, !edit.segments.indices.contains(selected) { selectedSegment = nil }
        scheduleRebuild()
        onEditChanged?()
    }

    // MARK: - Lệnh sửa (thanh công cụ / phím)

    /// Đoạn chịu tác động của Xoá đoạn / Tốc độ: đoạn đang chọn, nếu không có thì đoạn dưới đầu phát.
    var targetSegment: Int? {
        selectedSegment ?? edit.segmentIndex(at: playheadSource)
    }

    var targetSegmentSpeed: PlaybackSpeed? {
        targetSegment.map { edit.segments[$0].speed }
    }

    var isTargetRemoved: Bool {
        targetSegment.map { edit.segments[$0].isRemoved } ?? false
    }

    func splitAtPlayhead() {
        let time = playheadSource
        guard let index = edit.segmentIndex(at: time) else { return }
        var didSplit = false
        apply { didSplit = $0.split(at: time) }
        // Chia đoạn đứng trước đoạn đang chọn thì chỉ số của đoạn đang chọn tăng 1.
        if didSplit, let selected = selectedSegment, selected > index { selectedSegment = selected + 1 }
    }

    /// Nút Xoá đoạn / Khôi phục đoạn: đảo trạng thái xoá của đoạn đích.
    func toggleRemoveTarget() {
        guard let index = targetSegment else { return }
        let isRemoved = !edit.segments[index].isRemoved
        apply { $0.setRemoved(isRemoved, segmentAt: index) }
    }

    /// Phím ⌫: đoạn đang chọn thì đảo trạng thái xoá; đoạn dưới đầu phát thì chỉ xoá (không bao giờ khôi phục) —
    /// trong lúc chờ dựng lại, đầu phát vẫn nằm trong đoạn vừa xoá nên đảo sẽ khôi phục nhầm.
    func deleteTarget() {
        if selectedSegment != nil { return toggleRemoveTarget() }
        guard let index = targetSegment else { return }
        apply { $0.setRemoved(true, segmentAt: index) }
    }

    func setTargetSpeed(_ speed: PlaybackSpeed) {
        guard let index = targetSegment else { return }
        apply { $0.setSpeed(speed, segmentAt: index) }
    }

    func removeCrop() {
        isCropping = false
        apply { $0.setCrop(nil) }
    }

    // MARK: - Phát

    var previewDuration: Double { previewEdit.outputDuration }
    var playheadSource: Double { previewEdit.sourceTime(forOutput: playheadOutput) }

    /// Dựng bản xem trước đầu tiên và bắt đầu theo dõi đầu phát.
    func start() {
        guard timeObserver == nil else { return }
        timeObserver = player.addPeriodicTimeObserver(forInterval: Self.observeInterval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.playerTimeChanged(time) }
        }
        rebuildTask = Task { [weak self] in await self?.rebuildPreview() }
    }

    /// Dừng phát, bỏ item và observer. Gọi khi đóng cửa sổ.
    func teardown() {
        rebuildTask?.cancel()
        rebuildTask = nil
        player.pause()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        player.replaceCurrentItem(with: nil)
        isPlaying = false
    }

    func togglePlay() {
        guard player.currentItem != nil else { return }
        if player.rate != 0 {
            pause()
            return
        }
        if playheadOutput >= previewDuration - Self.endTolerance { seek(toOutput: 0) }
        player.play()
        isPlaying = true
    }

    func pause() {
        player.pause()
        isPlaying = false
    }

    func seek(toOutput time: Double) {
        let clamped = min(max(time, 0), previewDuration)
        playheadOutput = clamped
        player.seek(to: CMTime(seconds: clamped, preferredTimescale: Self.seekTimescale),
                    toleranceBefore: .zero, toleranceAfter: .zero)
    }

    /// Tua tới mốc trên bản thô; mốc bị cắt/xoá thì tới phần giữ lại kế tiếp.
    func seek(toSource time: Double) {
        seek(toOutput: previewEdit.nearestOutputTime(forSource: time))
    }

    /// Đang kéo thanh tua: observer không ghi đè đầu phát.
    func setScrubbing(_ scrubbing: Bool) {
        isScrubbing = scrubbing
    }

    private func playerTimeChanged(_ time: CMTime) {
        isPlaying = player.rate != 0
        guard !isScrubbing, time.isNumeric else { return }
        playheadOutput = min(max(time.seconds, 0), previewDuration)
    }

    // MARK: - Dựng bản xem trước

    private func scheduleRebuild() {
        rebuildTask?.cancel()
        rebuildTask = Task { [weak self] in
            try? await Task.sleep(for: Self.rebuildDelay)
            guard !Task.isCancelled else { return }
            await self?.rebuildPreview()
        }
    }

    /// Dựng item mới cho `edit` hiện tại, giữ đầu phát ở cùng mốc trên bản thô và giữ trạng thái đang phát.
    private func rebuildPreview() async {
        let target = edit
        // Hoàn tác về đúng bản đang phát: không cần dựng lại.
        if target == previewEdit, player.currentItem != nil, previewError == nil { return }
        guard !target.isEmpty else {
            pause()
            player.replaceCurrentItem(with: nil)
            previewEdit = target
            playheadOutput = 0
            previewError = nil
            return
        }
        do {
            let preview = try await VideoExporter.makePreview(asset: asset, edit: target)
            // Bản sửa đã đổi tiếp trong lúc dựng → lần dựng sau sẽ thay.
            guard !Task.isCancelled, target == edit else { return }
            // Đọc sau khi dựng xong: tua / Space trong lúc dựng không bị ghi đè.
            let source = playheadSource
            let wasPlaying = player.rate != 0
            let item = AVPlayerItem(asset: preview.composition)
            item.audioTimePitchAlgorithm = .spectral
            player.replaceCurrentItem(with: item)
            previewEdit = target
            previewError = nil
            seek(toOutput: target.nearestOutputTime(forSource: source))
            if wasPlaying { player.play() }
            isPlaying = wasPlaying
        } catch {
            guard !Task.isCancelled else { return }
            logger.error("Dựng bản xem trước lỗi: \(error.localizedDescription, privacy: .public)")
            pause()
            player.replaceCurrentItem(with: nil)
            previewError = error.localizedDescription
        }
    }

    // MARK: - Lưu

    /// GIF dài quá `GifPlan.maxDuration` thì không lưu được.
    var isGifTooLong: Bool { format == .gif && edit.outputDuration > GifPlan.maxDuration }
    var canSave: Bool { !edit.isEmpty && !isExporting && !isGifTooLong }
}
