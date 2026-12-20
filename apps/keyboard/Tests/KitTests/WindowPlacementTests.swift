import Foundation
import SeptemberKit

@MainActor
func windowPlacementTests() {
    windowFrameTests()
    workAreaTests()
    windowPlacerTests()
}

private let area = CGRect(x: 0, y: 100, width: 1200, height: 800)

private func approx(_ a: CGRect, _ b: CGRect) -> Bool {
    abs(a.minX - b.minX) < 1 && abs(a.minY - b.minY) < 1 && abs(a.width - b.width) < 1 && abs(a.height - b.height) < 1
}

@MainActor
private func windowFrameTests() {
    let window = CGRect(x: 300, y: 300, width: 500, height: 400)

    test("a half press puts the window on its side at half the width and the full height") {
        let left = WindowPlacement.target(.leftHalf, window: window, workArea: area, last: nil)
        expectEqual(left.frame, CGRect(x: 0, y: 100, width: 600, height: 800))
        let right = WindowPlacement.target(.rightHalf, window: window, workArea: area, last: nil)
        expectEqual(right.frame, CGRect(x: 600, y: 100, width: 600, height: 800))
    }

    test("a repeated half press cycles the width 1/2, 2/3, 1/3, then 1/2") {
        var last: WindowPlacement.Last?
        var widths: [CGFloat] = []
        var frame = window
        for _ in 0..<4 {
            let step = WindowPlacement.target(.rightHalf, window: frame, workArea: area, last: last)
            widths.append(step.frame.width)
            frame = step.frame
            last = step.last(took: frame)
        }
        expectEqual(widths, [600, 800, 400, 600])
        expectEqual(frame.maxX, area.maxX, "the window stays at the right edge")
    }

    test("a window that moved since the last press starts again at 1/2") {
        let first = WindowPlacement.target(.leftHalf, window: window, workArea: area, last: nil)
        let last = first.last(took: first.frame)
        let moved = first.frame.offsetBy(dx: 40, dy: 0)
        let next = WindowPlacement.target(.leftHalf, window: moved, workArea: area, last: last)
        expectEqual(next.frame.width, 600)
    }

    test("a frame within the tolerance of the last press still cycles") {
        let first = WindowPlacement.target(.leftHalf, window: window, workArea: area, last: nil)
        let last = first.last(took: first.frame)
        let near = first.frame.insetBy(dx: 0.5, dy: 0.5)
        expectEqual(WindowPlacement.target(.leftHalf, window: near, workArea: area, last: last).frame.width, 800)
    }

    test("a press on the other side starts at 1/2 on that side") {
        let first = WindowPlacement.target(.leftHalf, window: window, workArea: area, last: nil)
        let last = first.last(took: first.frame)
        let other = WindowPlacement.target(.rightHalf, window: first.frame, workArea: area, last: last)
        expectEqual(other.frame, CGRect(x: 600, y: 100, width: 600, height: 800))
    }

    test("Center keeps the size of the window and centres it in the work area") {
        let step = WindowPlacement.target(.center, window: window, workArea: area, last: nil)
        expectEqual(step.frame, CGRect(x: 350, y: 300, width: 500, height: 400))
    }

    test("Center clamps a window larger than the work area to the work area") {
        let big = CGRect(x: -50, y: 0, width: 1500, height: 300)
        let step = WindowPlacement.target(.center, window: big, workArea: area, last: nil)
        expectEqual(step.frame, CGRect(x: 0, y: 350, width: 1200, height: 300))
    }

    test("a half press fits a window larger than the work area into its half") {
        let big = CGRect(x: -50, y: 0, width: 1500, height: 1000)
        let step = WindowPlacement.target(.leftHalf, window: big, workArea: area, last: nil)
        expectEqual(step.frame, CGRect(x: 0, y: 100, width: 600, height: 800))
    }

    test("a fixed-size window keeps its size and aligns to the edge of its side, at the top") {
        let fixed = CGSize(width: 300, height: 200)
        let right = WindowPlacement.aligned(size: fixed, place: .rightHalf, workArea: area)
        expectEqual(right, CGRect(x: 900, y: 700, width: 300, height: 200))
        let left = WindowPlacement.aligned(size: fixed, place: .leftHalf, workArea: area)
        expectEqual(left, CGRect(x: 0, y: 700, width: 300, height: 200))
        let center = WindowPlacement.aligned(size: fixed, place: .center, workArea: area)
        expectEqual(center, CGRect(x: 450, y: 400, width: 300, height: 200))
    }

    test("a fixed-size window wider than the work area stays inside it at the edge of its side") {
        let wide = CGSize(width: 1400, height: 900)
        let right = WindowPlacement.aligned(size: wide, place: .rightHalf, workArea: area)
        expectEqual(right.minX, area.minX)
        expectEqual(right.maxY, area.maxY)
    }

    test("AX coordinates flip the frame about the height of the main screen, both ways") {
        let appKit = CGRect(x: 10, y: 100, width: 300, height: 200)
        let ax = WindowPlacement.flipped(appKit, mainScreenHeight: 1000)
        expectEqual(ax, CGRect(x: 10, y: 700, width: 300, height: 200))
        expectEqual(WindowPlacement.flipped(ax, mainScreenHeight: 1000), appKit)
        let above = CGRect(x: -1920, y: 1000, width: 400, height: 300)
        expectEqual(WindowPlacement.flipped(above, mainScreenHeight: 1000).minY, -300)
    }
}

