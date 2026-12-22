import AppKit

extension Typography {
    typealias WriteSize = Metrics.WriteEditor

    /// Body text on the paper: New York, the serif of the system.
    public static var writeBody: NSFont { writeSerif(size: WriteSize.textSize) }

    /// A heading: SF Pro, bold for level 1 and semibold for the others.
    public static func writeHeading(level: Int) -> NSFont {
        let scale = WriteSize.headingScale[min(max(level, 1), WriteSize.headingScale.count) - 1]
        return .systemFont(ofSize: scale * WriteSize.textSize, weight: level == 1 ? .bold : .semibold)
    }

    /// Code, fences, and the lines of a pipe table.
    public static var writeCode: NSFont {
        .monospacedSystemFont(ofSize: WriteSize.codeScale * WriteSize.textSize, weight: .regular)
    }

    /// `font` with bold or italic added, for the marks of a line.
    public static func write(_ font: NSFont, bold: Bool, italic: Bool) -> NSFont {
        var traits = font.fontDescriptor.symbolicTraits
        if bold { traits.insert(.bold) }
        if italic { traits.insert(.italic) }
        return NSFont(descriptor: font.fontDescriptor.withSymbolicTraits(traits), size: font.pointSize) ?? font
    }

    private static func writeSerif(size: CGFloat) -> NSFont {
        let system = NSFont.systemFont(ofSize: size)
        guard let serif = system.fontDescriptor.withDesign(.serif) else { return system }
        return NSFont(descriptor: serif, size: size) ?? system
    }

    /// The Find field on the paper, and its count of matches.
    public static var writeFindField: NSFont { .systemFont(ofSize: 13) }
    public static var writeFindMatches: NSFont { .monospacedDigitSystemFont(ofSize: 12, weight: .regular) }
    /// A title in the list of a `[[` link.
    public static var writeCompletion: NSFont { .systemFont(ofSize: 13) }
    /// The hint of an audio tag in the list of a `[`.
    public static var writeCompletionHint: NSFont { .systemFont(ofSize: 11.5) }

    /// An audio tag on the paper: a smaller, medium sans-serif in its pill.
    public static var writeAudioTag: NSFont {
        .systemFont(ofSize: WriteSize.audioTagScale * WriteSize.textSize, weight: .medium)
    }

    /// The save error at the top of the paper.
    public static var writeNotice: NSFont { .systemFont(ofSize: 11) }
    /// The place of the paper in the header pill, such as `1 / 2`.
    public static var writePill: NSFont { .monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold) }

    public static var writeCardTitle: NSFont { .systemFont(ofSize: 15, weight: .semibold) }
    /// The lines of a document and its date on its card.
    public static var writeCardLine: NSFont { .systemFont(ofSize: 11) }
    /// The New Document card.
    public static var writeCardNew: NSFont { .systemFont(ofSize: 15, weight: .medium) }
    public static var writeFind: NSFont { .systemFont(ofSize: 16) }
    /// The number of documents beside the Find field.
    public static var writeFindCount: NSFont { .systemFont(ofSize: 13) }
    /// The actions of the selected card, and the Undo notice.
    public static var writeDeskAction: NSFont { .systemFont(ofSize: 13.5, weight: .medium) }
}
