import Foundation

/// Where a window button of the Text keypad puts the focused window.
public enum WindowPlace: String, Sendable, Hashable, CaseIterable {
    case leftHalf = "left-half"
    case rightHalf = "right-half"
    case center
}

/// A screen: its whole frame and its visible frame, with no menu bar and no
/// Dock. Frames use the coordinates of AppKit, with the origin at the bottom
/// left of the main screen.
public struct ScreenArea: Sendable, Hashable {
    public let frame: CGRect
    public let visibleFrame: CGRect

    public init(frame: CGRect, visibleFrame: CGRect) {
        self.frame = frame
        self.visibleFrame = visibleFrame
    }
}

/// The frames of the window buttons, as Rectangle places windows. A half
/// press puts the window on that side at 1/2 of the work area. A repeated
/// press on a window that kept the frame of the last press cycles the width
/// 1/2, 2/3, 1/3. Center keeps the size and centres the window. Frames use
/// the coordinates of AppKit.
public enum WindowPlacement {
    /// The widths of a half press, as fractions of the work area, in order.
    public static let cycle: [CGFloat] = [1.0 / 2, 2.0 / 3, 1.0 / 3]
    /// The distance in points by which a frame can differ from the frame of
    /// the last press and still count as the same.
    public static let tolerance: CGFloat = 2

    /// The last press: its place, its step of the cycle, and the frame that
    /// the window took.
    public struct Last: Sendable, Equatable {
        public let place: WindowPlace
        public let step: Int
        public let frame: CGRect
    }

    /// The frame for one press, and its step of the cycle.
    public struct Step: Sendable, Equatable {
        public let place: WindowPlace
        public let step: Int
        public let frame: CGRect

        /// The last press, after the window took `frame`.
        public func last(took frame: CGRect) -> Last {
            Last(place: place, step: step, frame: frame)
        }
    }

    /// The frame of `place` for a window at `window` in `workArea`.
    public static func target(
        _ place: WindowPlace, window: CGRect, workArea: CGRect, last: Last?
    ) -> Step {
        switch place {
        case .center:
            let size = CGSize(width: min(window.width, workArea.width), height: min(window.height, workArea.height))
            return Step(place: place, step: 0, frame: centred(size, in: workArea))
        case .leftHalf, .rightHalf:
            var step = 0
            if let last, last.place == place, matches(window, last.frame) {
                step = (last.step + 1) % cycle.count
            }
            let width = (workArea.width * cycle[step]).rounded()
            let x = place == .leftHalf ? workArea.minX : workArea.maxX - width
            return Step(
                place: place, step: step,
                frame: CGRect(x: x, y: workArea.minY, width: width, height: workArea.height))
        }
    }

    /// The frame of a window that keeps `size`, such as a fixed-size window:
    /// at the edge of the side of `place` and at the top of `workArea`, or in
    /// the centre for Center. A window larger than the work area keeps its
    /// top left corner in it.
    public static func aligned(size: CGSize, place: WindowPlace, workArea: CGRect) -> CGRect {
        if place == .center { return centred(size, in: workArea) }
        let x = place == .leftHalf ? workArea.minX : max(workArea.minX, workArea.maxX - size.width)
        return CGRect(x: x, y: workArea.maxY - size.height, width: size.width, height: size.height)
    }

