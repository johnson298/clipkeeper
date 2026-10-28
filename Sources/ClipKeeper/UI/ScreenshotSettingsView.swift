import AppKit
import ClipKeeperCore
import SwiftUI

/// Tab "Chụp màn hình": thư mục lưu + watermark.
struct ScreenshotSettings: View {
    @Bindable var prefs: Preferences

    private static let previewSize = CGSize(width: 320, height: 180)
    private static let minOpacity = 0.1

    var body: some View {
        Form {
            Section("Thư mục lưu") {
                LabeledContent("Thư mục") {
                    Text((prefs.screenshotFolder as NSString).abbreviatingWithTildeInPath)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Button("Chọn…", action: chooseFolder)
                    Button("Mở", action: openFolder)
                }
            }
            Section("Watermark") {
                Toggle("Đóng watermark lên ảnh chụp", isOn: $prefs.watermark.isEnabled)
                if prefs.watermark.isEnabled {
                    TextField("Chữ", text: $prefs.watermark.text, prompt: Text("© ClipKeeper"))
                    LabeledContent("Logo") {
                        HStack {
                            Text(logoName).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                            Button("Chọn…", action: chooseLogo)
                            if prefs.watermark.imagePath != nil {
                                Button("Xoá") { prefs.watermark.imagePath = nil }
                            }
                        }
                    }
                    Picker("Vị trí", selection: $prefs.watermark.position) {
                        ForEach(WatermarkPosition.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    LabeledContent("Độ mờ") {
                        Slider(value: $prefs.watermark.opacity, in: Self.minOpacity...1)
                    }
                    LabeledContent("Xem trước") {
                        previewImage
                            .resizable()
                            .frame(width: Self.previewSize.width / 2, height: Self.previewSize.height / 2)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var logoName: String {
        prefs.watermark.imagePath.map { ($0 as NSString).lastPathComponent } ?? "Chưa chọn"
    }

    private var previewImage: Image {
        let base = Self.sampleImage()
        let result = ScreenshotComposer.applyWatermark(
            to: base, settings: prefs.watermark, logo: ScreenshotOutput.watermarkLogo(for: prefs.watermark))
        return Image(decorative: result, scale: 1)
    }

    /// Ảnh mẫu xám 320×180 pixel.
    private static func sampleImage() -> CGImage {
        let ctx = CGContext(data: nil, width: Int(previewSize.width), height: Int(previewSize.height),
                            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(gray: 0.5, alpha: 1))
        ctx.fill(CGRect(origin: .zero, size: previewSize))
        return ctx.makeImage()!
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = prefs.screenshotFolderURL
        panel.prompt = "Chọn"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        prefs.screenshotFolder = url.path
    }

    private func openFolder() {
        let url = prefs.screenshotFolderURL
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.open(url)
    }

    private func chooseLogo() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        prefs.watermark.imagePath = url.path
    }
}
