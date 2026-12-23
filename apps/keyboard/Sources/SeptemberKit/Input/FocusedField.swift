import Foundation

/// What the app in front has focused, as read over the accessibility API.
///
/// Offsets are UTF-16 units because that is what `AXSelectedTextRange` speaks.
public struct FocusedField: Equatable, Sendable {
    /// `nil` when the owning process reports no name.
    public var appName: String?
    /// `nil` when the owning process reports no bundle identifier.
    public var bundleIdentifier: String?
    /// `AXTextField`, `AXTextArea`, `AXComboBox`, or another role.
    public var role: String
    /// `AXSecureTextField`, `AXDesktop`… `nil` when the element has none.
    public var subrole: String?
    public var isEditable: Bool
    /// A password field. macOS hides its value from us, and we must not keep
    /// one of our own.
    public var isSecure: Bool
    /// `nil` when the app exposes no text at all (Terminal, most canvases).
    public var text: String?
    public var selection: NSRange?

    public init(
        appName: String?,
        bundleIdentifier: String? = nil,
        role: String,
        subrole: String? = nil,
        isEditable: Bool,
        isSecure: Bool,
        text: String?,
        selection: NSRange?
    ) {
        self.appName = appName
        self.bundleIdentifier = bundleIdentifier
        self.role = role
        self.subrole = subrole
        self.isEditable = isEditable
        self.isSecure = isSecure
        self.text = text
        self.selection = selection
    }

    /// The subrole of a password field.
    public static let secureSubrole = "AXSecureTextField"

    public static func isSecure(subrole: String?) -> Bool {
        subrole == secureSubrole
    }

    /// The roles of a text input. Terminal exposes a text area with no
    /// settable value, so the role counts by itself.
    static let textRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]

    /// The subroles that never take text. The Finder desktop reports a caret.
    static let nonTextSubroles: Set<String> = ["AXDesktop"]

    /// True when the focused element takes text: a password field, an
    /// editable value, or a text role. A button, a list, the desktop, or a
    /// web page that the user only reads is not, even with a selection.
    public var isTextInput: Bool {
        if let subrole, Self.nonTextSubroles.contains(subrole) { return false }
        return isSecure || isEditable || Self.textRoles.contains(role)
    }

    /// The part of a long field to read: `radius` UTF-16 units on each side of
    /// the selection, inside a field of `count` units. `selection` is the
    /// selection measured from the start of that part.
    public static func readWindow(
        count: Int,
        selection: NSRange,
        radius: Int
    ) -> (window: NSRange, selection: NSRange) {
        let start = max(0, selection.location - radius)
        let length = min(count - start, selection.length + 2 * radius)
        return (
            NSRange(location: start, length: length),
            NSRange(location: selection.location - start, length: selection.length)
        )
    }

    /// Strips `U+FEFF` void spacers from each slice of a text-marker paragraph
    /// read and returns the cleaned text and exact UTF-16 selection.
    public static func cleanMarkerRead(
        before: String,
        selected: String = "",
        after: String
    ) -> (text: String, selection: NSRange) {
        let cleanBefore = stripZeroWidthNoBreakSpaces(before)
        let cleanSelected = stripZeroWidthNoBreakSpaces(selected)
        let cleanAfter = stripZeroWidthNoBreakSpaces(after)
        return (
            text: cleanBefore + cleanSelected + cleanAfter,
            selection: NSRange(
                location: cleanBefore.utf16.count,
                length: cleanSelected.utf16.count
            )
        )
    }

    /// Strips `U+FEFF` void spacers from a fallback `(text, selection)` read
    /// while adjusting the UTF-16 selection offsets across the removed spacers.
    public static func cleanFallbackRead(
        text: String,
        selection: NSRange?
    ) -> (text: String, selection: NSRange) {
        let utf16 = text.utf16
        let count = utf16.count
        let clampedLocation: Int
        let clampedLength: Int
        if let selection, selection.location != NSNotFound {
            clampedLocation = min(max(0, selection.location), count)
            let rawLength = selection.length == NSNotFound ? 0 : selection.length
            clampedLength = min(max(0, rawLength), count - clampedLocation)
        } else {
            clampedLocation = count
            clampedLength = 0
        }
        let start = scalarAlignedIndex(in: text, utf16Offset: clampedLocation)
        let end = scalarAlignedIndex(in: text, utf16Offset: clampedLocation + clampedLength)
        return cleanMarkerRead(
            before: String(text[..<start]),
            selected: String(text[start..<end]),
            after: String(text[end...])
        )
    }

    private static func stripZeroWidthNoBreakSpaces(_ text: String) -> String {
        guard text.utf16.contains(0xFEFF) else { return text }
        return String(text.unicodeScalars.filter { $0.value != 0xFEFF })
    }

    private static func scalarAlignedIndex(in text: String, utf16Offset: Int) -> String.Index {
        let utf16 = text.utf16
        var idx = utf16.index(utf16.startIndex, offsetBy: min(max(0, utf16Offset), utf16.count))
        if idx < utf16.endIndex, idx > utf16.startIndex, (0xDC00...0xDFFF).contains(utf16[idx]) {
            idx = utf16.index(before: idx)
        }
        return idx.samePosition(in: text) ?? text.endIndex
    }

    /// How the input bar should show this field, or `nil` when the field gives
    /// us nothing to show and our own echo has to stand in.
    public var display: InputMirror? {
        if isSecure { return .secure }
        guard isEditable, let text else { return nil }

        let length = text.utf16.count
        // A missing selection means "we do not know" — the caret goes where the
        // next character would land.
        let caret = min(max(0, selection?.location ?? length), length)
        let selectionLength = min(max(0, selection?.length ?? 0), length - caret)
        return .mirrored(text: text, caret: caret, selectionLength: selectionLength)
    }

    /// The field with no text, for a field that holds private text.
    var withoutText: FocusedField {
        var field = self
        field.text = nil
        field.selection = nil
        return field
    }
}

