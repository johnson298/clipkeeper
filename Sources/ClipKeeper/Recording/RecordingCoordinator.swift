import AppKit
import Carbon.HIToolbox
import ClipKeeperCore
import OSLog

/// Điều phối một phiên quay màn hình (⌥⌘7): thanh chuẩn bị + bộ chọn vùng → đếm ngược → quay (viền + HUD) → chốt file.
///
/// Trạng thái: `idle → setup → countdown → starting → recording → finishing → idle`. Mọi đường thoát (huỷ, lỗi,
/// dừng, luồng tự dừng) đều về `idle` qua `tearDownSetup()` / `endSession()`.
@available(macOS 15.0, *)
@MainActor
final class RecordingCoordinator {
    private enum Phase { case idle, setup, countdown, starting, recording, finishing }

    /// Nguồn đã chọn ở thanh chuẩn bị, chốt lúc có vùng quay.
    private struct Sources {
        let systemAudio: Bool
        let microphone: Bool
        /// nil = micro mặc định.
        let microphoneID: String?
        let camera: Bool
    }

    private static let hudRefreshInterval: Duration = .milliseconds(500)
    /// Huỷ bản quay dài hơn mức này (giây) thì hỏi lại.
    private static let confirmCancelAfter: TimeInterval = 5
    private static let escapeKeyCode = UInt32(kVK_Escape)
    private static let confirmKeyCodes = [UInt32(kVK_Return), UInt32(kVK_ANSI_KeypadEnter)]
    /// Chốt / huỷ file quá lâu (writer treo…) thì bỏ phiên để coordinator không kẹt ở `finishing`; file chốt
    /// xong sau đó vẫn được mở để xem lại.
    private static let finishTimeout: Duration = .seconds(10)

    private let prefs: Preferences
    private let hotkeys: HotkeyCenter
    private let onRecorded: (URL) -> Void
    private let logger = Logger(subsystem: "com.clipkeeper", category: "recording")
    private var phase = Phase.idle
    /// Tăng mỗi phiên (`begin`): kết quả async về muộn của phiên cũ (sau timeout) không được đụng phiên mới.
    private var sessionID = 0

    // Chuẩn bị
    private let setupBar = RecordingSetupBar()
    private var setupModel: RecordingSetupModel?
    private var overlay: CaptureOverlayController?
    private var windowPicker: WindowPickerController?
    /// Tăng mỗi lần mở/đóng bộ chọn: kết quả của bộ chọn cũ (đổi chế độ, đang chụp nền dở) bị bỏ qua.
    private var selectorGeneration = 0
    /// Esc/↩ là phím tạm Carbon: chạy dù lớp phủ hay thanh chuẩn bị đang giữ bàn phím.
    private var setupKeyTokens: [UInt32] = []
    /// Đang hỏi quyền micro/camera cho phiên hiện tại; `suspendsSelector` = hộp thoại hệ thống đang mở, bộ chọn
    /// đã tạm đóng. Xoá trong `tearDownSetup` nên phiên mới không bị kẹt bởi lần hỏi của phiên cũ.
    private var pendingPermission: (model: RecordingSetupModel, suspendsSelector: Bool)?
    /// Màn hình của thanh chuẩn bị — khung camera xem trước mở ở góc phải dưới màn này.
    private var setupScreen: NSScreen?

    // Quay
    private var chrome: RecordingChrome?
    private var camera: CameraBubbleWindow?
    private var recorder: ScreenRecorder?
    private var hudModel: RecordingHUDModel?
    private var sessionTask: Task<Void, Never>?
    private var hudTimer: Task<Void, Never>?
    private var finishWatchdog: Task<Void, Never>?
    /// Hộp thoại "Huỷ bản quay?" đang mở; `endSession` đóng nó nếu phiên kết thúc trước.
    private var cancelAlert: NSAlert?

    init(prefs: Preferences, hotkeys: HotkeyCenter, onRecorded: @escaping (URL) -> Void) {
        self.prefs = prefs
        self.hotkeys = hotkeys
        self.onRecorded = onRecorded
    }

