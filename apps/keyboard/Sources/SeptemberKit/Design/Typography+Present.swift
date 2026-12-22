import AppKit

extension Typography {
    typealias PresentSize = Metrics.Present

    /// A title of a slide: SF Pro, bold. `size` is in points of the slide.
    public static func presentTitle(_ size: CGFloat) -> NSFont { .systemFont(ofSize: size, weight: .bold) }
    /// A heading below the title, a subtitle, and list items.
    public static func presentHeading(_ size: CGFloat) -> NSFont { .systemFont(ofSize: size, weight: .semibold) }
    public static func presentBody(_ size: CGFloat) -> NSFont { .systemFont(ofSize: size, weight: .regular) }
    /// A quote and a statement: New York, the serif of the system.
    public static func presentSerif(_ size: CGFloat) -> NSFont {
        let system = NSFont.systemFont(ofSize: size)
        guard let serif = system.fontDescriptor.withDesign(.serif) else { return system }
        return NSFont(descriptor: serif, size: size) ?? system
    }
    public static func presentCode(_ size: CGFloat) -> NSFont { .monospacedSystemFont(ofSize: size, weight: .regular) }
    /// The number of the slide, and the label of a code card.
    public static func presentCaption(_ size: CGFloat) -> NSFont { .monospacedDigitSystemFont(ofSize: size, weight: .medium) }
    /// The subtitles: SF Pro, medium, for reading at a distance.
    public static func presentSubtitles(_ size: CGFloat) -> NSFont { .systemFont(ofSize: size, weight: .medium) }

    /// The status pill and the pace of the bar of controls.
    public static var presentBarLabel: NSFont { .monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold) }
}
