import AppKit
import SeptemberKit

/// What a check does to Write in place of the user. The app calls none of it.

/// Edits the active paper as a key does, with no key event.
@_cdecl("write_probe_type") @MainActor
public func probeType(_ typed: UnsafePointer<UInt8>?, _ length: UInt64) {
    guard let editor = Host.shared.write?.paper.editor else { return }
    editor.textView.insertText(text(typed, length), replacementRange: editor.textView.selectedRange())
}

/// Starts a main-actor task that sleeps, then sends the event "task".
@_cdecl("write_probe_task") @MainActor
public func probeTask(_ milliseconds: UInt64) {
    Task { @MainActor in
        try? await Task.sleep(for: .milliseconds(milliseconds))
        Changes.shared.add("task")
    }
}

/// Takes the clicks of a window in place of its editor.
private final class ClickView: NSView {
    override func otherMouseDown(with event: NSEvent) { Changes.shared.add("click") }
}

/// Posts a click of the middle button to the window of the active paper,
/// through the event queue of this app only. The window has no focus, and its
/// place is on no screen. A view of the check takes the click and sends the
/// event "click". AppKit gives a key only to a window with the focus, which a
/// check does not take.
@_cdecl("write_probe_click") @MainActor
public func probeClick() {
    guard let window = Host.shared.write?.paper.window, let content = window.contentView else { return }
    window.setFrame(CGRect(x: -30_000, y: -30_000, width: 595, height: 400), display: true)
    content.addSubview(ClickView(frame: content.bounds))
    window.orderBack(nil)
    let click = NSEvent.mouseEvent(
        with: .otherMouseDown, location: NSPoint(x: 300, y: 200), modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
        eventNumber: 0, clickCount: 1, pressure: 1)
    if let click { NSApp.postEvent(click, atStart: false) }
}

private struct Paper: Encodable {
    let onScreen: Bool
    let active: Bool
}

/// Whether a screen shows the active paper, and whether the app has the focus.
@_cdecl("write_probe_paper") @MainActor
public func probePaper() -> UInt64 {
    guard let paper = Host.shared.write?.paper else { return none }
    let onScreen = NSScreen.screens.contains { $0.frame.intersects(paper.window.frame) } && paper.window.isVisible
    return give(Paper(onScreen: onScreen, active: NSApp.isActive))
}