    /// Từ lúc mở thanh chuẩn bị tới khi chốt file / huỷ.
    var isActive: Bool { phase != .idle }

    /// Đã bắt đầu ghi (khởi động / đang quay / đang chốt): thoát app lúc này sẽ mất bản quay. Chuẩn bị và đếm
    /// ngược chưa ghi gì.
    var isCapturing: Bool { phase == .starting || phase == .recording || phase == .finishing }

    /// Thoát app: kết thúc phiên ngay và bỏ bản quay đang ghi như "Huỷ bản quay" (dừng luồng, huỷ writer, xoá
    /// file), chờ tới khi xong. Đổi `sessionID` trước nên task chốt/khởi động đang chạy không mở cửa sổ xem lại
    /// hay báo lỗi.
    func shutDown() async {
        switch phase {
        case .idle:
            return
        case .setup:
            cancelSetup()
        case .countdown, .starting, .recording, .finishing:
            let recorder = recorder
            let session = sessionTask
            sessionID += 1
            session?.cancel()
            endSession()
            await recorder?.cancel()
            await session?.value // `start()` bị huỷ giữa chừng tự dọn luồng + file
        }
    }

    /// ⌥⌘7: chưa hoạt động → mở thanh chuẩn bị; đang chuẩn bị / đếm ngược → huỷ; đang quay → dừng.
    func toggle() {
        switch phase {
        case .idle: begin()
        case .setup: cancelSetup()
        case .countdown: sessionTask?.cancel() // countdown trả false → endSession
        case .starting: abortStart()
        case .recording: stop()
        case .finishing: break
        }
    }

    // MARK: - Chuẩn bị

    private func begin() {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main
        else { return }
        sessionID += 1
        phase = .setup
        // Quyền đã bị thu hồi thì hiện là tắt — đúng với những gì sẽ được ghi. Thiết bị đã rút → mặc định.
        let model = RecordingSetupModel(
            systemAudio: prefs.recordsSystemAudio,
            microphone: prefs.recordsMicrophone && MediaPermissions.isAuthorized(.microphone),
            camera: prefs.showsCamera && MediaPermissions.isAuthorized(.camera),
            microphoneID: MediaDeviceChoice.resolve(
                saved: prefs.microphoneDeviceID, available: MediaDevices.microphones().map(\.id)),
            cameraID: MediaDeviceChoice.resolve(
                saved: prefs.cameraDeviceID, available: MediaDevices.cameras().map(\.id)))
        model.onModeChange = { [weak self] mode in self?.switchMode(to: mode) }
        model.onSelectAudio = { [weak self] mode in self?.selectAudio(mode) }
        model.onSelectMicrophone = { [weak self] id in self?.selectMicrophone(id) }
        model.onSelectCamera = { [weak self] id in self?.selectCamera(id) }
        model.onMenuTracking = { [weak self] isOpen in self?.menuTracking(isOpen) }
        model.onRecord = { [weak self] in self?.confirmSetup() }
        model.onCancel = { [weak self] in self?.cancelSetup() }
        setupModel = model
        setupScreen = screen
        setupBar.show(model: model, on: screen)
        registerSetupKeys()
        openSelector(for: model.mode)
        syncSetupCamera()
    }

    private func cancelSetup() {
        guard phase == .setup else { return }
        tearDownSetup()
        closeCamera()
        phase = .idle
    }

    /// Không đóng camera: khi đã chọn vùng, khung camera xem trước được giữ sang lúc quay.
    private func tearDownSetup() {
        closeSelector()
        unregisterSetupKeys()
        setupBar.close()
        setupModel = nil
        setupScreen = nil
        pendingPermission = nil
    }

    private func registerSetupKeys() {
        unregisterSetupKeys()
        let escape = hotkeys.registerTemporary(keyCode: Self.escapeKeyCode) { [weak self] in self?.cancelSetup() }
        let confirm = Self.confirmKeyCodes.map { code in
            hotkeys.registerTemporary(keyCode: code) { [weak self] in self?.confirmSetup() }
        }
        setupKeyTokens = ([escape] + confirm).compactMap { $0 }
    }

