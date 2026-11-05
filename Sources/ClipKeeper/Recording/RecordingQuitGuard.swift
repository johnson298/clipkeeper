import AppKit
import OSLog

/// Hỏi trước khi thoát app (menu "Thoát ClipKeeper", ⌘Q, đăng xuất / khởi động lại) khi còn video chưa lưu trong
/// cửa sổ xem lại hoặc đang quay. Đồng ý → bỏ các video đó như "Bỏ" / "Huỷ bản quay" (huỷ xuất dở để bộ xuất xoá
/// file tạm, xoá bản thô, dừng luồng quay) rồi mới thoát.
@MainActor
enum RecordingQuitGuard {
    /// Dọn quá lâu (writer / phiên xuất treo) thì vẫn thoát; bản thô sót lại được dọn lúc khởi động sau 24 giờ.
    private static let cleanupTimeout: Duration = .seconds(5)
    private static let logger = Logger(subsystem: "com.clipkeeper", category: "recording")
    /// Đang dọn sau khi người dùng chọn "Thoát" — đã trả `.terminateLater`, chờ `reply`.
    private static var isCleaningUp = false

    /// Trả lời `applicationShouldTerminate`.
    static func reply(capture: CaptureCoordinator) -> NSApplication.TerminateReply {
        guard !isCleaningUp else { return .terminateCancel } // lần thoát đầu sẽ tự hoàn tất
        let unsaved = RecordingReviewController.unsavedCount
        let isRecording = capture.isRecordingCapturing
        // Đang chuẩn bị / đếm ngược thì chưa có gì để mất.
        guard unsaved > 0 || isRecording else { return .terminateNow }
        guard confirmQuit(unsaved: unsaved, isRecording: isRecording) else { return .terminateCancel }

        isCleaningUp = true
        Task {
            await capture.shutDownRecording()
            await RecordingReviewController.discardAll()
            finishTermination()
        }
        Task {
            try? await Task.sleep(for: cleanupTimeout)
            guard isCleaningUp else { return }
            logger.error("Dọn video chưa lưu quá \(cleanupTimeout, privacy: .public) — thoát luôn")
            finishTermination()
        }
        return .terminateLater
    }

    /// Gọi đúng một lần dù việc dọn xong trước hay hết giờ trước.
    private static func finishTermination() {
        guard isCleaningUp else { return }
        isCleaningUp = false
        NSApp.reply(toApplicationShouldTerminate: true)
    }

    /// true = người dùng chọn "Thoát".
    private static func confirmQuit(unsaved: Int, isRecording: Bool) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Còn video chưa lưu"
        alert.informativeText = explanation(unsaved: unsaved, isRecording: isRecording)
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Thoát").hasDestructiveAction = true
        alert.addButton(withTitle: "Huỷ").keyEquivalent = "\u{1b}"
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn
    }

    private static func explanation(unsaved: Int, isRecording: Bool) -> String {
        let windows = "\(unsaved) video trong cửa sổ “Xem lại video” chưa được lưu"
        switch (unsaved > 0, isRecording) {
        case (true, true):
            return "Đang quay màn hình và còn \(windows). Thoát bây giờ thì bản đang quay và các video này sẽ bị xoá."
        case (true, false):
            return "Còn \(windows). Thoát bây giờ thì các video này sẽ bị xoá."
        default:
            return "Đang quay màn hình. Thoát bây giờ thì bản đang quay sẽ bị xoá."
        }
    }
}
