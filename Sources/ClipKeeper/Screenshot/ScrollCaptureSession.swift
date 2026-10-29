import AppKit
import Carbon.HIToolbox
import ClipKeeperCore
import os
import SwiftUI

enum ScrollCaptureOutcome {
    case cancelled
    case image(CGImage)
    case failed(Error)
}

/// Giữ `ScrollStitcher` (struct, nặng CPU) trong một actor: `add`/`makeImage` chạy ngoài main actor, tuần tự.
private actor StitchWorker {
    private var stitcher: ScrollStitcher

    init(ignoredTrailingColumns: Int) {
        stitcher = ScrollStitcher(ignoredTrailingColumns: ignoredTrailingColumns)
    }

    func add(_ frame: CGImage) -> (result: ScrollStitcher.AddResult, height: Int) {
        let result = stitcher.add(frame)
        return (result, stitcher.height)
    }

    func makeImage() -> CGImage? { stitcher.makeImage() }
}

@MainActor
private final class ScrollHUDModel: ObservableObject {
    static let slowDownHint = "Cuộn chậm lại"
    static let scrollBackHint = "Cuộn ngược lên một chút"
    static let allHints = [slowDownHint, scrollBackHint]

    @Published var height = 0
    @Published var hint: String?
    var onDone: () -> Void = {}
    var onCancel: () -> Void = {}
}

private struct ScrollHUDView: View {
    @ObservedObject var model: ScrollHUDModel

    private static func status(_ pixels: String) -> String {
        "Đang chụp cuộn — cuộn xuống từ từ · \(pixels) px"
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.down.to.line").foregroundStyle(Theme.accent)
            // Panel chỉ đo kích thước một lần lúc mở: giữ sẵn chỗ cho số px dài nhất và dòng nhắc dài nhất
            // (bản ẩn trong ZStack) để chữ không bị cắt khi px tăng / nhắc hiện ra.
            VStack(alignment: .leading, spacing: 1) {
                ZStack(alignment: .leading) {
                    Text(Self.status("00000")).hidden()
                    Text(Self.status("\(model.height)"))
                }
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                ZStack(alignment: .leading) {
                    ForEach(ScrollHUDModel.allHints, id: \.self) { Text($0).hidden() }
                    Text(model.hint ?? "").foregroundStyle(.orange)
                }
                .font(.system(size: 11))
            }
            Button("Huỷ (Esc)") { model.onCancel() }.buttonStyle(.plain).foregroundStyle(.secondary)
            Button("Xong (↩)") { model.onDone() }
                .buttonStyle(.borderedProminent).tint(Theme.accent).controlSize(.small)
        }
        .font(.system(size: 12))
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(VisualEffectBackground(material: .hudWindow))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

private struct ScrollBorderView: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 2).strokeBorder(Theme.accent, lineWidth: 2).padding(1)
    }
}

/// Phiên chụp cuộn: viền + HUD, chụp vùng ~6 lần/giây rồi ghép. `onFinish` gọi đúng một lần, sau khi
/// viền/HUD/timer/monitor đã gỡ hết.
@MainActor
final class ScrollCaptureSession {
    private static let interval: TimeInterval = 0.16
    private static let borderOutset: CGFloat = 4
    private static let hintDuration: Duration = .milliseconds(1500)
    private static let maxConsecutiveFailures = 5
    /// Kẹt ở `.noMatch` lâu hơn mức này: khung đã vượt quá xa khung trước, phải cuộn ngược lại.
    private static let stuckThreshold: Duration = .seconds(1)
    /// Dải mép phải (điểm) bỏ khỏi phép so khớp — thanh cuộn overlay chạy theo trang.
    private static let scrollbarStripWidth: CGFloat = 16
    private static let returnKeyCode = UInt32(kVK_Return)
    private static let keypadEnterKeyCode = UInt32(kVK_ANSI_KeypadEnter)
    private static let escapeKeyCode = UInt32(kVK_Escape)

    private let screen: NSScreen
    private let rect: CGRect
    private let logger = Logger(subsystem: "com.clipkeeper", category: "screenshot")
    private let worker: StitchWorker
    private let model = ScrollHUDModel()
    private var borderPanel: NSPanel?
    private var hudPanel: KeyablePanel?
    private var timer: Timer?
    private let hotkeys: HotkeyCenter
    private var hotkeyTokens: [UInt32] = []
    private var tickTask: Task<Void, Never>?
    private var hintTask: Task<Void, Never>?
    private var isTicking = false
    private var isEnded = false
    private var isCancelled = false
    private var failures = 0
    private var lastError: Error?
    /// Thời điểm bắt đầu chuỗi `.noMatch` liên tiếp (nil khi khớp bình thường).
    private var noMatchSince: ContinuousClock.Instant?
    private var onFinish: ((ScrollCaptureOutcome) -> Void)?

    init(screen: NSScreen, rect: CGRect, hotkeys: HotkeyCenter, onFinish: @escaping (ScrollCaptureOutcome) -> Void) {
        self.screen = screen
        self.rect = rect
        self.hotkeys = hotkeys
        self.onFinish = onFinish
        worker = StitchWorker(ignoredTrailingColumns: Int((Self.scrollbarStripWidth * screen.backingScaleFactor).rounded()))
    }

