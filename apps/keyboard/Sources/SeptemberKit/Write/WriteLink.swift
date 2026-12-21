import Foundation

/// A link that the user opened in the editor.
public enum WriteLink: Hashable, Sendable {
    /// A `[[` link to another document, by its title.
    case wiki(target: String)
    /// A web or mail link, as the text gives it.
    case url(String)
}
