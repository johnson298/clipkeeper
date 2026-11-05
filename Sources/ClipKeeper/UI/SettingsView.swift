import AppKit
import ClipKeeperCore
import ServiceManagement
import SwiftUI

/// Các tab của cửa sổ Cài đặt — hiện thành nút biểu tượng + chữ trên thanh công cụ (kiểu System Settings).
/// Mọi tab cùng kích thước để cửa sổ không co giãn khi chuyển tab.
@MainActor
enum SettingsTabs {
    private static let size = CGSize(width: 560, height: 480)

    static func items(model: AppModel) -> [NSTabViewItem] {
        let prefs = model.prefs
        // Quay màn hình cần macOS 15: máy cũ không có tab này (⌥⌘7 vẫn báo bằng toast).
        let recording = isRecordingSupported
            ? [item("Quay màn hình", symbol: "record.circle", RecordingSettings(prefs: prefs))]
            : []
        return [
            item("Chung", symbol: "gearshape", GeneralSettings(model: model, prefs: prefs)),
            item("Phím tắt", symbol: "keyboard", ShortcutSettings(model: model, prefs: prefs)),
            item("Chụp màn hình", symbol: "camera.viewfinder", ScreenshotSettings(prefs: prefs)),
        ] + recording + [
            item("Riêng tư", symbol: "hand.raised", PrivacySettings(model: model, prefs: prefs)),
            item("Quyền", symbol: "lock.shield", PermissionSettings()),
        ]
    }

    /// Quay màn hình (và micro / camera đi kèm) cần macOS 15 trở lên.
    static var isRecordingSupported: Bool {
        if #available(macOS 15, *) { return true }
        return false
    }

    private static func item(_ label: String, symbol: String, _ content: some View) -> NSTabViewItem {
        let controller = NSHostingController(rootView: content.frame(width: size.width, height: size.height))
        // Tab controller (kiểu toolbar) đặt cỡ cửa sổ theo preferredContentSize và tiêu đề theo title của tab con.
        controller.preferredContentSize = size
        controller.title = label
        let item = NSTabViewItem(viewController: controller)
        item.label = label
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        return item
    }
}

// MARK: - Chung

private struct GeneralSettings: View {
    let model: AppModel
    @Bindable var prefs: Preferences
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var launchError: String?
    @State private var pendingChange: PendingChange?

