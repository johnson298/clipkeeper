@preconcurrency import AVFoundation

/// Một micro / camera đang cắm vào máy.
struct MediaDevice: Equatable {
    let id: String
    let name: String
}

/// Liệt kê micro / camera cho menu thanh chuẩn bị quay. Gọi lúc mở menu nên luôn đúng thiết bị đang cắm.
@MainActor
enum MediaDevices {
    static func microphones() -> [MediaDevice] {
        // Thiết bị có thể xuất hiện ở cả hai loại: bỏ trùng theo uniqueID.
        devices(types: [.microphone, .external], mediaType: .audio)
    }

    /// Continuity Camera (iPhone) báo là `builtInWideAngleCamera` khi app không bật loại riêng — đã nằm trong danh sách.
    static func cameras() -> [MediaDevice] {
        devices(types: [.builtInWideAngleCamera, .external], mediaType: .video)
    }

    static var defaultMicrophoneName: String? {
        AVCaptureDevice.default(for: .audio)?.localizedName
    }

    /// Camera mặc định — được đánh dấu khi chưa chọn camera nào. Không dùng `systemPreferredCamera`: nó có thể là
    /// camera ảo Desk View (camera MacBook cắt chĩa xuống mặt bàn) do app khác đặt.
    static var defaultCameraID: String? {
        AVCaptureDevice.default(for: .video)?.uniqueID
    }

    /// Camera theo `id`; không còn cắm (hoặc nil) thì camera mặc định.
    static func camera(id: String?) -> AVCaptureDevice? {
        id.flatMap(AVCaptureDevice.init(uniqueID:)) ?? AVCaptureDevice.default(for: .video)
    }

    private static func devices(types: [AVCaptureDevice.DeviceType], mediaType: AVMediaType) -> [MediaDevice] {
        let found = AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: mediaType, position: .unspecified).devices
        var seen = Set<String>()
        return found.compactMap { device in
            guard seen.insert(device.uniqueID).inserted else { return nil }
            return MediaDevice(id: device.uniqueID, name: device.localizedName)
        }
    }
}