@MainActor
private func workAreaTests() {
    let main = ScreenArea(
        frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
        visibleFrame: CGRect(x: 0, y: 80, width: 1440, height: 795))
    let second = ScreenArea(
        frame: CGRect(x: -1920, y: -300, width: 1920, height: 1080),
        visibleFrame: CGRect(x: -1920, y: -300, width: 1920, height: 1055))

    test("the work area is the visible frame of the screen that holds most of the window") {
        let window = CGRect(x: -300, y: 100, width: 500, height: 400)
        expectEqual(
            WindowPlacement.workArea(window: window, screens: [main, second], keyboard: []),
            second.visibleFrame)
    }

    test("the keyboard on the screen of the window cuts the work area at its top") {
        let window = CGRect(x: 100, y: 300, width: 500, height: 400)
        let keyboard = [CGRect(x: 300, y: 90, width: 800, height: 300), CGRect(x: 1120, y: 90, width: 200, height: 360)]
        let work = WindowPlacement.workArea(window: window, screens: [main, second], keyboard: keyboard)
        expectEqual(work, CGRect(x: 0, y: 450, width: 1440, height: 425))
        let half = WindowPlacement.target(.leftHalf, window: window, workArea: try expectValue(work), last: nil)
        expect(half.frame.minY >= 450, "the window never goes under the keyboard")
    }

    test("the keyboard on another screen does not cut the work area") {
        let window = CGRect(x: 100, y: 300, width: 500, height: 400)
        let keyboard = [CGRect(x: -1500, y: -290, width: 800, height: 300)]
        expectEqual(
            WindowPlacement.workArea(window: window, screens: [main, second], keyboard: keyboard),
            main.visibleFrame)
    }

    test("a half on a second screen with a negative origin stays on that screen") {
        let window = CGRect(x: -1000, y: 0, width: 500, height: 400)
        let work = try expectValue(WindowPlacement.workArea(window: window, screens: [main, second], keyboard: []))
        let right = WindowPlacement.target(.rightHalf, window: window, workArea: work, last: nil)
        expectEqual(right.frame, CGRect(x: -960, y: -300, width: 960, height: 1055))
    }

    test("a window off every screen has no work area") {
        let window = CGRect(x: 5000, y: 5000, width: 100, height: 100)
        expectEqual(WindowPlacement.workArea(window: window, screens: [main], keyboard: []), nil)
    }

    test("the keyboard window counts only up to the top of its input bar") {
        let window = CGRect(x: 300, y: 90, width: 800, height: 500)
        let bar = CGRect(x: 120, y: 180, width: 600, height: 44)
        let cut = WindowPlacement.keyboardFrame(window: window, inputBar: bar)
        expectEqual(cut, CGRect(x: 300, y: 90, width: 800, height: 320))
        let work = WindowPlacement.workArea(
            window: CGRect(x: 100, y: 500, width: 500, height: 300), screens: [main], keyboard: [cut])
        expectEqual(work?.minY, 410)
    }

    test("the keyboard window counts whole before its input bar has a frame") {
        let window = CGRect(x: 300, y: 90, width: 800, height: 500)
        expectEqual(WindowPlacement.keyboardFrame(window: window, inputBar: .zero), window)
    }
}

/// A focused window that takes the frames it gets, or keeps a fixed size.
@MainActor
final class FakeWindowMover: WindowMoving {
    var frame: CGRect?
    var fixedSize: CGSize?
    var screens: [ScreenArea]
    var keyboard: [CGRect] = []
    var writes: [CGRect] = []

    init(frame: CGRect?, screens: [ScreenArea]) {
        self.frame = frame
        self.screens = screens
    }

    func focusedWindowFrame() -> CGRect? { frame }

    func setFocusedWindowFrame(_ frame: CGRect) -> CGRect? {
        writes.append(frame)
        guard self.frame != nil else { return nil }
        let size = fixedSize ?? frame.size
        // A window takes its position from its top left corner, as in AX.
        self.frame = CGRect(x: frame.minX, y: frame.maxY - size.height, width: size.width, height: size.height)
        return self.frame
    }

    func screenAreas() -> [ScreenArea] { screens }
    func keyboardFrames() -> [CGRect] { keyboard }
}