    private func unregisterSetupKeys() {
        setupKeyTokens.forEach(hotkeys.unregisterTemporary)
        setupKeyTokens = []
    }

    /// Nút "Quay" / ↩: chốt vùng đang chọn (chế độ Vùng) hoặc màn hình đang sáng (Toàn màn hình).
    private func confirmSetup() {
        guard phase == .setup, let model = setupModel else { return }
        if model.mode != .window, overlay?.confirmSelection() == true { return }
        let hint = model.mode == .region ? "Kéo chọn vùng cần quay trước" : model.mode.help
        ToastCenter.shared.show(hint, symbol: "info.circle.fill")
    }

    private func switchMode(to mode: RecordingSetupMode) {
        guard phase == .setup, let model = setupModel, model.mode != mode else { return }
        model.mode = mode
        // Hộp thoại xin quyền đang mở: lần hỏi đó tự mở lại bộ chọn theo `model.mode` khi xong.
        guard pendingPermission?.suspendsSelector != true else { return }
        openSelector(for: mode)
    }

    /// Menu đang mở thì Esc/↩ thuộc về menu (đóng menu / chọn mục), không huỷ hay bắt đầu quay.
    private func menuTracking(_ isOpen: Bool) {
        guard phase == .setup, pendingPermission?.suspendsSelector != true else { return }
        if isOpen { unregisterSetupKeys() } else { registerSetupKeys() }
    }

    private func selectAudio(_ mode: RecordingAudioMode) {
        guard phase == .setup, let model = setupModel else { return }
        model.systemAudio = mode.includesSystemAudio
        prefs.recordsSystemAudio = mode.includesSystemAudio
        setMedia(.microphone, on: mode.includesMicrophone)
    }

    /// Chọn một micro cũng bật mic nếu đang tắt.
    private func selectMicrophone(_ id: String?) {
        guard phase == .setup, let model = setupModel else { return }
        model.microphoneID = id
        prefs.microphoneDeviceID = id
        if !model.microphone { setMedia(.microphone, on: true) }
    }

    /// nil = tắt camera; chọn một camera thì bật (nếu đang tắt) hoặc đổi sang camera đó.
    private func selectCamera(_ id: String?) {
        guard phase == .setup, let model = setupModel else { return }
        guard let id else { return setMedia(.camera, on: false) }
        model.cameraID = id
        prefs.cameraDeviceID = id
        if model.camera { syncSetupCamera() } else { setMedia(.camera, on: true) }
    }

    // MARK: - Camera xem trước

    /// Khung camera theo lựa chọn ở thanh chuẩn bị: bật + có quyền → mở (hoặc đổi camera, giữ vị trí); không → đóng.
    /// Nằm trên lớp phủ chọn vùng để kéo được tới chỗ muốn đặt.
    private func syncSetupCamera() {
        guard phase == .setup, let model = setupModel, let screen = setupScreen else { return }
        guard model.camera, MediaPermissions.isAuthorized(.camera) else { return closeCamera() }
        if let camera {
            do {
                return try camera.switchDevice(to: model.cameraID)
            } catch {
                logger.error("Không đổi được camera: \(error.localizedDescription, privacy: .public)")
            }
        }
        let frame = camera?.frame ?? CameraBubblePlacement.frame(in: screen.visibleFrame)
        openCamera(at: frame, deviceID: model.cameraID, level: RecordingSetupBar.level)
    }

    /// Lỗi camera không chặn việc quay: báo rồi quay tiếp không camera.
    @discardableResult
    private func openCamera(at frame: CGRect, deviceID: String?, level: NSWindow.Level) -> CGWindowID? {
        let bubble = camera ?? CameraBubbleWindow()
        do {
            try bubble.show(at: frame, deviceID: deviceID, level: level)
            camera = bubble
            return bubble.windowID
        } catch {
            camera = nil
            logger.error("Không mở được camera: \(error.localizedDescription, privacy: .public)")
            ToastCenter.shared.show("Không mở được camera: \(error.localizedDescription)", symbol: "video.slash.fill")
            return nil
        }
    }

