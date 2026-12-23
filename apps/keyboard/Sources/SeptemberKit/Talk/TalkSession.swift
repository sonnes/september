import Combine
import Foundation

/// The text of Talk mode: the bar that the keys type into, and the Said list.
///
/// The bar keeps its text during speech. When the speech ends, the bar is
/// empty again. If the user stops the speech, the text stays in the bar.
@MainActor
public final class TalkSession: ObservableObject {
    @Published public private(set) var text = ""
    public let said: SaidList
    /// The voice that speaks the bar and the Said list.
    public var speech: (any SpeechOutput)?
    /// The Return key speaks the bar. Settings turns it off.
    public var returnSpeaks = true
    /// Called before the bar is spoken, because speaking submits the text.
    public var onSpeak: (() -> Void)?

    /// The text that is in speech now and that leaves the bar when the speech
    /// ends.
    private var speaking: String?

    public init(said: SaidList) {
        self.said = said
    }

    // MARK: - Keys

    /// Types one key into the bar. A Command or Control chord (⌘C) does
    /// nothing, because Talk mode sends no events to the app in front.
    public func press(
        _ key: KeyDefinition,
        modifiers: inout ModifierState,
        layout: KeyCodeMap? = nil
    ) {
        switch key.action {
        case .modifier(let modifier):
            modifiers.tap(modifier)
            return
        case .character(let character):
            let chord = modifiers.chord
            let hasManualShift =
                modifiers.active.contains(.shift)
                && (!modifiers.isAutoShifted
                    || modifiers.mac.contains(.shift)
                    || modifiers.locked.contains(.shift))
            if chord.isEmpty {
                let plain = layout?.display(for: character, modifiers: []) ?? character
                if hasManualShift {
                    if let secondary = key.secondaryLabel {
                        text += layout?.display(for: character, modifiers: .shift) ?? secondary
                    } else {
                        text += modifiers.apply(to: plain)
                    }
                } else if modifiers.isAutoShifted {
                    let isLetter = plain.lowercased() != plain.uppercased()
                    text += (key.secondaryLabel == nil && isLetter) ? plain.uppercased() : plain
                } else if key.secondaryLabel != nil {
                    text += plain
                } else {
                    text += modifiers.apply(to: plain)
                }
            } else if chord == .option {
                var flags: Modifiers = .option
                if hasManualShift { flags.insert(.shift) }
                if let produced = layout?.display(for: character, modifiers: flags) {
                    text += produced
                }
            }
        case .virtual(let virtual):
            switch virtual {
            case .delete: text = String(text.dropLast())
            case .space: text += " "
            case .return where returnSpeaks: speak()
            default: break
            }
        case .function, .system:
            break
        }
        modifiers.consume()
    }

    /// A panel button in Talk mode. A phrase goes into the bar. A shortcut
    /// does nothing.
    public func perform(_ action: PanelAction, modifiers: inout ModifierState) {
        switch action {
        case .text(let phrase): insert(phrase)
        default: break
        }
        modifiers.consume()
    }

    /// Adds a phrase to the bar, with a space before it when the bar holds a
    /// word.
    public func insert(_ phrase: String) {
        if let last = text.last, !last.isWhitespace { text += " " }
        text += phrase
    }

    /// Adds text to the bar as it is, such as the rest of a predicted word.
    public func type(_ typed: String) {
        text += typed
    }

    /// Replaces the last character of the bar, such as a letter with one of
    /// its accents.
    public func replaceLast(with typed: String) {
        text = String(text.dropLast()) + typed
    }

    /// Removes the last `count` characters of the bar, such as a typed word
    /// that a correction replaces.
    public func deleteLast(_ count: Int) {
        text = String(text.dropLast(count))
    }

    public func clear() {
        text = ""
        speaking = nil
    }

    // MARK: - Speech

    /// Speaks the bar and adds it to the Said list. An empty bar does nothing.
    public func speak() {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        onSpeak?()
        speaking = text
        said.add(text)
        speech?.speak(text)
    }

    /// Speaks a line of the Said list again. The bar does not change.
    public func sayAgain(_ line: SaidLine) {
        speaking = nil
        said.markCurrent(line.id)
        speech?.speak(line.text)
    }

    /// Ends the speech. The text stays in the bar.
    public func stop() {
        speaking = nil
        speech?.stop()
    }

    /// Call this when the voice goes back to idle. If the bar still holds the
    /// text that was spoken, the bar becomes empty.
    public func speechEnded() {
        if let speaking, speaking == text { text = "" }
        speaking = nil
    }
}
