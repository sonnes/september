import CoreGraphics
import SeptemberKit

func writePaperTests() {
    let screen = CGRect(x: 0, y: 0, width: 1800, height: 1100)
    let bar = CGRect(x: 600, y: 300, width: 600, height: 44)
    func close(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 0.5 }

    test("the page is the largest A4 sheet above the keyboard, centred on the bar") {
        let page = WritePaper.page(bar: bar, floor: 400, screen: screen, margin: 24)
        expect(close(page.minY, 424), "bottom \(page.minY)")
        expect(close(page.maxY, 1076), "top \(page.maxY)")
        expect(close(page.width * 297 / 210, page.height), "page \(page.size)")
        expect(close(page.midX, bar.midX), "centre \(page.midX)")
    }

    test("the page stays on a narrow screen and keeps the shape of A4") {
        let narrow = CGRect(x: 0, y: 0, width: 400, height: 1100)
        let page = WritePaper.page(bar: bar, floor: 400, screen: narrow, margin: 24)
        expect(close(page.width, 352), "width \(page.width)")
        expect(close(page.width * 297 / 210, page.height), "page \(page.size)")
    }

    test("the paper grows up from the bottom of the page and stops at its top") {
        let page = CGRect(x: 100, y: 424, width: 461, height: 652)
        expectEqual(WritePaper.paper(height: 180, on: page), CGRect(x: 100, y: 424, width: 461, height: 180))
        expectEqual(WritePaper.paper(height: 5000, on: page), page)
    }

    test("each cascade slot steps right and up from the page and stays above the keyboard") {
        let base = WritePaper.page(bar: bar, floor: 400, screen: screen, margin: 24)
        let slots = (0..<WritePaper.cascadeSteps).map {
            WritePaper.page(slot: $0, base: base, screen: screen, margin: 24)
        }
        expectEqual(slots[0], base)
        expectEqual(Set(slots.map(\.origin.x)).count, WritePaper.cascadeSteps, "the slots are distinct")
        for (index, slot) in slots.enumerated() {
            expect(close(slot.minX, base.minX + CGFloat(index) * Metrics.WriteEditor.cascadeOffset.width), "x \(index)")
            expect(close(slot.minY, base.minY + CGFloat(index) * Metrics.WriteEditor.cascadeOffset.height), "y \(index)")
            expect(close(slot.maxY, base.maxY), "the top stays at the top of the page")
            expect(slot.minY >= 424 && slot.maxX <= screen.maxX - 24, "slot \(index) on the screen")
        }
        expectEqual(WritePaper.page(slot: WritePaper.cascadeSteps, base: base, screen: screen, margin: 24), base)
    }

    test("the cascade steps left when the page is at the right edge of the screen") {
        let right = CGRect(x: 1700, y: 300, width: 100, height: 44)
        let base = WritePaper.page(bar: right, floor: 400, screen: screen, margin: 24)
        let next = WritePaper.page(slot: 1, base: base, screen: screen, margin: 24)
        expect(close(next.minX, base.minX - Metrics.WriteEditor.cascadeOffset.width), "x \(next.minX)")
        let last = WritePaper.page(slot: WritePaper.cascadeSteps - 1, base: base, screen: screen, margin: 24)
        expect(last.minX >= 24, "the last slot stays on the screen: \(last.minX)")
    }

    test("a new paper takes the first free slot, and the next slot when all are taken") {
        let base = WritePaper.page(bar: bar, floor: 400, screen: screen, margin: 24)
        func slot(_ index: Int) -> CGRect {
            WritePaper.page(slot: index, base: base, screen: screen, margin: 24)
        }
        func next(_ open: [CGRect]) -> CGRect {
            WritePaper.nextPage(base: base, screen: screen, margin: 24, open: open)
        }
        expectEqual(next([]), slot(0))
        expectEqual(next([slot(0), slot(1)]), slot(2))
        expectEqual(next([slot(0), slot(2)]), slot(1), "a closed paper frees its slot")
        let moved = slot(0).offsetBy(dx: 300, dy: 0)
        expectEqual(next([moved]), slot(0), "a moved paper frees its slot")
        let all = (0..<WritePaper.cascadeSteps).map(slot)
        expectEqual(next(all + [moved]), slot((WritePaper.cascadeSteps + 1) % WritePaper.cascadeSteps))
    }

    test("a moved paper keeps its place and width, and grows up to the top of the screen") {
        let moved = CGRect(x: 200, y: 500, width: 400, height: 180)
        let page = WritePaper.page(moved: moved, screen: screen, margin: 24)
        expectEqual(page, CGRect(x: 200, y: 500, width: 400, height: 1100 - 24 - 500))
        let tall = CGRect(x: 0, y: 0, width: 900, height: 1100)
        expectEqual(WritePaper.page(moved: tall, screen: screen, margin: 24), tall, "a snapped paper keeps its size")
        let off = CGRect(x: 1700, y: 1050, width: 400, height: 180)
        let back = WritePaper.page(moved: off, screen: screen, margin: 24)
        expect(back.maxX <= screen.maxX && back.maxY <= screen.maxY, "the page comes back on the screen: \(back)")
    }

    test("a dealt paper starts lower and short at the left of its frame, and stays above the floor") {
        let paper = CGRect(x: 300, y: 424, width: 461, height: 300)
        let rise = Metrics.WriteEditor.dealRise
        let start = WritePaper.dealStartFrame(for: paper, floor: 300)
        expectEqual(start.minX, paper.minX)
        expectEqual(start.width, paper.width)
        expectEqual(start.minY, paper.minY - rise)
        expectEqual(start.height, min(Metrics.WriteEditor.dealStartHeight, paper.height))
        let low = WritePaper.dealStartFrame(for: paper, floor: paper.minY - rise / 2)
        expectEqual(low.minY, paper.minY - rise / 2, "the start never goes below the floor")
        let short = CGRect(x: 0, y: 500, width: 400, height: 40)
        expectEqual(WritePaper.dealStartFrame(for: short, floor: 0).height, 40)
    }

    test("a switched paper settles up from below its frame, and a closed paper drops") {
        let frame = CGRect(x: 300, y: 424, width: 461, height: 300)
        expectEqual(WritePaper.switchStartFrame(for: frame), frame.offsetBy(dx: 0, dy: -Metrics.WriteEditor.switchLift))
        expectEqual(WritePaper.closeEndFrame(for: frame), frame.offsetBy(dx: 0, dy: -Metrics.WriteEditor.closeDrop))
    }
}