    func start() {
        let selection = PinGeometry.globalFrame(of: rect, inScreen: screen.frame)
        showBorder(around: selection)
        showHUD(below: selection)
        installHotkeys()
        model.onDone = { [weak self] in self?.finish() }
        model.onCancel = { [weak self] in self?.cancel() }
        let timer = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        tick() // khung đầu tiên ngay
    }

    // MARK: - Kết thúc

    func cancel() {
        guard !isEnded else { return }
        isCancelled = true
        teardown()
        complete(.cancelled)
    }

    func finish() {
        guard !isEnded else { return }
        let pending = tickTask // lượt chụp+ghép đang chạy: chờ xong để không mất khung cuối
        teardown()
        Task {
            await pending?.value
            if let image = await worker.makeImage() {
                complete(.image(image))
            } else {
                complete(.failed(lastError ?? ScreenCaptureError.noImage))
            }
        }
    }

    private func complete(_ outcome: ScrollCaptureOutcome) {
        let callback = onFinish
        onFinish = nil
        callback?(outcome)
    }

    /// Gỡ timer, monitor, panel — gọi trên mọi đường kết thúc.
    private func teardown() {
        isEnded = true
        timer?.invalidate()
        timer = nil
        hintTask?.cancel()
        hintTask = nil
        hotkeyTokens.forEach { hotkeys.unregisterTemporary($0) }
        hotkeyTokens.removeAll()
        model.onDone = {}
        model.onCancel = {}
        for panel in [borderPanel, hudPanel] {
            panel?.orderOut(nil)
            panel?.contentView = nil
        }
        borderPanel = nil
        hudPanel = nil
    }

    // MARK: - Chụp + ghép

    private func tick() {
        guard !isEnded, !isTicking else { return }
        isTicking = true
        tickTask = Task {
            defer { isTicking = false }
            do {
                let frame = try await ScreenCapturer.captureRect(rect, on: screen)
                // Đã huỷ thì bỏ khung; đang "Xong" (isEnded nhưng chưa huỷ) thì vẫn ghép nốt.
                guard !isCancelled else { return }
                failures = 0
                let (result, height) = await worker.add(frame)
                guard !isCancelled, !isEnded else { return }
                model.height = height
                handle(result)
            } catch {
                guard !isEnded else { return }
                failures += 1
                lastError = error
                logger.error("Chụp cuộn lỗi: \(error.localizedDescription, privacy: .public)")
                if failures >= Self.maxConsecutiveFailures {
                    teardown()
                    complete(.failed(error))
                }
            }
        }
    }

    private func handle(_ result: ScrollStitcher.AddResult) {
        switch result {
        case .first, .appended, .unchanged:
            noMatchSince = nil
        case .noMatch:
            showHint(noMatchHint())
        case .reachedLimit:
            finish()
        }
    }

    /// Mới lệch: nhắc cuộn chậm; kẹt quá `stuckThreshold`: khung đã vượt xa, nhắc cuộn ngược lên.
    private func noMatchHint() -> String {
        let now = ContinuousClock.now
        guard let since = noMatchSince else {
            noMatchSince = now
            return ScrollHUDModel.slowDownHint
        }
        return now - since > Self.stuckThreshold ? ScrollHUDModel.scrollBackHint : ScrollHUDModel.slowDownHint
    }

    private func showHint(_ text: String) {
        model.hint = text
        hintTask?.cancel()
        hintTask = Task { [weak self] in
            try? await Task.sleep(for: Self.hintDuration)
            guard !Task.isCancelled else { return }
            self?.model.hint = nil
        }
    }

    // MARK: - Phím

    /// ↩ / Enter (bàn phím số) / Esc là phím tắt Carbon tạm trong suốt phiên: bị nuốt (app bên dưới không nhận), không cần Accessibility,
    /// và HUD không cần giữ key nên Space/PgDn/mũi tên vẫn cuộn trang bên dưới.
    private func installHotkeys() {
        let bindings: [(UInt32, () -> Void)] = [
            (Self.returnKeyCode, { [weak self] in self?.finish() }),
            (Self.keypadEnterKeyCode, { [weak self] in self?.finish() }),
            (Self.escapeKeyCode, { [weak self] in self?.cancel() }),
        ]
        for (code, handler) in bindings {
            if let token = hotkeys.registerTemporary(keyCode: code, handler: handler) { hotkeyTokens.append(token) }
        }
    }

    // MARK: - Panel

    private func showBorder(around selection: CGRect) {
        let panel = NSPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.setFrame(selection.insetBy(dx: -Self.borderOutset, dy: -Self.borderOutset), display: false)
        panel.animationBehavior = .none // viền hiện tức thì, không phóng to
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.ignoresMouseEvents = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.contentView = NSHostingView(rootView: ScrollBorderView())
        panel.orderFrontRegardless()
        borderPanel = panel
    }

    private func showHUD(below selection: CGRect) {
        let hosting = NSHostingView(rootView: ScrollHUDView(model: model))
        let size = hosting.fittingSize
        let outset = selection.insetBy(dx: -Self.borderOutset, dy: -Self.borderOutset)
        let frame = ScrollHUDPlacement.frame(selection: outset, size: size, visible: screen.visibleFrame)
        let panel = KeyablePanel(
            contentRect: frame, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        panel.setFrame(frame, display: false)
        panel.animationBehavior = .none
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.contentView = hosting
        panel.orderFrontRegardless()
        hudPanel = panel
    }
}