    private func closeCamera() {
        camera?.close()
        camera = nil
    }

    // MARK: - Quyền micro / camera

    /// Bật cần quyền: hỏi hệ thống; bị từ chối → nút tự tắt + toast mở System Settings. Lưu lựa chọn vào `Preferences`.
    private func setMedia(_ kind: MediaPermissions.Kind, on turningOn: Bool) {
        guard phase == .setup, let model = setupModel, pendingPermission == nil else { return }
        guard isOn(kind, in: model) != turningOn else { return }
        setOn(kind, turningOn, in: model)
        guard turningOn, !MediaPermissions.isAuthorized(kind) else {
            setPreference(kind, turningOn)
            syncSetupCamera()
            return
        }
        // Hộp thoại xin quyền của hệ thống có thể nằm dưới lớp phủ: tạm đóng bộ chọn + nhả Esc/↩ trong lúc hỏi.
        let prompts = MediaPermissions.isUndetermined(kind)
        if prompts {
            closeSelector()
            unregisterSetupKeys()
        }
        pendingPermission = (model, prompts)
        Task {
            let granted = await MediaPermissions.request(kind)
            setPreference(kind, granted)
            // Phiên đã kết thúc (hoặc là phiên khác): chỉ lưu lựa chọn, không đụng UI.
            guard phase == .setup, setupModel === model, pendingPermission?.model === model else { return }
            pendingPermission = nil
            if prompts {
                registerSetupKeys()
                openSelector(for: model.mode)
            }
            guard !granted else { return syncSetupCamera() }
            setOn(kind, false, in: model)
            showPermissionDenied(kind)
        }
    }

    private func showPermissionDenied(_ kind: MediaPermissions.Kind) {
        let message = kind == .microphone ? "Chưa có quyền dùng micro" : "Chưa có quyền dùng camera"
        ToastCenter.shared.show(message, symbol: "hand.raised.fill", actionTitle: "Mở cài đặt") { [weak self] in
            // System Settings sẽ nằm dưới lớp phủ: thoát bước chuẩn bị trước khi mở.
            self?.cancelSetup()
            MediaPermissions.openSettings(kind)
        }
    }

    private func isOn(_ kind: MediaPermissions.Kind, in model: RecordingSetupModel) -> Bool {
        kind == .microphone ? model.microphone : model.camera
    }

    private func setOn(_ kind: MediaPermissions.Kind, _ value: Bool, in model: RecordingSetupModel) {
        switch kind {
        case .microphone: model.microphone = value
        case .camera: model.camera = value
        }
    }

    private func setPreference(_ kind: MediaPermissions.Kind, _ value: Bool) {
        switch kind {
        case .microphone: prefs.recordsMicrophone = value
        case .camera: prefs.showsCamera = value
        }
    }

    // MARK: - Bộ chọn vùng

    private func openSelector(for mode: RecordingSetupMode) {
        closeSelector()
        let generation = selectorGeneration
        switch mode {
        case .region: openOverlay(.recordRegion, generation: generation)
        case .screen: openOverlay(.recordScreen, generation: generation)
        case .window: openWindowPicker(generation: generation)
        }
    }

    /// Đóng bộ chọn hiện tại; kết quả nó báo về sau đó bị bỏ qua (khác `selectorGeneration`).
    private func closeSelector() {
        selectorGeneration += 1
        overlay?.finish(.cancelled)
        overlay = nil
        windowPicker?.cancel()
        windowPicker = nil
    }

    private func isCurrentSelector(_ generation: Int) -> Bool {
        phase == .setup && generation == selectorGeneration
    }

