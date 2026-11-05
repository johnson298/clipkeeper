import CoreGraphics

/// Định dạng file xuất của bản quay màn hình.
public enum VideoFormat: String, CaseIterable, Codable, Sendable {
    case mp4, mov, gif

    public var title: String { rawValue.uppercased() }
    public var fileExtension: String { rawValue }
}

/// Kế hoạch xuất GIF: tốc độ khung và kích thước tối đa.
public enum GifPlan {
    public static let framesPerSecond: Double = 12
    public static let maxSide: CGFloat = 960
    /// GIF giữ mọi khung trong bộ nhớ tới lúc ghi xong, nên giới hạn thời lượng (giây).
    public static let maxDuration: Double = 60

    /// Thời điểm (giây, theo video đã sửa) của từng khung: 0, 1/12, 2/12… < duration.
    public static func frameTimes(duration: Double) -> [Double] {
        guard duration > 0 else { return [] }
        let count = Int((duration * framesPerSecond).rounded(.up))
        return (0..<count).map { Double($0) / framesPerSecond }
    }

    /// Thu nhỏ giữ tỉ lệ để cạnh dài <= maxSide; không phóng to; làm tròn pixel.
    public static func outputSize(for size: CGSize) -> CGSize {
        let scale = min(1, maxSide / max(size.width, size.height, 1))
        // Ảnh rất dẹt: cạnh ngắn không được tròn về 0 px.
        return CGSize(width: max(1, (size.width * scale).rounded()), height: max(1, (size.height * scale).rounded()))
    }
}

/// Vị trí khung camera tròn đặt trên vùng quay.
public enum CameraBubblePlacement {
    public static let diameter: CGFloat = 180
    public static let margin: CGFloat = 24
    public static let minimumDiameter: CGFloat = 60

    /// Khung tròn ở góc phải dưới của `region` (toạ độ Cocoa, gốc dưới-trái), cách mép `margin`.
    /// Vùng quá nhỏ: đường kính = max(minimumDiameter, 0.4 × cạnh ngắn), vẫn nằm trong vùng nếu được.
    public static func frame(in region: CGRect) -> CGRect {
        let d = diameter(for: region)
        let x = max(region.minX, region.maxX - margin - d)
        let y = min(region.minY + margin, max(region.minY, region.maxY - d))
        return CGRect(x: x, y: y, width: d, height: d)
    }

    /// Khung đã đặt sẵn (người dùng kéo ở bước chuẩn bị) khi bắt đầu quay `region`: đổi cỡ theo vùng quanh tâm cũ;
    /// còn nằm trọn trong vùng thì giữ, không thì về góc phải dưới (`frame(in:)`) để camera chắc chắn vào video.
    public static func frame(keeping current: CGRect, in region: CGRect) -> CGRect {
        let d = diameter(for: region)
        let resized = CGRect(x: current.midX - d / 2, y: current.midY - d / 2, width: d, height: d)
        return region.contains(resized) ? resized : frame(in: region)
    }

    private static func diameter(for region: CGRect) -> CGFloat {
        min(diameter, max(minimumDiameter, 0.4 * min(region.width, region.height)))
    }
}

/// Nguồn tiếng chọn ở thanh chuẩn bị quay.
public enum RecordingAudioMode: CaseIterable, Sendable {
    case systemAndMicrophone, system, microphone, none

    public init(systemAudio: Bool, microphone: Bool) {
        switch (systemAudio, microphone) {
        case (true, true): self = .systemAndMicrophone
        case (true, false): self = .system
        case (false, true): self = .microphone
        case (false, false): self = .none
        }
    }

    public var includesSystemAudio: Bool { self == .systemAndMicrophone || self == .system }
    public var includesMicrophone: Bool { self == .systemAndMicrophone || self == .microphone }
}

/// Thiết bị (micro / camera) đã lưu: còn cắm thì dùng, đã rút thì nil (= thiết bị mặc định của hệ thống).
public enum MediaDeviceChoice {
    public static func resolve(saved: String?, available: [String]) -> String? {
        guard let saved, available.contains(saved) else { return nil }
        return saved
    }
}