    /// True when the two frames differ by no more than `tolerance`.
    public static func matches(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) <= tolerance && abs(a.minY - b.minY) <= tolerance
            && abs(a.width - b.width) <= tolerance && abs(a.height - b.height) <= tolerance
    }

    /// The part of the keyboard window that a placed window must not cover:
    /// from the bottom of `window` up to the top of the input bar. The
    /// sentence predictions above the bar do not count. `inputBar` is the
    /// frame of the bar in the window, with the origin at the top left. An
    /// empty bar frame, before the bar is laid out, gives the whole window.
    public static func keyboardFrame(window: CGRect, inputBar: CGRect) -> CGRect {
        guard !inputBar.isEmpty else { return window }
        let below = window.height - min(max(inputBar.minY, 0), window.height)
        return CGRect(x: window.minX, y: window.minY, width: window.width, height: below)
    }

    /// The area where a window goes: the visible frame of the screen that
    /// holds most of `window`, less the part under the keyboard. `keyboard`
    /// holds the frames of the shown keyboard windows: the keyboard window up
    /// to its input bar (see `keyboardFrame(window:inputBar:)`) and the
    /// shortcut panels. Those on the same screen raise the bottom of the area
    /// to their highest top edge. `nil` when the window is on no screen.
    public static func workArea(window: CGRect, screens: [ScreenArea], keyboard: [CGRect]) -> CGRect? {
        guard let screen = screen(holding: window, in: screens) else { return nil }
        var area = screen.visibleFrame
        let top = keyboard.filter { self.screen(holding: $0, in: screens) == screen }.map(\.maxY).max()
        if let top, top > area.minY, top < area.maxY {
            area = CGRect(x: area.minX, y: top, width: area.width, height: area.maxY - top)
        }
        return area
    }

    /// The screen with the largest part of `rect`.
    static func screen(holding rect: CGRect, in screens: [ScreenArea]) -> ScreenArea? {
        let parts = screens.map { screen -> (ScreenArea, CGFloat) in
            let part = screen.frame.intersection(rect)
            return (screen, part.isNull ? 0 : part.width * part.height)
        }
        guard let best = parts.max(by: { $0.1 < $1.1 }), best.1 > 0 else { return nil }
        return best.0
    }

    /// A frame turned between the coordinates of AppKit (origin at the bottom
    /// left of the main screen) and of Accessibility (origin at the top left
    /// of the main screen). The turn is its own inverse.
    public static func flipped(_ rect: CGRect, mainScreenHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: mainScreenHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    private static func centred(_ size: CGSize, in area: CGRect) -> CGRect {
        CGRect(
            x: (area.midX - size.width / 2).rounded(), y: (area.midY - size.height / 2).rounded(),
            width: size.width, height: size.height)
    }
}

/// The focused window of the app in front, and the screens around it. The
/// app reads and moves the window through Accessibility. Frames use the
/// coordinates of AppKit.
@MainActor
public protocol WindowMoving: AnyObject {
    /// The frame of the focused window of the app in front, or `nil` when no
    /// window has the focus.
    func focusedWindowFrame() -> CGRect?
    /// Moves and resizes the focused window, and returns the frame that it
    /// took, or `nil` when the window is gone.
    func setFocusedWindowFrame(_ frame: CGRect) -> CGRect?
    func screenAreas() -> [ScreenArea]
    /// The frames of the keyboard window and the shortcut panels that show.
    func keyboardFrames() -> [CGRect]
}

/// Places the focused window for the window buttons, and keeps the last press
/// for the cycle of the halves.
@MainActor
public final class WindowPlacer {
    private let mover: any WindowMoving
    private var last: WindowPlacement.Last?

    public init(mover: any WindowMoving) {
        self.mover = mover
    }

    /// Places the focused window. Returns false when no window has the
    /// focus or the window is on no screen.
    public func place(_ place: WindowPlace) -> Bool {
        guard let window = mover.focusedWindowFrame(),
            let area = WindowPlacement.workArea(
                window: window, screens: mover.screenAreas(), keyboard: mover.keyboardFrames())
        else { return false }
        let step = WindowPlacement.target(place, window: window, workArea: area, last: last)
        guard var took = mover.setFocusedWindowFrame(step.frame) else { return false }
        if !WindowPlacement.matches(took.size, step.frame.size) {
            // The window keeps its own size. Put it at the edge of its side.
            let aligned = WindowPlacement.aligned(size: took.size, place: place, workArea: area)
            if !WindowPlacement.matches(took, aligned) {
                took = mover.setFocusedWindowFrame(aligned) ?? took
            }
        }
        last = step.last(took: took)
        return true
    }
}

extension WindowPlacement {
    static func matches(_ a: CGSize, _ b: CGSize) -> Bool {
        abs(a.width - b.width) <= tolerance && abs(a.height - b.height) <= tolerance
    }
}