    var body: some View {
        Form {
            Section {
                Toggle("Mở ClipKeeper cùng macOS", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in setLaunchAtLogin(enabled) }
                if let launchError {
                    Text(launchError).font(.caption).foregroundStyle(.red)
                }
            }
            Section("Lịch sử") {
                Picker("Giữ tối đa", selection: historyLimitBinding) {
                    ForEach(Preferences.historyLimitOptions, id: \.self) { value in
                        Text("\(value.formatted()) mục").tag(value)
                    }
                }
                Picker("Xoá mục cũ hơn", selection: autoDeleteBinding) {
                    ForEach(Preferences.autoDeleteOptions, id: \.self) { days in
                        Text(days == 0 ? "Không bao giờ" : "\(days) ngày").tag(days)
                    }
                }
                Text("Mục đã ghim luôn được giữ, không tính vào giới hạn và không bị tự xoá.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Mở thư mục dữ liệu") {
                    NSWorkspace.shared.open(AppModel.supportDirectory)
                }
            }
            Section("Panel") {
                Toggle("Mở panel ở tab “App này” (lịch sử của app đang dùng)", isOn: $prefs.openOnAppTab)
            }
            Section("Paste") {
                Toggle("Luôn paste dạng plain text (bỏ định dạng)", isOn: $prefs.alwaysPlainText)
                Toggle("Phát âm thanh khi copy", isOn: $prefs.playSound)
                Picker("Thứ tự Paste Stack", selection: $prefs.stackOrder) {
                    Text("Cũ → mới (FIFO)").tag(PasteStack<ClipItem>.Order.fifo)
                    Text("Mới → cũ (LIFO)").tag(PasteStack<ClipItem>.Order.lifo)
                }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog(
            pendingChange?.message ?? "",
            isPresented: Binding(get: { pendingChange != nil }, set: { if !$0 { pendingChange = nil } }),
            titleVisibility: .visible,
            presenting: pendingChange
        ) { change in
            Button("Xoá", role: .destructive) { change.apply() }
            Button("Huỷ", role: .cancel) {}
        } message: { _ in
            Text("Không thể hoàn tác. Mục đã ghim không bị ảnh hưởng.")
        }
    }

    /// Thay đổi cần xác nhận vì sẽ xoá dữ liệu.
    private struct PendingChange {
        let message: String
        let apply: () -> Void
    }

    /// Hạ giới hạn mà sẽ xoá bớt mục → hỏi trước.
    private var historyLimitBinding: Binding<Int> {
        Binding(
            get: { prefs.historyLimit },
            set: { newValue in
                let apply = {
                    prefs.historyLimit = newValue
                    model.applyHistoryLimit()
                }
                let excess = ((try? model.store.unpinnedCount()) ?? 0) - newValue
                if excess > 0 {
                    pendingChange = PendingChange(message: "Xoá \(excess.formatted()) mục cũ nhất để còn \(newValue.formatted()) mục?", apply: apply)
                } else {
                    apply()
                }
            }
        )
    }

    /// Bật/siết tự xoá mà có mục quá hạn → hỏi trước.
    private var autoDeleteBinding: Binding<Int> {
        Binding(
            get: { prefs.autoDeleteDays },
            set: { newValue in
                let apply = {
                    prefs.autoDeleteDays = newValue
                    model.runAutoCleanup()
                }
                let cutoff = newValue > 0 ? Date().addingTimeInterval(-Double(newValue) * 86_400) : nil
                let stale = cutoff.flatMap { try? model.store.countOlderThan($0) } ?? 0
                if stale > 0 {
                    pendingChange = PendingChange(message: "Xoá ngay \(stale.formatted()) mục cũ hơn \(newValue) ngày?", apply: apply)
                } else {
                    apply()
                }
            }
        )
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchError = nil
        } catch {
            launchError = "Không đổi được: \(error.localizedDescription). Hãy cài app vào /Applications (./build.sh --install)."
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }
}

// MARK: - Phím tắt

private struct ShortcutSettings: View {
    let model: AppModel
    @Bindable var prefs: Preferences
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                ForEach(HotkeyAction.allCases) { action in
                    LabeledContent(action.title) {
                        HotkeyRecorder(
                            combo: prefs.combo(for: action),
                            onRecord: { save($0, for: action) },
                            onBegin: { model.hotkeys.suspend() },
                            onCancel: { model.registerHotkeys() }
                        )
                    }
                }
            } footer: {
                if let error {
                    Text(error).foregroundStyle(.red)
                }
            }
            Section {
                Button("Khôi phục mặc định") {
                    prefs.hotkeys = Dictionary(uniqueKeysWithValues: HotkeyAction.allCases.map { ($0, $0.defaultCombo) })
                    reportFailures(model.registerHotkeys())
                }
            }
        }
        .formStyle(.grouped)
    }

    private func save(_ combo: HotkeyCombo, for action: HotkeyAction) {
        if let clash = HotkeyAction.allCases.first(where: { $0 != action && prefs.combo(for: $0) == combo }) {
            error = "\(combo.display) đang dùng cho “\(clash.title)”."
            model.registerHotkeys()
            return
        }
        var updated = prefs.hotkeys
        updated[action] = combo
        prefs.hotkeys = updated
        reportFailures(model.registerHotkeys())
    }

    private func reportFailures(_ failed: [HotkeyAction]) {
        error = failed.isEmpty ? nil : failed
            .map { "\(prefs.combo(for: $0).display) đang bị app khác giữ — chọn tổ hợp khác." }
            .joined(separator: "\n")
    }
}

// MARK: - Riêng tư

private struct PrivacySettings: View {
    let model: AppModel
    @Bindable var prefs: Preferences
    @State private var confirmClear = false

    var body: some View {
        Form {
            Section {
                Toggle("Tạm dừng ghi clipboard", isOn: $prefs.isPaused)
            }
            Section {
                ForEach(prefs.ignoredBundleIDs, id: \.self) { bundleID in
                    HStack {
                        AppLabel(bundleID: bundleID)
                        Spacer()
                        Button {
                            prefs.ignoredBundleIDs.removeAll { $0 == bundleID }
                        } label: {
                            Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                HStack {
                    Menu("Thêm app đang chạy") {
                        ForEach(runningApps, id: \.bundleIdentifier) { app in
                            Button(app.localizedName ?? app.bundleIdentifier ?? "") {
                                add(app.bundleIdentifier)
                            }
                        }
                    }
                    Button("Chọn app…", action: pickApp)
                }
            } header: {
                Text("Không lưu nội dung copy từ các app này")
            } footer: {
                Text("Mật khẩu từ 1Password, Bitwarden… được đánh dấu “concealed” nên luôn bị bỏ qua.")
            }
            Section {
                Button("Xoá toàn bộ lịch sử…", role: .destructive) { confirmClear = true }
            } footer: {
                Text("Mục đã ghim được giữ lại.")
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Xoá toàn bộ lịch sử chưa ghim?", isPresented: $confirmClear) {
            Button("Xoá", role: .destructive) { model.clearHistory() }
        } message: {
            Text("Không thể hoàn tác.")
        }
    }

    private var runningApps: [NSRunningApplication] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil }
            .filter { !prefs.ignoredBundleIDs.contains($0.bundleIdentifier ?? "") }
            .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
    }

    private func add(_ bundleID: String?) {
        guard let bundleID, !prefs.ignoredBundleIDs.contains(bundleID) else { return }
        prefs.ignoredBundleIDs.append(bundleID)
    }

    private func pickApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        panel.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }.forEach(add)
    }
}

