import AppKit
import AVFoundation

/// Quyền micro / camera (quay màn hình có thuyết minh, khung camera).
@MainActor
enum MediaPermissions {
    enum Kind { case microphone, camera }

    private static func mediaType(_ kind: Kind) -> AVMediaType {
        switch kind {
        case .microphone: .audio
        case .camera: .video
        }
    }

    static func isAuthorized(_ kind: Kind) -> Bool {
        AVCaptureDevice.authorizationStatus(for: mediaType(kind)) == .authorized
    }

    /// Chưa từng hỏi: `request` sẽ hiện hộp thoại xin quyền của hệ thống.
    static func isUndetermined(_ kind: Kind) -> Bool {
        AVCaptureDevice.authorizationStatus(for: mediaType(kind)) == .notDetermined
    }

    /// Chưa hỏi → hỏi hệ thống; đã từ chối → false ngay.
    static func request(_ kind: Kind) async -> Bool {
        let type = mediaType(kind)
        switch AVCaptureDevice.authorizationStatus(for: type) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: type)
        default: return false
        }
    }

    static func openSettings(_ kind: Kind) {
        let pane = kind == .microphone ? "Privacy_Microphone" : "Privacy_Camera"
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }
}
