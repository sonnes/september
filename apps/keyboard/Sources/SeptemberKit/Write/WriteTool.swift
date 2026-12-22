/// A tool of the header at the top of the Write paper.
public enum WriteTool: CaseIterable, Sendable {
    case present
    case newDocument
    case documents
    case share
    case close

    /// The name of the tool tip.
    public var title: String {
        switch self {
        case .present: "Present"
        case .newDocument: "New"
        case .documents: "Documents"
        case .share: "Share"
        case .close: "Close"
        }
    }

    /// The name that VoiceOver, Voice Control, and Switch Control use.
    public var label: String {
        switch self {
        case .present: "Present document"
        case .newDocument: "New document"
        case .documents: "Documents"
        case .share: "Share document"
        case .close: "Close paper"
        }
    }

    public var symbol: String {
        switch self {
        case .present: "play.fill"
        case .newDocument: "plus"
        case .documents: "rectangle.stack"
        case .share: "square.and.arrow.up"
        case .close: "xmark"
        }
    }
}
