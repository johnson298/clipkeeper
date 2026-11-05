import AVFoundation
import ClipKeeperCore
import OSLog
import SwiftUI

/// Thanh thời gian của cửa sổ xem lại — trục là thời gian **bản thô**.
///
/// Dải ảnh thu nhỏ · đoạn bị xoá gạch chéo đỏ nhạt · nhãn tốc độ · viền vàng đoạn đang chọn · vạch trắng ranh giới
/// đoạn · hai tay nắm cắt vàng (ngoài vùng giữ lại tối đi) · đầu phát trắng có núm.
/// Kéo đầu phát (hoặc kéo trên dải) → tua; click đoạn → chọn / bỏ chọn; kéo tay nắm cắt → xem trước, thả mới `apply`.
struct RecordingTimelineView: View {
    let model: RecordingReviewModel

    static let height: CGFloat = 64
    /// Lề hai bên, đủ chỗ cho tay nắm cắt khi cắt ở 0 / cuối.
    private static let inset: CGFloat = 12
    private static let handleWidth: CGFloat = 10
    /// Khoảng trên/dưới dải ảnh cho núm đầu phát.
    private static let knobPadding: CGFloat = 6
    private static let knobRadius: CGFloat = 5
    private static let thumbnailSpacing: CGFloat = 80
    /// Kéo quá mức này (pt) trên dải thì thành tua thay vì click.
    private static let clickSlop: CGFloat = 3

    private enum DragKind: Equatable {
        /// `offset` = mốc cắt − mốc dưới con trỏ lúc bấm, để tay nắm không nhảy tới con trỏ.
        case trim(isStart: Bool, offset: Double, startX: CGFloat, hasMoved: Bool)
        case playhead
        case pendingClick(startX: CGFloat)
    }

    @State private var thumbnails = TimelineThumbnails()
    /// Bản sửa xem trước khi đang kéo tay nắm cắt.
    @State private var draft: RecordingEdit?
    @State private var drag: DragKind?

    var body: some View {
        GeometryReader { proxy in
            let scale = TimelineScale(duration: model.edit.sourceDuration, totalWidth: proxy.size.width,
                                      inset: Self.inset)
            let snapshot = Snapshot(edit: draft ?? model.edit, selected: model.selectedSegment,
                                    playhead: model.playheadSource, thumbnailCount: thumbnails.times.count,
                                    images: thumbnails.images)
            Canvas { context, size in
                Self.draw(snapshot, scale: scale, in: &context, size: size)
            }
            .contentShape(Rectangle())
            .gesture(dragGesture(scale: scale))
            .task(id: ThumbnailRequest(times: scale.thumbnailTimes(spacing: Self.thumbnailSpacing),
                                       height: proxy.size.height)) {
                await loadThumbnails(scale: scale, height: proxy.size.height)
            }
        }
        .frame(height: Self.height)
        .help("Kéo đầu phát để tua · click đoạn để chọn · kéo tay nắm vàng để cắt đầu/cuối")
    }

    private func loadThumbnails(scale: TimelineScale, height: CGFloat) async {
        let times = scale.thumbnailTimes(spacing: Self.thumbnailSpacing)
        guard !times.isEmpty else { return }
        let tileWidth = scale.width / CGFloat(times.count)
        let stripHeight = height - 2 * Self.knobPadding
        // Ảnh cho màn Retina; ô hẹp hơn ảnh nên lấy theo cạnh lớn hơn để phủ kín.
        let side = max(tileWidth, stripHeight) * 2
        await thumbnails.load(asset: model.asset, times: times, maximumSize: CGSize(width: side, height: side))
    }

    // MARK: - Kéo / click