    /// Ảnh đóng băng chụp sau khi thanh chuẩn bị đã hiện — app mình bị loại nên thanh không vào nền.
    private func openOverlay(_ mode: OverlayMode, generation: Int) {
        Task {
            do {
                let screens = try await ScreenCapturer.captureScreens()
                guard isCurrentSelector(generation) else { return }
                let controller = CaptureOverlayController(screens: screens, mode: mode, prefs: prefs)
                controller.onFinish = { [weak self] result in self?.overlayFinished(result, generation: generation) }
                overlay = controller
                controller.show()
            } catch {
                guard isCurrentSelector(generation) else { return }
                cancelSetup()
                reportFailure("Không chụp được màn hình", error)
            }
        }
    }

    private func overlayFinished(_ result: OverlayResult, generation: Int) {
        guard isCurrentSelector(generation) else { return }
        overlay = nil
        switch result {
        case let .region(frozen, rect, _):
            regionChosen(screen: frozen.screen, rect: rect)
        case .cancelled, .action:
            cancelSetup()
        }
    }

    private func openWindowPicker(generation: Int) {
        Task {
            do {
                let windows = try await ScreenCapturer.shareableWindows()
                guard isCurrentSelector(generation) else { return }
                let picker = WindowPickerController(windows: windows)
                picker.onFinish = { [weak self] result in self?.windowPicked(result, generation: generation) }
                windowPicker = picker
                picker.show()
            } catch {
                guard isCurrentSelector(generation) else { return }
                cancelSetup()
                reportFailure("Không lấy được danh sách cửa sổ", error)
            }
        }
    }

    /// Cửa sổ → vùng quay = khung cửa sổ lúc click, trên màn chứa phần lớn cửa sổ, kẹp trong màn đó.
    private func windowPicked(_ result: WindowPickResult, generation: Int) {
        guard isCurrentSelector(generation) else { return }
        windowPicker = nil
        switch result {
        case .cancelled:
            cancelSetup()
        case let .window(window):
            let screens = NSScreen.screens
            let primaryHeight = screens.first?.frame.height ?? 0
            guard let index = RecordingRegion.screenIndex(
                forWindow: window.frame, screenFrames: screens.map(\.frame), primaryScreenHeight: primaryHeight),
                let rect = RecordingRegion.localRect(
                    forWindow: window.frame, screenFrame: screens[index].frame, primaryScreenHeight: primaryHeight)
            else {
                ToastCenter.shared.show("Cửa sổ này không nằm trên màn hình nào", symbol: "exclamationmark.triangle.fill")
                openSelector(for: .window)
                return
            }
            regionChosen(screen: screens[index], rect: rect)
        case let .screen(point):
            guard let screen = NSScreen.screens.first(where: { NSMouseInRect(point, $0.frame, false) }) ?? NSScreen.main
            else { return cancelSetup() }
            regionChosen(screen: screen, rect: CGRect(origin: .zero, size: screen.frame.size))
        }
    }

    // MARK: - Đếm ngược + bắt đầu quay

    /// `rect`: điểm, gốc trên-trái, tương đối `screen`.
    private func regionChosen(screen: NSScreen, rect: CGRect) {
        guard phase == .setup, let model = setupModel else { return }
        let sources = Sources(
            systemAudio: model.systemAudio,
            microphone: model.microphone && MediaPermissions.isAuthorized(.microphone),
            microphoneID: model.microphoneID,
            camera: model.camera && MediaPermissions.isAuthorized(.camera))
        tearDownSetup() // nhả Esc tạm trước khi đếm ngược đăng ký Esc của nó
        phase = .countdown
        let id = sessionID
        sessionTask = Task { [weak self] in
            await self?.runSession(id: id, screen: screen, rect: rect, sources: sources)
        }
    }

