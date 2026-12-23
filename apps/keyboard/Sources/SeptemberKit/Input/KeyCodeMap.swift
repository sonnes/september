/// Character → (virtual key, modifiers) for the *current* keyboard layout.
///
/// Hardcoding US QWERTY would break every other layout, so the map is built by
/// asking the layout what each key produces. The probe is injected: the app
/// passes the real `UCKeyTranslate`-backed one, tests pass a table.
public struct KeyCodeMap: Sendable {
    public struct Resolved: Sendable, Equatable {
        public let virtualKey: UInt16
        public let modifiers: Modifiers
    }

    private struct DisplayEntry: Hashable, Sendable {
        let virtualKey: UInt16
        let modifiers: Modifiers
    }

    private static let layers: [Modifiers] = [[], .shift, .option, [.option, .shift]]

    private let table: [String: Resolved]
    private let shortcutTable: [String: Resolved]
    private let unshiftedKeys: [String: UInt16]
    private let displays: [DisplayEntry: String]

    /// - Parameters:
    ///   - probe: what the layout produces for a key code held with the given
    ///     modifiers, or nil if it produces nothing.
    ///   - shortcutProbe: the same for the ASCII-capable layout. macOS uses
    ///     that layout for a shortcut on a layout without Latin letters.
    ///   - displayProbe: what a key cap displays for a key code held with the
    ///     given modifiers (including dead-key accent glyphs). Defaults to
    ///     `probe` when `nil`.
    public init(
        probe: (UInt16, Modifiers) -> String?,
        shortcutProbe: ((UInt16, Modifiers) -> String?)? = nil,
        displayProbe: ((UInt16, Modifiers) -> String?)? = nil
    ) {
        table = Self.table(probe)
        shortcutTable = shortcutProbe.map(Self.table) ?? [:]

        var unshifted: [String: UInt16] = [:]
        var displayTable: [DisplayEntry: String] = [:]
        for code: UInt16 in 0..<128 {
            if let plain = probe(code, []), !plain.isEmpty, unshifted[plain] == nil {
                unshifted[plain] = code
            }
            for modifiers in Self.layers {
                let candidate = displayProbe != nil ? displayProbe!(code, modifiers) : probe(code, modifiers)
                if let shown = candidate, !shown.isEmpty {
                    displayTable[DisplayEntry(virtualKey: code, modifiers: modifiers)] = shown
                }
            }
        }
        unshiftedKeys = unshifted
        displays = displayTable
    }

    private static func table(_ probe: (UInt16, Modifiers) -> String?) -> [String: Resolved] {
        var table: [String: Resolved] = [:]
        for modifiers in layers {
            for code: UInt16 in 0..<128 {
                guard let produced = probe(code, modifiers), !produced.isEmpty else { continue }
                if table[produced] == nil {
                    table[produced] = Resolved(virtualKey: code, modifiers: modifiers)
                }
            }
        }
        return table
    }

    public func keystroke(for text: String) -> Resolved? {
        table[text]
    }

    /// The key for the character of a shortcut, such as the Z of ⌘Z.
    public func shortcutKeystroke(for character: String) -> Resolved? {
        table[character] ?? shortcutTable[character]
    }

    /// What the layout displays on the key whose unshifted character is `base`
    /// when `modifiers` are active.
    public func display(for base: String, modifiers: Modifiers) -> String? {
        guard let virtualKey = unshiftedKeys[base] else { return nil }
        return displays[DisplayEntry(virtualKey: virtualKey, modifiers: modifiers)]
    }
}