/// What the input bar is showing: the focused field's own text, our echo of
/// what we typed, or nothing at all for a password.
public enum InputMirror: Equatable, Sendable {
    /// No readable field — this is what Keyboard itself has typed.
    case local(text: String)
    /// The focused field's text, with its caret and selection.
    case mirrored(text: String, caret: Int, selectionLength: Int)
    /// A password field. Neither mirrored nor echoed.
    case secure

    public var text: String {
        switch self {
        case .local(let text): text
        case .mirrored(let text, _, _): text
        case .secure: ""
        }
    }

    public var isEmpty: Bool {
        if case .secure = self { return true }
        return text.isEmpty
    }

    /// The three runs of the one line that the bar draws: the line of the
    /// field that holds the caret. A selection that crosses lines ends at the
    /// end of its first line. Offsets are UTF-16, as in `split`.
    public static func caretLine(
        _ text: String,
        caret: Int,
        selectionLength: Int
    ) -> (before: String, selected: String, after: String) {
        let string = text as NSString
        let caret = min(max(0, caret), string.length)
        let before = string.rangeOfCharacter(
            from: .newlines, options: .backwards, range: NSRange(location: 0, length: caret))
        let start = before.location == NSNotFound ? 0 : before.location + before.length
        let after = string.rangeOfCharacter(
            from: .newlines, range: NSRange(location: caret, length: string.length - caret))
        let end = after.location == NSNotFound ? string.length : after.location
        let line = string.substring(with: NSRange(location: start, length: end - start))
        let selected = min(max(0, selectionLength), end - caret)
        return split(line, caret: caret - start, selectionLength: selected)
    }

    /// The three runs the bar draws: text before the caret, the selection, and
    /// the rest. Split on UTF-16 offsets, the units the field reports.
    public static func split(
        _ text: String,
        caret: Int,
        selectionLength: Int
    ) -> (before: String, selected: String, after: String) {
        let utf16 = text.utf16
        let clampedCaret = min(max(0, caret), utf16.count)
        let clampedLength = min(max(0, selectionLength), utf16.count - clampedCaret)
        let start = utf16.index(utf16.startIndex, offsetBy: clampedCaret)
        let end = utf16.index(start, offsetBy: clampedLength)
        // Offsets can land inside a surrogate pair (a caret between the halves
        // of an emoji); String(_:) fails there, so fall back to no split.
        guard
            let before = String(utf16[utf16.startIndex..<start]),
            let selected = String(utf16[start..<end]),
            let after = String(utf16[end..<utf16.endIndex])
        else { return (text, "", "") }
        return (before, selected, after)
    }
}