    private func runSession(id: Int, screen: NSScreen, rect: CGRect, sources: Sources) async {
        let region = PinGeometry.globalFrame(of: rect, inScreen: screen.frame)
        let chrome = RecordingChrome(screen: screen, region: region, hotkeys: hotkeys)
        self.chrome = chrome
        let cameraID = placeCamera(in: region, enabled: sources.camera)
        // Esc huỷ task ngay (Task.sleep ném lỗi) thay vì đợi hết giây đang đếm.
        let counted = await chrome.countdown(onCancel: { [weak self] in self?.sessionTask?.cancel() })
        guard sessionID == id else { return }
        guard counted, phase == .countdown else { return endSession() }

        let url: URL
        do {
            url = try Self.makeOutputURL()
        } catch {
            endSession()
            return reportFailure("Không tạo được file quay", error)
        }
        let recorder = ScreenRecorder(
            options: RecordingOptions(
                screen: screen, rect: rect, fps: prefs.recordingFPS, systemAudio: sources.systemAudio,
                microphone: sources.microphone, microphoneID: sources.microphoneID,
                visibleWindowIDs: cameraID.map { [$0] } ?? []),
            outputURL: url)
        recorder.onUnexpectedStop = { [weak self] error in self?.recordingStoppedUnexpectedly(error) }
        self.recorder = recorder
        phase = .starting
        do {
            try await recorder.start()
        } catch {
            guard sessionID == id else { return } // đã bị watchdog dọn
            endSession()
            if case ScreenRecorderError.cancelled = error { return }
            return reportFailure("Không bắt đầu quay được", error)
        }
        // ⌥⌘7 đúng lúc `start` vừa xong: `abortStart` đã huỷ (xoá file) — chờ nó rồi dọn.
        guard sessionID == id, phase == .starting else {
            await recorder.cancel()
            if sessionID == id { endSession() }
            return
        }
        phase = .recording
        showHUD(chrome: chrome)
    }

    /// Khung camera xem trước (nếu có) dời vào vùng quay — giữ chỗ người dùng đã kéo nếu nằm trọn trong vùng —
    /// và hạ xuống `.statusBar`. Chưa mở được lúc chuẩn bị thì thử mở lại ở góc phải dưới vùng quay.
    private func placeCamera(in region: CGRect, enabled: Bool) -> CGWindowID? {
        guard enabled else {
            closeCamera()
            return nil
        }
        guard let camera, let current = camera.frame else {
            return openCamera(at: CameraBubblePlacement.frame(in: region), deviceID: prefs.cameraDeviceID,
                              level: .statusBar)
        }
        camera.place(at: CameraBubblePlacement.frame(keeping: current, in: region), level: .statusBar)
        return camera.windowID
    }

    private func abortStart() {
        guard phase == .starting, let recorder else { return }
        enterFinishing(keepsRecording: false)
        Task { await recorder.cancel() } // `start` ném `cancelled` → runSession dọn
    }

    /// `~/Library/Caches/ClipKeeper/Recordings/<UUID>.mov` — bản thô, chờ xem lại / xuất.
    private static func makeOutputURL() throws -> URL {
        let folder = try RawRecordingCache.folderURL()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent(UUID().uuidString).appendingPathExtension("mov")
    }

    // MARK: - Đang quay

    private func showHUD(chrome: RecordingChrome) {
        let model = RecordingHUDModel()
        model.onPauseToggle = { [weak self] in self?.togglePause() }
        model.onStop = { [weak self] in self?.stop() }
        model.onCancel = { [weak self] in self?.cancelRecording() }
        model.onToggleCameraHidden = { [weak self] in self?.toggleCameraHidden() }
        model.onSelectCamera = { [weak self] id in self?.switchRecordingCamera(to: id) }
        model.hasCamera = camera != nil
        model.cameraID = camera?.deviceID
        hudModel = model
        chrome.showRecording(model: model)
        hudTimer?.cancel()
        hudTimer = Task { [weak self] in
            while !Task.isCancelled {
                self?.refreshHUD()
                try? await Task.sleep(for: Self.hudRefreshInterval)
            }
        }
    }

    private func refreshHUD() {
        guard let recorder, let hudModel else { return }
        hudModel.elapsed = recorder.elapsed
        hudModel.isPaused = recorder.isPaused
    }

