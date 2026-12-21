import Foundation

/// The colours of Write that the keyboard does not have.
extension Tokens {
    /// The background of code on the Write paper. In light, it is a faint
    /// tint of the text. In dark, it is the surface of a special key.
    public static let writeCodeTint = ThemeColor(
        light: keyText.light.opacity(0.045), dark: keySpecial.dark)
    /// The text outside the sentence at the caret in Focus mode.
    public static let writeFocusDim = keyText.opacity(Metrics.WriteEditor.focusDim)
    /// The matches of Find on the paper, and the current match.
    public static let writeFindMatch = accent.opacity(0.18)
    public static let writeFindCurrent = accent.opacity(0.42)
    /// The border of an open checkbox.
    public static let writeTaskBorder = labelSecondary
    /// The shadow of the paper cards on the desk.
    public static let writeCardShadow = ThemeColor(
        light: RGBA(hex8: 0x0000002E), dark: RGBA(hex8: 0x0000008C))
    /// The round fill under a tool of the paper header on hover and press.
    public static let writeHeaderHover = keyText.opacity(0.07)
    /// The pill with the place of the paper, and its hover fill.
    public static let writePill = keyText.opacity(0.055)
    public static let writePillHover = accent.opacity(0.12)
}
