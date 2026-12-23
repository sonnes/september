/// What a key shows for the current modifier state.
public struct KeyFace: Sendable, Equatable {
    public enum Glyph: Sendable, Equatable {
        case text(String)
        /// An SF Symbol name.
        case symbol(String)
    }

    public let glyph: Glyph
    /// The secondary symbol drawn above `glyph` when the key displays two
    /// layers, or `nil` when the key shows a single full-size character.
    public let secondary: String?
    /// True when Shift shapes the displayed character.
    public let isShifted: Bool
    /// The state of a modifier key. Other keys are always `.off`.
    public let look: ModifierLook
    public let accessibilityLabel: String

    public init(
        glyph: Glyph,
        secondary: String? = nil,
        isShifted: Bool,
        look: ModifierLook,
        accessibilityLabel: String
    ) {
        self.glyph = glyph
        self.secondary = secondary
        self.isShifted = isShifted
        self.look = look
        self.accessibilityLabel = accessibilityLabel
    }
}

public enum ModifierLook: Sendable, Equatable {
    case off
    /// On for the next key only.
    case latched
    /// On until the next tap.
    case locked
}

extension ModifierState {
    public func look(of modifier: Modifiers) -> ModifierLook {
        if locked.contains(modifier) { return .locked }
        if latched.contains(modifier) || mac.contains(modifier) { return .latched }
        return .off
    }
}

extension KeyDefinition {
    public func face(under state: ModifierState, layout: KeyCodeMap? = nil) -> KeyFace {
        let shifted = state.active.contains(.shift)
        switch action {
        case .function(let number):
            if !state.holdsChord, let media = MediaKey.onFunctionKey(number) {
                return face(.symbol(media.symbolName), label: media.spokenName, shifted: shifted)
            }
            return face(.text(label), label: accessibilityLabel, shifted: shifted)
        case .system(let system):
            return face(.symbol(system.symbolName), label: accessibilityLabel, shifted: shifted)
        case .modifier(let modifier):
            let look = state.look(of: modifier)
            let label = look == .locked ? "\(accessibilityLabel), locked" : accessibilityLabel
            return KeyFace(
                glyph: modifierGlyph(modifier, look: look), isShifted: shifted, look: look,
                accessibilityLabel: label)
        case .character(let base):
            return characterFace(base: base, under: state, layout: layout)
        case .virtual:
            return face(.text(label), label: accessibilityLabel, shifted: shifted)
        }
    }

    private func characterFace(
        base: String, under state: ModifierState, layout: KeyCodeMap?
    ) -> KeyFace {
        let lookup: (Modifiers) -> String? = { layout?.display(for: base, modifiers: $0) }
        let plain = lookup([]) ?? label.lowercased()
        let isLetter = plain.lowercased() != plain.uppercased()
        let hasManualShift =
            state.active.contains(.shift)
            && (!state.isAutoShifted || state.mac.contains(.shift) || state.locked.contains(.shift))

        // 1. Control or Command active: single base key character without Shift or Option symbol layers.
        if !state.active.isDisjoint(with: [.control, .command]) {
            let spoken = isLetter ? plain.uppercased() : plain
            return face(.text(plain), secondary: nil, label: spoken, shifted: false)
        }

        // 2. Option active without Control or Command.
        if state.active.contains(.option) {
            if hasManualShift {
                let primary = lookup([.option, .shift]) ?? secondaryLabel ?? state.apply(to: plain)
                return face(.text(primary), secondary: nil, label: primary, shifted: true)
            }
            let fallback = state.isAutoShifted ? plain : state.apply(to: plain)
            let primary = lookup(.option) ?? fallback
            let secondary: String?
            if let optionShift = lookup([.option, .shift]),
                !optionShift.isEmpty,
                optionShift != primary,
                optionShift != primary.uppercased()
            {
                secondary = optionShift
            } else {
                secondary = nil
            }
            let spoken = secondary.map { "\(primary), shift for \($0)" } ?? primary
            return face(.text(primary), secondary: secondary, label: spoken, shifted: false)
        }

        // 3. Manual or hardware Shift without Control, Command, or Option.
        if hasManualShift {
            if kind == .standard {
                let primary = state.apply(to: plain)
                return face(.text(primary), secondary: nil, label: primary.uppercased(), shifted: true)
            }
            let primary = lookup(.shift) ?? secondaryLabel ?? plain
            return face(.text(primary), secondary: nil, label: primary, shifted: true)
        }

        // 4. Auto-Shift: shifts only standard letters; non-letter dual keys show single unshifted glyph.
        if state.isAutoShifted {
            if kind == .standard, isLetter {
                let primary = plain.uppercased()
                return face(.text(primary), secondary: nil, label: primary, shifted: true)
            }
            return face(.text(plain), secondary: nil, label: plain, shifted: false)
        }

        // 5. Plain or Caps Lock only.
        if kind == .standard {
            let primary = state.apply(to: plain)
            let spoken = isLetter ? plain.uppercased() : primary
            return face(.text(primary), secondary: nil, label: spoken, shifted: false)
        }
        let secondary: String?
        if let candidate = lookup(.shift) ?? secondaryLabel, !candidate.isEmpty, candidate != plain {
            secondary = candidate
        } else {
            secondary = nil
        }
        let spoken = secondary.map { "\(plain), shift for \($0)" } ?? plain
        return face(.text(plain), secondary: secondary, label: spoken, shifted: false)
    }

    private func face(
        _ glyph: KeyFace.Glyph, secondary: String? = nil, label: String, shifted: Bool
    ) -> KeyFace {
        KeyFace(
            glyph: glyph, secondary: secondary, isShifted: shifted, look: .off,
            accessibilityLabel: label)
    }

    private func modifierGlyph(_ modifier: Modifiers, look: ModifierLook) -> KeyFace.Glyph {
        switch modifier {
        case .shift:
            switch look {
            case .off: .symbol("shift")
            case .latched: .symbol("shift.fill")
            case .locked: .symbol("capslock.fill")
            }
        case .capsLock:
            .symbol(look == .off ? "capslock" : "capslock.fill")
        default:
            .text(label)
        }
    }
}