    /// Ẩn / hiện khung camera giữa chừng — phần ẩn không có camera trong video.
    private func toggleCameraHidden() {
        guard phase == .recording, let camera, let hudModel else { return }
        camera.setHidden(!camera.isHidden)
        hudModel.isCameraHidden = camera.isHidden
    }

    /// Đổi camera khi đang quay (đang ẩn thì hiện lại). Lỗi → giữ camera cũ + toast.
    private func switchRecordingCamera(to id: String) {
        guard phase == .recording, let camera, let hudModel else { return }
        do {
            try camera.switchDevice(to: id)
            prefs.cameraDeviceID = id
        } catch {
            logger.error("Không đổi được camera: \(error.localizedDescription, privacy: .public)")
            ToastCenter.shared.show("Không đổi được camera: \(error.localizedDescription)", symbol: "video.slash.fill")
        }
        camera.setHidden(false)
        hudModel.cameraID = camera.deviceID
        hudModel.isCameraHidden = camera.isHidden
    }

    private func togglePause() {
        guard phase == .recording, let recorder else { return }
        if recorder.isPaused { recorder.resume() } else { recorder.pause() }
        refreshHUD()
    }

    /// Dừng (nút HUD hoặc ⌥⌘7): chốt file → đóng viền/HUD/camera → `onRecorded`. Chốt xong sau khi watchdog đã
    /// bỏ phiên thì vẫn mở bản quay (cửa sổ xem lại không phụ thuộc coordinator).
    private func stop() {
        guard phase == .recording, let recorder else { return }
        refreshHUD()
        let id = enterFinishing(keepsRecording: true)
        Task {
            do {
                let url = try await recorder.stop()
                closeSession(id, saved: url)
                onRecorded(url)
            } catch {
                guard closeSession(id, failedWith: error) else { return }
                reportFailure("Không lưu được bản quay", error)
            }
        }
    }

    /// Luồng tự dừng (rút màn hình, máy ngủ, "Dừng chia sẻ", lỗi ghi): file đã được chốt — mở như khi bấm Dừng
    /// + toast lý do; chưa có khung nào thì chỉ toast.
    private func recordingStoppedUnexpectedly(_ reason: Error) {
        guard phase == .recording, let recorder else { return }
        let id = enterFinishing(keepsRecording: true)
        let message = "Quay bị dừng: \(reason.localizedDescription)"
        Task {
            do {
                let url = try await recorder.stop()
                closeSession(id, saved: url)
                onRecorded(url)
                ToastCenter.shared.show(message, symbol: "exclamationmark.triangle.fill")
            } catch {
                guard closeSession(id, failedWith: error) else { return }
                logger.error("\(message, privacy: .public); không có bản quay: \(error.localizedDescription, privacy: .public)")
                ToastCenter.shared.show(message, symbol: "exclamationmark.triangle.fill")
            }
        }
    }

    /// Huỷ (nút HUD): quay > 5 giây thì hỏi lại; đồng ý → bỏ file.
    private func cancelRecording() {
        guard phase == .recording, let recorder else { return }
        guard recorder.elapsed > Self.confirmCancelAfter else { return discardRecording() }
        // Hộp thoại modal chạy sau khi sự kiện bấm nút HUD xử lý xong.
        Task { [weak self] in
            guard let self, self.phase == .recording, self.confirmDiscard(elapsed: recorder.elapsed) else { return }
            self.discardRecording()
        }
    }

