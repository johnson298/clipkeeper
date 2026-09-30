public enum ClipKind: String, Codable, CaseIterable, Sendable {
    case text
    case richText
    case image
    case file
    case url
}
