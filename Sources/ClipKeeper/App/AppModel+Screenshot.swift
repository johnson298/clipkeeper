import ClipKeeperCore

extension AppModel {
    /// Chạy một hành động chụp màn hình.
    func performCapture(_ action: HotkeyAction) {
        captureCoordinator.run(action)
    }

    /// Ghép ảnh đã chọn trong panel thành ảnh mới rồi dán.
    func combineImages(_ items: [ClipItem], layout: CombineLayout) {
        Task {
            guard let item = await screenshotOutput.combine(items, layout: layout) else { return }
            paste(item, mode: .original)
        }
    }
}