    /// true = người dùng chọn "Huỷ bản quay". Phiên kết thúc trong lúc hộp thoại mở (⌥⌘7, luồng tự dừng) thì
    /// `endSession` đóng hộp thoại và kết quả bị bỏ qua.
    private func confirmDiscard(elapsed: TimeInterval) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Huỷ bản quay?"
        alert.informativeText = "Đã quay \(RecordingHUDModel.format(elapsed)). Bản quay sẽ bị xoá."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Huỷ bản quay").hasDestructiveAction = true
        alert.addButton(withTitle: "Tiếp tục quay")
        NSApp.activate()
        cancelAlert = alert
        let response = alert.runModal()
        guard cancelAlert === alert else { return false }
        cancelAlert = nil
        return response == .alertFirstButtonReturn
    }

    private func dismissCancelAlert() {
        guard let alert = cancelAlert else { return }
        cancelAlert = nil
        if NSApp.modalWindow === alert.window { NSApp.abortModal() }
        alert.window.orderOut(nil)
    }

    private func discardRecording() {
        // Luồng có thể đã tự dừng trong lúc hộp thoại mở.
        guard phase == .recording, let recorder else { return }
        let id = enterFinishing(keepsRecording: false)
        Task {
            await recorder.cancel()
            if sessionID == id { endSession() }
        }
    }

    /// Sang `finishing` + bật watchdog: quá `finishTimeout` mà chốt/huỷ chưa xong thì dọn phiên (đổi `sessionID`
    /// để phiên mới không bị kết quả về muộn đụng tới). `keepsRecording`: đang chốt để giữ file — báo người dùng
    /// là bản quay sẽ mở khi xong (task chốt vẫn chạy và mở nó qua `onRecorded`). Trả về mã phiên cho task chốt.
    @discardableResult
    private func enterFinishing(keepsRecording: Bool) -> Int {
        phase = .finishing
        dismissCancelAlert() // ⌥⌘7 / luồng tự dừng trong lúc đang hỏi "Huỷ bản quay?"
        hudTimer?.cancel()
        finishWatchdog?.cancel()
        let id = sessionID
        finishWatchdog = Task { [weak self] in
            try? await Task.sleep(for: Self.finishTimeout)
            guard !Task.isCancelled, let self, self.sessionID == id, self.phase == .finishing else { return }
            self.logger.error("Chốt bản quay quá \(Self.finishTimeout, privacy: .public) — bỏ phiên, chờ file ở nền")
            self.sessionID += 1
            self.endSession()
            guard keepsRecording else { return }
            ToastCenter.shared.show("Bản quay đang được lưu lâu hơn bình thường — sẽ mở khi xong", symbol: "hourglass")
        }
        return id
    }

    /// Task chốt đã có file: phiên còn là của nó thì dọn phiên; watchdog đã bỏ phiên thì chỉ ghi log.
    private func closeSession(_ id: Int, saved url: URL) {
        guard sessionID == id else {
            logger.notice("Bản quay chốt xong sau khi hết giờ chờ, vẫn mở: \(url.path, privacy: .public)")
            return
        }
        endSession()
    }

    /// Task chốt thất bại. true = cần báo lỗi: phiên còn là của nó (đã dọn), hoặc watchdog đã bỏ phiên và đã hứa
    /// "sẽ mở khi xong" — trừ khi bị huỷ chủ động (thoát app).
    private func closeSession(_ id: Int, failedWith error: Error) -> Bool {
        guard sessionID == id else {
            logger.error("Bản quay chốt thất bại sau khi hết giờ chờ: \(error.localizedDescription, privacy: .public)")
            if case ScreenRecorderError.cancelled = error { return false }
            return true
        }
        endSession()
        return true
    }

    /// Đóng mọi thứ của phiên quay và về `idle`. Gọi lại nhiều lần vẫn an toàn.
    private func endSession() {
        dismissCancelAlert()
        finishWatchdog?.cancel()
        finishWatchdog = nil
        hudTimer?.cancel()
        hudTimer = nil
        sessionTask = nil
        chrome?.close()
        chrome = nil
        camera?.close()
        camera = nil
        recorder = nil
        hudModel = nil
        phase = .idle
    }

    private func reportFailure(_ message: String, _ error: Error) {
        logger.error("\(message, privacy: .public): \(error.localizedDescription, privacy: .public)")
        ToastCenter.shared.show("\(message): \(error.localizedDescription)", symbol: "exclamationmark.triangle.fill")
    }
}