func writeCurveTests() {
    test("a timing curve starts at 0, ends at 1, and never goes back") {
        let curve = CubicCurve.easeOut
        expectEqual(curve.value(at: 0), 0)
        expectEqual(curve.value(at: 1), 1)
        var last = 0.0
        for step in 1...20 {
            let value = curve.value(at: Double(step) / 20)
            expect(value >= last, "step \(step): \(value) < \(last)")
            last = value
        }
    }

    test("the snappy curve is cubic-bezier(0.2, 0, 0, 1), fast at the start and never past 1") {
        expectEqual(CubicCurve.snappy, CubicCurve(0.2, 0, 0, 1))
        expect(CubicCurve.snappy.value(at: 0.5) > 0.8, "\(CubicCurve.snappy.value(at: 0.5))")
        var last = 0.0
        for step in 0...20 {
            let value = CubicCurve.snappy.value(at: Double(step) / 20)
            expect(value >= last && value <= 1, "step \(step)")
            last = value
        }
    }

    test("the motion driver moves along its curve from 0 to 1 over its duration") {
        let duration = Metrics.WriteMotion.paperSwitch
        expectEqual(WriteMotionDriver.progress(elapsed: 0, duration: duration, curve: .snappy), 0)
        expectEqual(WriteMotionDriver.progress(elapsed: duration, duration: duration, curve: .snappy), 1)
        expectEqual(WriteMotionDriver.progress(elapsed: duration * 3, duration: duration, curve: .snappy), 1, "it stops at 1")
        let half = WriteMotionDriver.progress(elapsed: duration / 2, duration: duration, curve: .snappy)
        expectEqual(half, CubicCurve.snappy.value(at: 0.5))
        expectEqual(WriteMotionDriver.progress(elapsed: 0, duration: 0, curve: .snappy), 1, "no duration is the end")
    }

    test("an ease-out curve is past the middle at half the time") {
        expect(CubicCurve.easeOut.value(at: 0.5) > 0.6)
        expect(abs(CubicCurve(0, 0, 1, 1).value(at: 0.3) - 0.3) < 0.001)
    }

    test("the share panel hangs below Share with its right edge on the button, or above it when the screen ends") {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let size = CGSize(width: 260, height: 300)
        let share = CGRect(x: 700, y: 700, width: 28, height: 28)
        expectEqual(
            WritePaper.popoverFrame(anchor: share, size: size, gap: 6, screen: screen),
            CGRect(x: 468, y: 394, width: 260, height: 300))
        let low = CGRect(x: 700, y: 200, width: 28, height: 28)
        expectEqual(WritePaper.popoverFrame(anchor: low, size: size, gap: 6, screen: screen).minY, 234)
        let left = CGRect(x: 10, y: 700, width: 28, height: 28)
        expectEqual(WritePaper.popoverFrame(anchor: left, size: size, gap: 6, screen: screen).minX, 0)
    }

    test("the list of a [[ link goes below the [[, or above it when the screen ends") {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let size = CGSize(width: 260, height: 120)
        let below = WritePaper.completionFrame(anchor: CGRect(x: 100, y: 500, width: 10, height: 20), size: size, gap: 4, screen: screen)
        expectEqual(below, CGRect(x: 100, y: 376, width: 260, height: 120))
        let above = WritePaper.completionFrame(anchor: CGRect(x: 100, y: 60, width: 10, height: 20), size: size, gap: 4, screen: screen)
        expectEqual(above, CGRect(x: 100, y: 84, width: 260, height: 120))
        let right = WritePaper.completionFrame(anchor: CGRect(x: 900, y: 500, width: 10, height: 20), size: size, gap: 4, screen: screen)
        expectEqual(right.maxX, screen.maxX, "the list stays on the screen")
    }
}
