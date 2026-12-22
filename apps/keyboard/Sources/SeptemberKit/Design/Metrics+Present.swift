import CoreGraphics
import Foundation

extension Metrics {
    /// The sizes of the Audience Slide Window of Present. The sizes of a
    /// slide are points of a 960 by 540 slide, and scale with the window.
    public enum Present {
        /// The slide that every size of a slide is measured on.
        public static let canvas = CGSize(width: 960, height: 540)
        public static let aspect: CGFloat = 16.0 / 9.0
        /// The window takes this part of the space above the keyboard.
        public static let fill: CGFloat = 0.9
        /// The smallest slide. The window adds the bar below it.
        public static let minimumSize = CGSize(width: 480, height: 270)
        public static let cornerRadius: CGFloat = Detached.cornerRadius

        /// The space between the edges of a slide and its text.
        public static let padding = CGSize(width: 72, height: 56)
        public static let heroTitle: CGFloat = 64
        public static let heroSubtitle: CGFloat = 28
        public static let heroGap: CGFloat = 18
        public static let title: CGFloat = 40
        public static let subheading: CGFloat = 28
        public static let titleGap: CGFloat = 28
        public static let body: CGFloat = 26
        public static let blockGap: CGFloat = 14
        /// The indent of a nested list item, and the space after a marker.
        public static let listIndent: CGFloat = 30
        public static let markerWidth: CGFloat = 30
        public static let code: CGFloat = 18
        public static let codePadding: CGFloat = 20
        public static let codeCornerRadius: CGFloat = 14
        public static let codeLabel: CGFloat = 12
        public static let table: CGFloat = 20
        public static let tableRowPadding: CGFloat = 10
        public static let tableRule: CGFloat = 1
        /// The left column of a split slide, as a part of the width.
        public static let splitLeft: CGFloat = 0.44
        public static let splitGap: CGFloat = 36
        public static let quote: CGFloat = 40
        public static let quoteBar: CGFloat = 4
        public static let quoteIndent: CGFloat = 28
        public static let attribution: CGFloat = 20
        public static let statement: CGFloat = 40
        /// The widest line of a statement or a quote, as a part of the width.
        public static let measure: CGFloat = 0.78
        public static let lineHeight: CGFloat = 1.22
        /// A slide whose text is too tall shrinks its text to this scale at most.
        public static let smallestFit: CGFloat = 0.55

        /// The subtitles at the bottom of a slide.
        public static let subtitles: CGFloat = 22
        public static let subtitlePadding = CGSize(width: 22, height: 12)
        public static let subtitleInset: CGFloat = 24
        public static let subtitleCornerRadius: CGFloat = 12
        public static let subtitleWordPadding = CGSize(width: 4, height: 1)
        public static let subtitleWordCornerRadius: CGFloat = 5

        /// The bar of controls below the slide. Its sizes are points.
        public static let barDockHeight: CGFloat = 52
        public static let barRule: CGFloat = 1
        public static let barPadding: CGFloat = 14
        public static let barSpacing: CGFloat = 4
        /// The space between the groups of the bar: the place, the playback,
        /// and the options.
        public static let barGroupGap: CGFloat = 16
        public static let barButtonSize: CGFloat = 30
        public static let barSymbolSize: CGFloat = 13
        public static let barPillPadding: CGFloat = 12
        public static let barPillHeight: CGFloat = 30
        /// The space between the symbol and the text of a pill.
        public static let barPillGap: CGFloat = 6
    }
}
