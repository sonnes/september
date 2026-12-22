import CoreGraphics
import Foundation
import QuartzCore

extension Metrics {
    /// The sizes of the Write paper.
    public enum WriteEditor {
        /// The text size of body text on the paper. An `em` value is a
        /// multiple of the text size of its block.
        public static let textSize: CGFloat = 18
        /// The line height of body text, in `em`.
        public static let lineHeight: CGFloat = 1.65
        /// The space after a paragraph, a list, a quote, or code, in `em`.
        public static let blockGap: CGFloat = 0.85
        /// The space after a list item, in `em`.
        public static let listGap: CGFloat = 0.25
        /// The text size of the heading levels 1, 2, 3, and 4 to 6, in `em`.
        public static let headingScale: [CGFloat] = [1.9, 1.35, 1.12, 1]
        /// The line height of a heading, in `em` of the heading.
        public static let headingLineHeight: CGFloat = 1.25
        /// The space before a heading, in `em` of body text. The first line
        /// of the document has none.
        public static let headingSpaceBefore: CGFloat = 1.6
        /// The text size of code, in `em`.
        public static let codeScale: CGFloat = 0.86
        public static let codeCornerRadius: CGFloat = 8
        /// The space between the text of a code block and its box.
        public static let codePadding = CGSize(width: 10, height: 6)
        /// The space between inline code and its pill.
        public static let inlineCodePadding = CGSize(width: 3, height: 1)
        public static let inlineCodeCornerRadius: CGFloat = 4
        /// The text size of an audio tag, in `em`.
        public static let audioTagScale: CGFloat = 0.78
        /// The space between an audio tag and its pill.
        public static let audioTagPadding = CGSize(width: 4, height: 2)
        public static let audioTagCornerRadius: CGFloat = 7
        /// The voice mark in the gutter of a spoken paragraph: three bars,
        /// as heights in `em` of body text, right of the gutter middle.
        public static let voiceMarkBars: [CGFloat] = [0.32, 0.62, 0.44]
        public static let voiceMarkBarWidth: CGFloat = 2
        public static let voiceMarkBarGap: CGFloat = 2
        /// The space between the voice mark and the prose.
        public static let voiceMarkGap: CGFloat = 16
        /// The space around the voice mark that a click still hits.
        public static let voiceMarkHitSlop: CGFloat = 6
        public static let voiceMarkOpacity: Double = 0.6
        /// The width of the gutter at the left of the prose, where the marks
        /// of the headings, the lists, and the quotes hang.
        public static let gutterWidth: CGFloat = 48
        /// The indent of each nested level of a list.
        public static let listIndent: CGFloat = 24
        /// The spaces of one level of a list, and of Tab in code.
        public static let indentSpaces = 2
        /// The space between a quote bar and the mark of the quote.
        public static let quoteBarGap: CGFloat = 6
        /// The space between a quote bar and the text of the quote.
        public static let quoteIndent: CGFloat = 16
        public static let quoteBarWidth: CGFloat = 2
        public static let ruleThickness: CGFloat = 1
        /// The checkbox of a task, in `em` of its line.
        public static let taskBox: CGFloat = 0.8
        public static let taskBoxRadius: CGFloat = 0.2
        public static let taskBoxBorder: CGFloat = 1.5
        /// The space between a checkbox and the text of its task.
        public static let taskGap: CGFloat = 8
        /// The space between the marks of a rule and its line.
        public static let ruleGap: CGFloat = 8
        /// The check mark, as points in the box, from its top left, with y down.
        public static let taskMark: [CGPoint] = [
            CGPoint(x: 0.27, y: 0.52), CGPoint(x: 0.44, y: 0.69), CGPoint(x: 0.74, y: 0.33),
        ]
        public static let taskMarkWidth: CGFloat = 2
        /// The space around a checkbox that a click still hits.
        public static let taskHitSlop: CGFloat = 4
        /// The caret, wider than the system caret.
        public static let caretWidth: CGFloat = 2.5
        public static let caretCornerRadius: CGFloat = 1.25
        /// The caret is this many times as tall as the glyphs of its line,
        /// and never taller than the line.
        public static let caretHeightScale: CGFloat = 1.1
        /// The dimmed text of Focus mode, as the opacity of the text.
        public static let focusDim: Double = 0.28
        /// The Find bar at the top right of the paper.
        public static let findInset: CGFloat = 12
        public static let findHeight: CGFloat = 32
        public static let findFieldWidth: CGFloat = 180
        public static let findPadding: CGFloat = 8
        public static let findSpacing: CGFloat = 4
        public static let findCornerRadius: CGFloat = 10
        /// The list of documents for a `[[` link.
        public static let completionWidth: CGFloat = 260
        public static let completionRowHeight: CGFloat = 28
        public static let completionPadding: CGFloat = 4
        public static let completionCornerRadius: CGFloat = 10
        /// The space between the `[[` and the list.
        public static let completionGap: CGFloat = 4
        /// The widest text column, about 70 characters of body text.
        public static let textWidth: CGFloat = 600
        /// The space at the left and the right of the text.
        public static let sideMargin: CGFloat = 56
        /// The space above and below the text on the paper.
        public static let paperMargin: CGFloat = 48
        public static let paperCornerRadius: CGFloat = Detached.cornerRadius
        /// The header at the top of each paper, inside its top margin: the
        /// paper pill at the left, a save error, and the tools at the right.
        public static let headerHeight: CGFloat = 36
        public static let headerInset: CGFloat = 14
        /// The round hit target of a tool of the header.
        public static let headerButtonSize: CGFloat = 28
        public static let headerButtonSpacing: CGFloat = 2
        public static let headerSymbolSize: CGFloat = 13
        /// The space between the pill, the save error, and the tools.
        public static let headerGap: CGFloat = 8
        /// The pill with the place of the paper, such as `1 / 2`.
        public static let pillHeight: CGFloat = 20
        public static let pillPadding: CGFloat = 8
        /// The opacity of the text and the header of a paper that is not
        /// active. The sheet of the paper stays opaque.
        public static let restingOpacity: CGFloat = 0.76
        /// The step up of a paper that takes the focus.
        public static let switchLift: CGFloat = 10
        /// The step down of a paper that closes.
        public static let closeDrop: CGFloat = 14
        /// A new paper next to an open paper rises this far into its place,
        /// from a strip of this height.
        public static let dealRise: CGFloat = 20
        public static let dealStartHeight: CGFloat = 72
        /// The step of each next open paper in the cascade: to the right,
        /// and up from the bottom of the page.
        public static let cascadeOffset = CGSize(width: 28, height: 24)
        /// The height of the band at the top of the paper that drags the
        /// paper, as a title bar does.
        public static let dragBandHeight: CGFloat = 28
        /// The rim inside each edge of the paper that resizes it.
        public static let resizeEdge: CGFloat = 5
        /// A corner of the rim takes this length along each of its two
        /// edges, as an L. It ends before the Close button of the header.
        public static let resizeCorner: CGFloat = 14
        /// The smallest paper that a resize makes.
        public static let minimumPaperSize = CGSize(width: 320, height: 140)
    }

