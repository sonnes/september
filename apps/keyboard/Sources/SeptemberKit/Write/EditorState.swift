import Foundation

/// The paragraph at the caret of the Write editor. The offsets are UTF-16
/// units, the same as the accessibility API.
public struct EditorCaret: Equatable, Sendable {
    public let text: String
    public let caret: Int
    public let length: Int

    public init(text: String, caret: Int, length: Int) {
        self.text = text
        self.caret = caret
        self.length = length
    }
}
