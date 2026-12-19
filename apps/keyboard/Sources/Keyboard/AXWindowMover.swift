import AppKit
import ApplicationServices
import SeptemberKit

/// Reads and moves the focused window of the app in front through
/// Accessibility, for the window buttons of the Text keypad. When the Write paper or desk is in
/// front, it moves that window of the keyboard itself.
@MainActor
final class AXWindowMover: WindowMoving {
    /// The window of Write in front, if September is the app in front.
    private let writeWindow: () -> NSWindow?
    private let keyboard: () -> [CGRect]

    init(writeWindow: @escaping () -> NSWindow?, keyboardFrames: @escaping () -> [CGRect]) {
        self.writeWindow = writeWindow
        keyboard = keyboardFrames
    }

    func focusedWindowFrame() -> CGRect? {
        switch target() {
        case .own(let window): window.frame
        case .other(let window): Self.frame(of: window)
        case nil: nil
        }
    }

    func setFocusedWindowFrame(_ frame: CGRect) -> CGRect? {
        switch target() {
        case .own(let window):
            window.setFrame(frame, display: true)
            return window.frame
        case .other(let window):
            let ax = WindowPlacement.flipped(frame, mainScreenHeight: Self.mainScreenHeight)
            // The size first, so that the window fits at its new place, then
            // the size again, as a screen can limit the size before the move.
            set(window, kAXSizeAttribute, size: ax.size)
            set(window, kAXPositionAttribute, point: ax.origin)
            set(window, kAXSizeAttribute, size: ax.size)
            return Self.frame(of: window)
        case nil:
            return nil
        }
    }

    func screenAreas() -> [ScreenArea] {
        NSScreen.screens.map { ScreenArea(frame: $0.frame, visibleFrame: $0.visibleFrame) }
    }

    func keyboardFrames() -> [CGRect] { keyboard() }

    // MARK: - Accessibility

    private enum Target {
        case own(NSWindow)
        case other(AXUIElement)
    }

    private func target() -> Target? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        if app.processIdentifier == ProcessInfo.processInfo.processIdentifier {
            return writeWindow().map(Target.own)
        }
        return AXUIElementCreateApplication(app.processIdentifier)
            .element(kAXFocusedWindowAttribute).map(Target.other)
    }

    /// The height of the main screen, about which AppKit and Accessibility
    /// coordinates turn.
    private static var mainScreenHeight: CGFloat { NSScreen.screens.first?.frame.maxY ?? 0 }

    private static func frame(of window: AXUIElement) -> CGRect? {
        guard let origin = point(window, kAXPositionAttribute), let size = size(window, kAXSizeAttribute)
        else { return nil }
        return WindowPlacement.flipped(CGRect(origin: origin, size: size), mainScreenHeight: mainScreenHeight)
    }

    private static func point(_ element: AXUIElement, _ attribute: String) -> CGPoint? {
        guard let value = element.value(attribute), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(value as! AXValue, .cgPoint, &point) ? point : nil
    }

    private static func size(_ element: AXUIElement, _ attribute: String) -> CGSize? {
        guard let value = element.value(attribute), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        return AXValueGetValue(value as! AXValue, .cgSize, &size) ? size : nil
    }

    private func set(_ element: AXUIElement, _ attribute: String, point: CGPoint) {
        var point = point
        guard let value = AXValueCreate(.cgPoint, &point) else { return }
        AXUIElementSetAttributeValue(element, attribute as CFString, value)
    }

    private func set(_ element: AXUIElement, _ attribute: String, size: CGSize) {
        var size = size
        guard let value = AXValueCreate(.cgSize, &size) else { return }
        AXUIElementSetAttributeValue(element, attribute as CFString, value)
    }
}
