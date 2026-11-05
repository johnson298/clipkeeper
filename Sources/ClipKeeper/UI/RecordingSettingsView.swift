import AppKit
import ClipKeeperCore
import SwiftUI

/// Tab "Quay màn hình": thư mục lưu, định dạng và tốc độ khung mặc định.
struct RecordingSettings: View {
    @Bindable var prefs: Preferences

    var body: some View {
        Form {
            Section {
                LabeledContent("Thư mục") {
                    Text((prefs.recordingFolder as NSString).abbreviatingWithTildeInPath)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Button("Chọn…", action: chooseFolder)
                    Button("Mở", action: openFolder)
                }
            } header: {
                Text("Thư mục lưu")
            } footer: {
                if #unavailable(macOS 15) {
                    Text("Cần macOS 15 trở lên")
                }
            }
            Section("Mặc định") {
                Picker("Định dạng", selection: $prefs.recordingFormat) {
                    ForEach(VideoFormat.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Picker("Tốc độ khung", selection: $prefs.recordingFPS) {
                    ForEach(Preferences.recordingFPSOptions, id: \.self) { Text("\($0) fps").tag($0) }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = prefs.recordingFolderURL
        panel.prompt = "Chọn"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        prefs.recordingFolder = url.path
    }

    private func openFolder() {
        let url = prefs.recordingFolderURL
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.open(url)
    }
}
