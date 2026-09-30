import AppKit
import ClipKeeperCore
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    let model: AppModel
    @Bindable var prefs: Preferences

    var body: some View {
        TabView {
            GeneralSettings(model: model, prefs: prefs)
                .tabItem { Label("Chung", systemImage: "gearshape") }
            ShortcutSettings(model: model, prefs: prefs)
                .tabItem { Label("Phím tắt", systemImage: "keyboard") }
            PrivacySettings(model: model, prefs: prefs)
                .tabItem { Label("Riêng tư", systemImage: "hand.raised") }
            PermissionSettings()
                .tabItem { Label("Quyền", systemImage: "lock.shield") }
        }
        .padding(20)
        .frame(width: 560, height: 460)
    }
}

// MARK: - Chung

private struct GeneralSettings: View {
    let model: AppModel
    @Bindable var prefs: Preferences
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var launchError: String?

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
                Picker("Giữ tối đa", selection: $prefs.historyLimit) {
                    ForEach(Preferences.historyLimitOptions, id: \.self) { value in
                        Text("\(value.formatted()) mục").tag(value)
                    }
                }
                .onChange(of: prefs.historyLimit) { model.applyHistoryLimit() }
                Text("Mục đã ghim luôn được giữ, không tính vào giới hạn.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Mở thư mục dữ liệu") {
                    NSWorkspace.shared.open(AppModel.supportDirectory)
                }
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
        }
        .formStyle(.grouped)
        .onReceive(timer) { _ in trusted = PasteService.isTrusted }
    }
}