@MainActor
private func windowPlacerTests() {
    let screen = ScreenArea(frame: CGRect(x: 0, y: 0, width: 1200, height: 900), visibleFrame: area)

    test("the placer cycles a window that keeps the frame of the last press") {
        let mover = FakeWindowMover(frame: CGRect(x: 300, y: 300, width: 500, height: 400), screens: [screen])
        let placer = WindowPlacer(mover: mover)
        var widths: [CGFloat] = []
        for _ in 0..<3 {
            expect(placer.place(.leftHalf))
            widths.append(mover.frame?.width ?? 0)
        }
        expectEqual(widths, [600, 800, 400])
    }

    test("the placer starts again at 1/2 after the user resized the window") {
        let mover = FakeWindowMover(frame: CGRect(x: 300, y: 300, width: 500, height: 400), screens: [screen])
        let placer = WindowPlacer(mover: mover)
        _ = placer.place(.rightHalf)
        mover.frame = CGRect(x: 700, y: 100, width: 500, height: 800)
        _ = placer.place(.rightHalf)
        expectEqual(mover.frame?.width, 600)
    }

    test("the placer aligns a fixed-size window to the edge of its side") {
        let mover = FakeWindowMover(frame: CGRect(x: 300, y: 300, width: 300, height: 200), screens: [screen])
        mover.fixedSize = CGSize(width: 300, height: 200)
        let placer = WindowPlacer(mover: mover)
        expect(placer.place(.rightHalf))
        expectEqual(mover.frame, CGRect(x: 900, y: 700, width: 300, height: 200))
        expect(placer.place(.rightHalf))
        expectEqual(mover.frame, CGRect(x: 900, y: 700, width: 300, height: 200), "a fixed window stays at its edge")
    }

    test("the placer keeps the window above the keyboard") {
        let mover = FakeWindowMover(frame: CGRect(x: 300, y: 300, width: 500, height: 400), screens: [screen])
        mover.keyboard = [CGRect(x: 200, y: 100, width: 800, height: 250)]
        _ = WindowPlacer(mover: mover).place(.leftHalf)
        expect(approx(try expectValue(mover.frame), CGRect(x: 0, y: 350, width: 600, height: 550)))
    }

    test("the placer fails when there is no focused window") {
        let mover = FakeWindowMover(frame: nil, screens: [screen])
        expect(!WindowPlacer(mover: mover).place(.center))
        expect(mover.writes.isEmpty)
    }

    test("a window button places the window in Type and Talk mode and keeps a latched modifier") {
        let (controller, sink) = try makeController()
        let mover = FakeWindowMover(frame: CGRect(x: 300, y: 300, width: 500, height: 400), screens: [screen])
        controller.windows = WindowPlacer(mover: mover)
        controller.perform(.window(.leftHalf))
        expectEqual(mover.frame?.minX, 0)
        controller.mode = .talk
        controller.perform(.window(.rightHalf))
        expectEqual(mover.frame?.maxX, 1200)
        controller.mode = .type
        controller.press(KeyboardLayout.rows.lazy.flatMap(\.keys).first { $0.id == "shift-left" }!)
        let posted = sink.posted.count
        controller.perform(.window(.center))
        expectEqual(controller.modifiers.active, .shift)
        expectEqual(sink.posted.count, posted, "a window button presses no key")
        expectEqual(sink.beeps, 0)
    }

    test("a window button beeps when no window has the focus") {
        let (controller, sink) = try makeController()
        controller.windows = WindowPlacer(mover: FakeWindowMover(frame: nil, screens: [screen]))
        controller.perform(.window(.center))
        expectEqual(sink.beeps, 1)
    }

    test("a window action decodes and encodes with its place, and an unknown place is rejected") {
        let json = #"{"type": "window", "place": "left-half"}"#
        let action = try JSONDecoder().decode(PanelAction.self, from: Data(json.utf8))
        expectEqual(action, .window(.leftHalf))
        let again = try JSONDecoder().decode(PanelAction.self, from: try JSONEncoder().encode(action))
        expectEqual(again, action)
        let bad = json.replacingOccurrences(of: "left-half", with: "top-half")
        expect((try? JSONDecoder().decode(PanelAction.self, from: Data(bad.utf8))) == nil)
    }

    test("a window button acts once, types no text, and speaks its name") {
        let action = PanelAction.window(.center)
        expectEqual(action.holdBehavior, .once)
        expect(!action.isText)
        expectEqual(action.keysLabel, nil)
        expectEqual(action.accessibilityLabel(name: "Center"), "Center")
    }

    test("the Text keypad places the window on the three buttons of its footer") {
        let footer = try expectValue(PanelStore.bundled().text.footer)
        expectEqual(footer.buttons.map(\.action), [.window(.leftHalf), .window(.center), .window(.rightHalf)])
    }
}