private struct AppLabel: View {
    let bundleID: String

    var body: some View {
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        HStack(spacing: 8) {
            if let url {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable()
                    .frame(width: 20, height: 20)
            } else {
                Image(systemName: "app.dashed").frame(width: 20, height: 20)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(url.map { FileManager.default.displayName(atPath: $0.path) } ?? bundleID)
                if url != nil {
                    Text(bundleID).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }
}

// MARK: - Quyền

private struct PermissionSettings: View {
    @State private var trusted = PasteService.isTrusted
    @State private var canRecordScreen = ScreenCapturer.hasPermission
    @State private var canUseMicrophone = MediaPermissions.isAuthorized(.microphone)
    @State private var canUseCamera = MediaPermissions.isAuthorized(.camera)
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    Image(systemName: trusted ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(trusted ? .green : .orange)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Accessibility").font(.headline)
                        Text(trusted
                            ? "Đã cấp. ClipKeeper có thể tự paste và theo dõi ⌘V cho Paste Stack."
                            : "Chưa cấp. Không có quyền này, ClipKeeper chỉ copy vào clipboard — bạn phải tự bấm ⌘V.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                if !trusted {
                    HStack {
                        Button("Yêu cầu quyền") { PasteService.requestAccessibility() }
                        Button("Mở System Settings") { PasteService.openAccessibilitySettings() }
                    }
                }
            } footer: {
                Text("System Settings → Privacy & Security → Accessibility → bật ClipKeeper.")
            }
            Section {
                HStack(spacing: 12) {
                    Image(systemName: canRecordScreen ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(canRecordScreen ? .green : .orange)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Ghi màn hình").font(.headline)
                        Text(canRecordScreen
                            ? "Đã cấp. ClipKeeper có thể chụp màn hình."
                            : "Chưa cấp. Không có quyền này, ClipKeeper không chụp được màn hình.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                if !canRecordScreen {
                    HStack {
                        Button("Yêu cầu quyền") { ScreenCapturer.requestPermission() }
                        Button("Mở System Settings") { ScreenCapturer.openPermissionSettings() }
                    }
                }
            } footer: {
                Text("System Settings → Privacy & Security → Screen & System Audio Recording → bật ClipKeeper. Có thể cần mở lại app sau khi cấp.")
            }
            // Micro / camera chỉ dùng khi quay màn hình (macOS 15+).
            if SettingsTabs.isRecordingSupported {
                mediaSection(
                    .microphone, title: "Micro", granted: canUseMicrophone,
                    grantedText: "Đã cấp. ClipKeeper có thể thu tiếng mic khi quay màn hình.",
                    deniedText: "Chưa cấp. Không có quyền này, video quay không có tiếng mic.",
                    footer: "System Settings → Privacy & Security → Microphone → bật ClipKeeper.")
                mediaSection(
                    .camera, title: "Camera", granted: canUseCamera,
                    grantedText: "Đã cấp. ClipKeeper có thể hiện khung camera khi quay màn hình.",
                    deniedText: "Chưa cấp. Không có quyền này, ClipKeeper không hiện được khung camera.",
                    footer: "System Settings → Privacy & Security → Camera → bật ClipKeeper.")
            }
        }
        .formStyle(.grouped)
        .onReceive(timer) { _ in
            trusted = PasteService.isTrusted
            canRecordScreen = ScreenCapturer.hasPermission
            guard SettingsTabs.isRecordingSupported else { return }
            canUseMicrophone = MediaPermissions.isAuthorized(.microphone)
            canUseCamera = MediaPermissions.isAuthorized(.camera)
        }
    }
    private func mediaSection(
        _ kind: MediaPermissions.Kind, title: String, granted: Bool,
        grantedText: String, deniedText: String, footer: String
    ) -> some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: granted ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(granted ? .green : .orange)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline)
                    Text(granted ? grantedText : deniedText)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            if !granted {
                HStack {
                    Button("Yêu cầu quyền") { Task { _ = await MediaPermissions.request(kind) } }
                    Button("Mở System Settings") { MediaPermissions.openSettings(kind) }
                }
            }
        } footer: {
            Text(footer)
        }
    }
}