    private func dragGesture(scale: TimelineScale) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if drag == nil { beginDrag(at: value.startLocation.x, scale: scale) }
                continueDrag(to: value.location.x, scale: scale)
            }
            .onEnded { value in
                endDrag(at: value.location.x, scale: scale)
            }
    }

    private func beginDrag(at x: CGFloat, scale: TimelineScale) {
        let edit = model.edit
        let target = scale.hitTarget(at: x, playhead: model.playheadSource, trimStart: edit.trimStart,
                                     trimEnd: edit.trimEnd, handleWidth: Self.handleWidth)
        switch target {
        case .trimStart, .trimEnd:
            let isStart = target == .trimStart
            let trimTime = isStart ? edit.trimStart : edit.trimEnd
            drag = .trim(isStart: isStart, offset: trimTime - scale.time(at: x), startX: x, hasMoved: false)
        case .playhead:
            drag = .playhead
            model.setScrubbing(true)
        case .strip:
            drag = .pendingClick(startX: x)
        }
    }

    private func continueDrag(to x: CGFloat, scale: TimelineScale) {
        let time = scale.time(at: x)
        switch drag {
        case let .trim(isStart, offset, startX, hasMoved):
            // Click không kéo trên tay nắm không đổi gì.
            if !hasMoved {
                guard abs(x - startX) > Self.clickSlop else { return }
                drag = .trim(isStart: isStart, offset: offset, startX: startX, hasMoved: true)
                model.pause()
                model.setScrubbing(true)
            }
            let target = time + offset
            var next = model.edit
            if isStart {
                next.setTrim(start: min(target, next.trimEnd - RecordingEdit.minimumDuration), end: next.trimEnd)
            } else {
                next.setTrim(start: next.trimStart, end: max(target, next.trimStart + RecordingEdit.minimumDuration))
            }
            draft = next
            model.seek(toSource: isStart ? next.trimStart : next.trimEnd)
        case .playhead:
            model.seek(toSource: time)
        case .pendingClick(let startX):
            guard abs(x - startX) > Self.clickSlop else { return }
            drag = .playhead
            model.setScrubbing(true)
            model.seek(toSource: time)
        case nil:
            break
        }
    }

    private func endDrag(at x: CGFloat, scale: TimelineScale) {
        defer { drag = nil }
        switch drag {
        case let .trim(_, _, _, hasMoved):
            if hasMoved {
                if let draft { model.apply { $0.setTrim(start: draft.trimStart, end: draft.trimEnd) } }
                model.setScrubbing(false)
            }
            draft = nil
        case .playhead:
            model.setScrubbing(false)
        case .pendingClick:
            let time = scale.time(at: x)
            let index = model.edit.segmentIndex(at: time)
            model.selectedSegment = index == model.selectedSegment ? nil : index
            model.seek(toSource: time)
        case nil:
            break
        }
    }

    // MARK: - Vẽ

    /// Giá trị đọc trong `body` (để Observation theo dõi) rồi mới đưa vào Canvas.
    private struct Snapshot {
        let edit: RecordingEdit
        let selected: Int?
        let playhead: Double
        let thumbnailCount: Int
        let images: [Int: CGImage]
    }

    private static let removedTint = Color(red: 1, green: 0.42, blue: 0.42)
    private static let handleTint = Color.yellow

    private static func draw(_ s: Snapshot, scale: TimelineScale, in context: inout GraphicsContext, size: CGSize) {
        let strip = CGRect(x: scale.inset, y: knobPadding, width: scale.width, height: size.height - 2 * knobPadding)
        guard strip.width > 0, strip.height > 0 else { return }
        let stripShape = Path(roundedRect: strip, cornerRadius: 4)
        context.fill(stripShape, with: .color(.black.opacity(0.85)))
        drawThumbnails(s, in: strip, clip: stripShape, context: &context)

        func span(_ start: Double, _ end: Double) -> CGRect {
            let minX = scale.x(for: start)
            return CGRect(x: minX, y: strip.minY, width: max(scale.x(for: end) - minX, 0), height: strip.height)
        }

        for segment in s.edit.segments {
            let rect = span(segment.start, segment.end)
            if segment.isRemoved { drawRemoved(rect, context: &context) }
            if segment.speed != .normal { drawSpeedLabel(segment.speed.title, in: rect, context: &context) }
        }
        for segment in s.edit.segments.dropFirst() {
            let x = scale.x(for: segment.start)
            var tick = Path()
            tick.move(to: CGPoint(x: x, y: strip.minY))
            tick.addLine(to: CGPoint(x: x, y: strip.maxY))
            context.stroke(tick, with: .color(.white.opacity(0.9)), lineWidth: 1.5)
        }

        // Ngoài vùng cắt tối đi.
        let startX = scale.x(for: s.edit.trimStart), endX = scale.x(for: s.edit.trimEnd)
        context.fill(Path(CGRect(x: strip.minX, y: strip.minY, width: startX - strip.minX, height: strip.height)),
                     with: .color(.black.opacity(0.55)))
        context.fill(Path(CGRect(x: endX, y: strip.minY, width: strip.maxX - endX, height: strip.height)),
                     with: .color(.black.opacity(0.55)))

        if let selected = s.selected, s.edit.segments.indices.contains(selected) {
            let segment = s.edit.segments[selected]
            let rect = span(segment.start, segment.end).insetBy(dx: 1, dy: 1)
            context.stroke(Path(roundedRect: rect, cornerRadius: 3), with: .color(.yellow), lineWidth: 2)
        }

        drawTrimHandles(startX: startX, endX: endX, strip: strip, context: &context)
        drawPlayhead(x: scale.x(for: s.playhead), strip: strip, context: &context)
    }

    private static func drawThumbnails(_ s: Snapshot, in strip: CGRect, clip: Path, context: inout GraphicsContext) {
        guard s.thumbnailCount > 0 else { return }
        let tileWidth = strip.width / CGFloat(s.thumbnailCount)
        context.drawLayer { layer in
            layer.clip(to: clip)
            for (index, image) in s.images {
                let tile = CGRect(x: strip.minX + CGFloat(index) * tileWidth, y: strip.minY,
                                  width: tileWidth, height: strip.height)
                let fill = aspectFill(CGSize(width: image.width, height: image.height), in: tile)
                layer.drawLayer { tileLayer in
                    tileLayer.clip(to: Path(tile))
                    tileLayer.draw(Image(decorative: image, scale: 1), in: fill)
                }
            }
        }
    }

    private static func aspectFill(_ size: CGSize, in rect: CGRect) -> CGRect {
        guard size.width > 0, size.height > 0 else { return rect }
        let scale = max(rect.width / size.width, rect.height / size.height)
        let fitted = CGSize(width: size.width * scale, height: size.height * scale)
        return CGRect(x: rect.midX - fitted.width / 2, y: rect.midY - fitted.height / 2,
                      width: fitted.width, height: fitted.height)
    }

    private static func drawRemoved(_ rect: CGRect, context: inout GraphicsContext) {
        guard rect.width > 0 else { return }
        context.drawLayer { layer in
            layer.clip(to: Path(rect))
            layer.fill(Path(rect), with: .color(removedTint.opacity(0.35)))
            var hatch = Path()
            let step: CGFloat = 7
            var x = rect.minX - rect.height
            while x < rect.maxX {
                hatch.move(to: CGPoint(x: x, y: rect.maxY))
                hatch.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
                x += step
            }
            layer.stroke(hatch, with: .color(removedTint.opacity(0.8)), lineWidth: 1.5)
        }
    }

    private static func drawSpeedLabel(_ title: String, in rect: CGRect, context: inout GraphicsContext) {
        let text = context.resolve(Text(title).font(.caption2.weight(.bold)).foregroundColor(.white))
        let size = text.measure(in: rect.size)
        let badge = CGRect(x: rect.minX + 4, y: rect.minY + 4, width: size.width + 8, height: size.height + 2)
        guard badge.maxX <= rect.maxX - 2 else { return }
        context.fill(Path(roundedRect: badge, cornerRadius: badge.height / 2), with: .color(.black.opacity(0.65)))
        context.draw(text, at: CGPoint(x: badge.midX, y: badge.midY))
    }

    private static func drawTrimHandles(startX: CGFloat, endX: CGFloat, strip: CGRect, context: inout GraphicsContext) {
        // Viền trên/dưới nối hai tay nắm.
        var bars = Path()
        bars.move(to: CGPoint(x: startX, y: strip.minY + 1))
        bars.addLine(to: CGPoint(x: endX, y: strip.minY + 1))
        bars.move(to: CGPoint(x: startX, y: strip.maxY - 1))
        bars.addLine(to: CGPoint(x: endX, y: strip.maxY - 1))
        context.stroke(bars, with: .color(handleTint), lineWidth: 2)

        for (x, isLeading) in [(startX - handleWidth, true), (endX, false)] {
            let rect = CGRect(x: x, y: strip.minY, width: handleWidth, height: strip.height)
            let shape = UnevenRoundedRectangle(
                topLeadingRadius: isLeading ? 4 : 0, bottomLeadingRadius: isLeading ? 4 : 0,
                bottomTrailingRadius: isLeading ? 0 : 4, topTrailingRadius: isLeading ? 0 : 4)
            context.fill(shape.path(in: rect), with: .color(handleTint))
            var grip = Path()
            grip.move(to: CGPoint(x: rect.midX, y: rect.midY - 7))
            grip.addLine(to: CGPoint(x: rect.midX, y: rect.midY + 7))
            context.stroke(grip, with: .color(.black.opacity(0.55)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }
    }

    private static func drawPlayhead(x: CGFloat, strip: CGRect, context: inout GraphicsContext) {
        var line = Path()
        line.move(to: CGPoint(x: x, y: strip.minY))
        line.addLine(to: CGPoint(x: x, y: strip.maxY + knobPadding))
        context.stroke(line, with: .color(.black.opacity(0.4)), lineWidth: 4)
        context.stroke(line, with: .color(.white), lineWidth: 2)
        let knob = CGRect(x: x - knobRadius, y: strip.minY - knobRadius, width: knobRadius * 2, height: knobRadius * 2)
        context.fill(Path(ellipseIn: knob), with: .color(.white))
        context.stroke(Path(ellipseIn: knob), with: .color(.black.opacity(0.4)), lineWidth: 1)
    }
}

/// Khoá cho `.task(id:)`: đổi số ô / chiều cao thì sinh lại ảnh.
private struct ThumbnailRequest: Equatable {
    let times: [Double]
    let height: CGFloat
}

/// Sinh ảnh thu nhỏ cho thanh thời gian bằng `AVAssetImageGenerator` (giải mã ngoài luồng chính).
/// Task bị huỷ (đổi cỡ, đóng cửa sổ) thì huỷ mọi lần sinh ảnh đang chờ.
@MainActor
@Observable
final class TimelineThumbnails {
    /// Đợi cỡ thanh ổn định (đang kéo giãn cửa sổ) rồi mới sinh ảnh.
    private static let settleDelay: Duration = .milliseconds(150)
    private static let timescale: CMTimeScale = 600

    private(set) var times: [Double] = []
    private(set) var images: [Int: CGImage] = [:]
    @ObservationIgnored private let logger = Logger(subsystem: "com.clipkeeper", category: "recording-review")

    func load(asset: AVAsset, times: [Double], maximumSize: CGSize) async {
        try? await Task.sleep(for: Self.settleDelay)
        guard !Task.isCancelled, times != self.times || images.count < times.count else { return }
        if times != self.times {
            self.times = times
            images = [:]
        }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = maximumSize
        // Ảnh thu nhỏ không cần đúng khung: cho phép lệch nửa ô để giải mã nhanh hơn.
        let spacing = times.count > 1 ? times[1] - times[0] : times.first ?? 0
        let tolerance = CMTime(seconds: spacing / 2, preferredTimescale: Self.timescale)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance

        await withTaskCancellationHandler {
            for (index, time) in times.enumerated() where images[index] == nil {
                guard !Task.isCancelled else { return }
                do {
                    let (image, _) = try await generator.image(at: CMTime(seconds: time, preferredTimescale: Self.timescale))
                    guard !Task.isCancelled, self.times == times else { return }
                    images[index] = image
                } catch {
                    guard !Task.isCancelled else { return }
                    // Một ô lỗi chỉ để trống; ghi log để biết nếu cả dải không có ảnh.
                    logger.error("Không tạo được ảnh thu nhỏ ở \(time, privacy: .public)s: \(error.localizedDescription, privacy: .public)")
                }
            }
        } onCancel: {
            generator.cancelAllCGImageGeneration()
        }
    }
}
