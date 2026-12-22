import Foundation

/// The colours of the Audience Slide Window of Present.
extension Tokens {
    /// The slide: warm paper in light, deep ink in dark.
    public static let presentSlide = ThemeColor(light: RGBA(hex: 0xFCFBF9), dark: RGBA(hex: 0x111319))
    /// The text of a slide, and its quiet text: a subtitle, an attribution,
    /// a marker, and the number of the slide.
    public static let presentInk = keyText
    public static let presentMuted = labelSecondary
    /// The card of code and the lines of a table on a slide.
    public static let presentCard = ThemeColor(
        light: keyText.light.opacity(0.045), dark: RGBA(hex8: 0xFFFFFF0F))
    public static let presentRule = strokeStandard
    /// The bar of a quote, a bullet, and a checked task.
    public static let presentAccent = accent
    /// The band of the subtitles, and the pill of the spoken word in it.
    public static let presentSubtitleBand = ThemeColor(
        light: RGBA(hex8: 0x1C1C22E0), dark: RGBA(hex8: 0x000000C8))
    public static let presentSubtitleText = ThemeColor(light: RGBA(hex: 0xF7F7FA), dark: RGBA(hex: 0xF0F0F5))
    public static let presentSubtitleWord = accent.opacity(0.55)
    /// The bar of controls below the slide, its top rule, and the fill of
    /// a button under the pointer and of Play.
    public static let presentBar = panelBackground
    public static let presentBarRule = presentRule
    public static let presentBarHover = keyText.opacity(0.08)
    public static let presentBarPrimary = keyText.opacity(0.06)
}
