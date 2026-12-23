import Carbon.HIToolbox
import Foundation

/// Builds a `KeyCodeMap` from the keyboard layout the user actually has
/// selected, so Keyboard types the right characters on AZERTY, Dvorak, etc.
public enum SystemKeyboardLayout {
    public static func currentMap() -> KeyCodeMap {
        let currentData = layoutData(TISCopyCurrentKeyboardLayoutInputSource())
        let asciiData = layoutData(TISCopyCurrentASCIICapableKeyboardLayoutInputSource())
        return KeyCodeMap(
            probe: probe(layoutData: currentData),
            shortcutProbe: probe(layoutData: asciiData),
            displayProbe: displayProbe(layoutData: currentData)
        )
    }

    private static func probe(layoutData data: Data?) -> KeyLayoutProbe {
        guard let data else { return { _, _ in nil } }
        return { code, modifiers in
            translate(
                keyCode: code,
                modifiers: modifiers,
                layoutData: data,
                action: UInt16(kUCKeyActionDown),
                options: OptionBits(kUCKeyTranslateNoDeadKeysBit)
            )
        }
    }

    private static func displayProbe(layoutData data: Data?) -> KeyLayoutProbe {
        guard let data else { return { _, _ in nil } }
        return { code, modifiers in
            translate(
                keyCode: code,
                modifiers: modifiers,
                layoutData: data,
                action: UInt16(kUCKeyActionDisplay),
                options: 0
            )
        }
    }

    /// What the current layout types for a key code. The import of My Panel
    /// reads recorded key codes with it.
    public static func currentProbe() -> KeyLayoutProbe {
        probe(layoutData: layoutData(TISCopyCurrentKeyboardLayoutInputSource()))
    }

    /// The first language of the selected keyboard layout, such as "en",
    /// for the spell checker. The Apple Accessibility Keyboard sets the
    /// language of its candidates the same way.
    public static func currentLanguage() -> String? {
        guard
            let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
            let raw = TISGetInputSourceProperty(source, kTISPropertyInputSourceLanguages)
        else { return nil }
        let languages = Unmanaged<CFArray>.fromOpaque(raw).takeUnretainedValue() as? [String]
        return languages?.first
    }

    /// Fires whenever the user switches input source; the caller rebuilds.
    public static let inputSourceChanged = Notification.Name(
        kTISNotifySelectedKeyboardInputSourceChanged as String
    )

    private static func layoutData(_ source: Unmanaged<TISInputSource>?) -> Data? {
        guard let source = source?.takeRetainedValue(),
            let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return nil }
        return Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
    }

    private static func translate(
        keyCode: UInt16,
        modifiers: Modifiers,
        layoutData: Data,
        action: UInt16,
        options: OptionBits
    ) -> String? {
        var carbonModifiers: UInt32 = 0
        if modifiers.contains(.shift) { carbonModifiers |= UInt32(shiftKey >> 8) }
        if modifiers.contains(.option) { carbonModifiers |= UInt32(optionKey >> 8) }

        var deadKeyState: UInt32 = 0
        var length = 0
        var characters = [UniChar](repeating: 0, count: 4)

        let status = layoutData.withUnsafeBytes { buffer -> OSStatus in
            guard let base = buffer.baseAddress else { return OSStatus(paramErr) }
            let layout = base.assumingMemoryBound(to: UCKeyboardLayout.self)
            return UCKeyTranslate(
                layout,
                keyCode,
                action,
                carbonModifiers,
                UInt32(LMGetKbdType()),
                options,
                &deadKeyState,
                characters.count,
                &length,
                &characters
            )
        }

        guard status == noErr, length > 0 else { return nil }
        let result = String(utf16CodeUnits: characters, count: length)
        // Control characters (return, tab, escape) are posted as virtual keys,
        // never resolved through the layout.
        return result.unicodeScalars.allSatisfy { $0.value >= 32 } ? result : nil
    }
}
