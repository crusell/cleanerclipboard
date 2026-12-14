/// What a history item holds, judged by its richest kept representation.
public enum Kind: String, Codable, CaseIterable, Sendable {
    case text, richText, image, file, link, colour

    /// The label in a row, after the content line.
    public var label: String {
        switch self {
        case .text: "Text"
        case .richText: "Rich text"
        case .image: "Image"
        case .file: "File"
        case .link: "Link"
        case .colour: "Colour"
        }
    }
}
