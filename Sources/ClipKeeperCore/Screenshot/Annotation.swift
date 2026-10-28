import CoreGraphics

/// Công cụ chú thích trên ảnh chụp.
public enum AnnotationTool: String, CaseIterable, Codable, Sendable {
    case arrow, line, rectangle, ellipse, pen, highlighter, text, blur, counter
}

/// Màu RGBA (0...1), độc lập với AppKit.
public struct RGBAColor: Codable, Hashable, Sendable {
    public var red, green, blue, alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red; self.green = green; self.blue = blue; self.alpha = alpha
    }

    /// 8 màu: đỏ (mặc định, index 0), cam, vàng, xanh lá, xanh dương, tím, đen, trắng.
    public static let palette: [RGBAColor] = [
        RGBAColor(red: 1, green: 0.23, blue: 0.19, alpha: 1),
        RGBAColor(red: 1, green: 0.58, blue: 0, alpha: 1),
        RGBAColor(red: 1, green: 0.8, blue: 0, alpha: 1),
        RGBAColor(red: 0.2, green: 0.78, blue: 0.35, alpha: 1),
        RGBAColor(red: 0, green: 0.48, blue: 1, alpha: 1),
        RGBAColor(red: 0.69, green: 0.32, blue: 0.87, alpha: 1),
        RGBAColor(red: 0, green: 0, blue: 0, alpha: 1),
        RGBAColor(red: 1, green: 1, blue: 1, alpha: 1),
    ]

    public var cgColor: CGColor {
        CGColor(srgbRed: CGFloat(red), green: CGFloat(green), blue: CGFloat(blue), alpha: CGFloat(alpha))
    }
}

/// Độ dày nét (point).
public enum StrokeWidth: Int, CaseIterable, Codable, Sendable {
    case thin = 2, medium = 4, thick = 8
}

/// Một nét chú thích.
public struct Annotation: Equatable, Sendable {
    public var tool: AnnotationTool
    public var color: RGBAColor
    public var width: StrokeWidth
    /// arrow/line/rectangle/ellipse/blur: [start, end]; pen/highlighter: đường đi;
    /// text: [gốc trên-trái]; counter: [tâm].
    public var points: [CGPoint]
    /// Chỉ dùng cho `.text`.
    public var text: String
    /// Chỉ dùng cho `.counter`.
    public var number: Int

    public init(tool: AnnotationTool, color: RGBAColor = RGBAColor.palette[0], width: StrokeWidth = .medium,
                points: [CGPoint], text: String = "", number: Int = 0) {
        self.tool = tool; self.color = color; self.width = width
        self.points = points; self.text = text; self.number = number
    }

    /// Khung bao của các điểm (dùng cho blur và kiểm tra rỗng); `.zero` nếu không có điểm.
    public var bounds: CGRect {
        guard let first = points.first else { return .zero }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in points {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}

/// Tập chú thích kèm lịch sử undo/redo.
public struct AnnotationDocument: Equatable, Sendable {
    public private(set) var annotations: [Annotation] = []
    private var redoStack: [Annotation] = []

    public init() {}

    public var canUndo: Bool { !annotations.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    /// Số thứ tự tiếp theo cho counter: lớn nhất hiện có + 1, bắt đầu từ 1.
    public var nextCounterNumber: Int {
        (annotations.filter { $0.tool == .counter }.map(\.number).max() ?? 0) + 1
    }

    /// Thêm nét mới và xoá nhánh redo.
    public mutating func add(_ a: Annotation) {
        annotations.append(a)
        redoStack.removeAll()
    }

    public mutating func undo() {
        guard let last = annotations.popLast() else { return }
        redoStack.append(last)
    }

    public mutating func redo() {
        guard let next = redoStack.popLast() else { return }
        annotations.append(next)
    }
}