    /// The 4:5 image cards that Share makes of a paper, and the share panel.
    public enum WriteShare {
        /// A card is 1080 by 1350 pixels: 540 by 675 points at a scale of 2.
        public static let cardSize = CGSize(width: 540, height: 675)
        public static let scale: CGFloat = 2
        /// The space at the left and the right of the text, as on the paper.
        public static let sideMargin: CGFloat = 56
        public static let topMargin: CGFloat = 56
        public static let bottomMargin: CGFloat = 56
        /// The middle of the page number, above the bottom of the card.
        public static let footerOffset: CGFloat = 34
        /// The most pages of one share, so that the layout always ends.
        public static let maxPages = 200

        public static let panelWidth: CGFloat = 264
        public static let panelPadding: CGFloat = 6
        public static let panelCornerRadius: CGFloat = 10
        /// The space between the Share button and the panel.
        public static let panelGap: CGFloat = 6
        public static let rowHeight: CGFloat = 30
        public static let rowPadding: CGFloat = 8
        public static let rowCornerRadius: CGFloat = 6
        public static let iconSize: CGFloat = 20
        /// The symbol of a row with no app icon.
        public static let symbolSize: CGFloat = 14
        public static let iconGap: CGFloat = 10
        /// The thumbnail of the first card, at 4:5.
        public static let thumbnailSize = CGSize(width: 36, height: 45)
        public static let thumbnailCornerRadius: CGFloat = 4
        public static let previewPadding: CGFloat = 6
        public static let dividerInset: CGFloat = 4
    }

