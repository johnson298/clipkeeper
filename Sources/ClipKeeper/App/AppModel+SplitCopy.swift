import AppKit
import ClipKeeperCore

/// Split Copy: copy đoạn đang bôi đen, mỗi dòng thành một mục (và vào Paste Stack nếu đang bật).
extension AppModel {
    static let splitCopyTimeout: Duration = .milliseconds(600)
    private static let splitPollInterval: Duration = .milliseconds(20)
    /// Một số app (Chromium, Electron) đổi clipboard 2 lần cho một lần copy — chờ yên rồi mới đọc.
    private static let splitSettleTime: Duration = .milliseconds(80)

    func splitCopy() {
        guard !isSplitting else { return }
        guard PasteService.isTrusted else {
            ToastCenter.shared.show(
                "Split Copy cần quyền Accessibility để gửi ⌘C.",
                symbol: "hand.raised.fill", actionTitle: "Cấp quyền"
            ) { PasteService.openAccessibilitySettings() }
            return
        }
        let front = NSWorkspace.shared.frontmostApplication
        if let id = front?.bundleIdentifier, prefs.ignoredBundleIDs.contains(id) {
            ToastCenter.shared.show("App này nằm trong danh sách bỏ qua.", symbol: "hand.raised.fill")
            return
        }
        let pasteboard = NSPasteboard.general
        let before = pasteboard.changeCount
        isSplitting = true
        PasteService.sendCommandC()
        Task {
            let changed = await waitForChange(of: pasteboard, from: before)
            isSplitting = false
            guard changed else {
                ToastCenter.shared.show("Không copy được — hãy bôi đen đoạn văn bản trước.", symbol: "text.cursor")
                return
            }
            ignoredChangeCount = pasteboard.changeCount
            let lines = TextSplitter.lines(pasteboard.string(forType: .string) ?? "")
            await storeSplitLines(lines, source: front)
        }
    }

    /// Đợi clipboard đổi so với `count`, rồi đợi thêm tới khi không đổi nữa trong `splitSettleTime`.
    private func waitForChange(of pasteboard: NSPasteboard, from count: Int) async -> Bool {
        let deadline = ContinuousClock.now + Self.splitCopyTimeout
        while ContinuousClock.now < deadline, pasteboard.changeCount == count {
            try? await Task.sleep(for: Self.splitPollInterval)
        }
        guard pasteboard.changeCount != count else { return false }
        var settled = pasteboard.changeCount
        while true {
            try? await Task.sleep(for: Self.splitSettleTime)
            if pasteboard.changeCount == settled { return true }
            settled = pasteboard.changeCount
        }
    }

    private func storeSplitLines(_ lines: [String], source: NSRunningApplication?) async {
        guard !lines.isEmpty else {
            ToastCenter.shared.show("Đoạn đã copy không có dòng nào.", symbol: "text.cursor")
            return
        }
        let clips = lines.map {
            CapturePolicy.textClip($0, sourceBundleID: source?.bundleIdentifier, sourceAppName: source?.localizedName)
        }
        let store = self.store
        let result: Result<[ClipItem], Error> = await Task.detached {
            Result { try clips.map { try store.insert($0) } }
        }.value
        switch result {
        case let .success(items):
            items.forEach(stackController.didCapture)
            historyChanged()
            let hint = stackController.isActive
                ? "đã vào Paste Stack — ⌘V để dán lần lượt"
                : "bật Paste Stack (\(prefs.combo(for: .toggleStack).display)) trước để dán lần lượt"
            ToastCenter.shared.show("Đã tách \(items.count) dòng · \(hint)", symbol: "scissors")
        case let .failure(error):
            ToastCenter.shared.show("Split Copy lỗi: \(error.localizedDescription)", symbol: "exclamationmark.triangle.fill")
        }
    }
}