    /// The sizes of the desk of Write, where the documents stand as cards.
    public enum Desk {
        /// A card has the shape of A4 paper, as the paper does.
        public static let cardSize = CGSize(width: 200, height: 283)
        public static let cardGap: CGFloat = 24
        public static let cardCornerRadius: CGFloat = 12
        public static let cardPadding: CGFloat = 16
        public static let selectedLift: CGFloat = 14
        public static let selectionRing: CGFloat = 3
        /// The dashes of the border of the New Document card.
        public static let newCardDash: [CGFloat] = [6, 5]
        public static let newCardBorder: CGFloat = 2
        /// The space between the cards and the bottom of the desk.
        public static let bottomPadding: CGFloat = 32
        /// The space between the rows of the desk.
        public static let spacing: CGFloat = 16
        public static let actionHeight: CGFloat = 40
        public static let actionGap: CGFloat = 6
        public static let actionPadding: CGFloat = 14
        public static let findSize = CGSize(width: 460, height: 44)
        public static let findPadding: CGFloat = 18
        public static let noticeSize = CGSize(width: 420, height: 40)
        /// The space between the blur behind the desk and the parts on it.
        public static let backdropPadding: CGFloat = 24
        public static let backdropCornerRadius: CGFloat = Detached.cornerRadius
        /// A card rises from this scale and from this depth below its place.
        public static let riseScale: CGFloat = 0.6
        public static let riseDepth: CGFloat = 260
    }

    /// The motion of the Write paper and the desk. With Reduce Motion on,
    /// nothing moves.
    public enum WriteMotion {
        /// The first paper rises out of the input bar.
        public static let paperOpen: TimeInterval = 0.26
        /// A next paper rises into its place of the cascade.
        public static let paperDeal: TimeInterval = 0.24
        /// A paper takes the focus: it settles up, and the other papers rest.
        public static let paperSwitch: TimeInterval = 0.18
        /// A closed paper drops and fades.
        public static let paperClose: TimeInterval = 0.16
        /// The paper grows or shrinks by a line.
        public static let paperFeed: TimeInterval = 0.12
        /// The papers turn into the cards of the desk, and the cards rise
        /// out of the bar, or go back down into it.
        public static let deskCards: TimeInterval = 0.28
        /// Each card starts this time after the card to its left.
        public static let cardStagger: TimeInterval = 0.03
        /// The selected card rises, or a card moves to its new place.
        public static let cardMove: TimeInterval = 0.2
        /// Undo of Move to Trash stays this long.
        public static let undoTime: TimeInterval = 8

        /// `cubic-bezier(0.2, 0, 0, 1)`, the snappy curve of the Piper editor.
        public static let snappy: [Float] = [0.2, 0, 0, 1]
        /// The caret glides to its next place after a key press.
        public static let caretGlide: TimeInterval = 0.105
        /// The caret stays solid for this time after a change, then blinks.
        public static let caretIdle: TimeInterval = 0.5
        /// The time of one blink.
        public static let caretBlink: TimeInterval = 1
        public static let caretBlinkKeyTimes: [Double] = [0, 0.4, 0.8, 1]
        public static let caretBlinkValues: [Double] = [1, 1, 0, 1]
        /// The caret curve, `linear(0, 0.44 25%, 0.75 50%, 0.94 75%, 1)`: the
        /// part of the way that the caret has moved at each key time.
        public static let caretKeyTimes: [Double] = [0, 0.25, 0.5, 0.75, 1]
        public static let caretProgress: [Double] = [0, 0.44, 0.75, 0.94, 1]

        public static var snappyTiming: CAMediaTimingFunction {
            CAMediaTimingFunction(controlPoints: snappy[0], snappy[1], snappy[2], snappy[3])
        }
    }
}
