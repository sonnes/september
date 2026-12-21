import AppKit
import QuartzCore

/// The caret of the Write paper: a round bar in the accent colour, wider
/// than the system caret. After a key press it glides to its next place,
/// and after a click or with Reduce Motion on it jumps. It stays solid after
/// a change, then blinks. It has no animation while the paper is not the
/// key window, is hidden, or the text does not have the focus, so an idle
/// paper costs no GPU time.
@MainActor
final class WriteCaretOverlay {
    typealias Motion = Metrics.WriteMotion

    private unowned let textView: WriteTextView
    private let view = CaretView()
    private let caret = CALayer()
    private var lastFrame: CGRect?
    private var observers: [NSObjectProtocol] = []

    init(textView: WriteTextView) {
        self.textView = textView
        view.wantsLayer = true
        view.autoresizingMask = [.width, .height]
        caret.anchorPoint = .zero
        caret.cornerRadius = Metrics.WriteEditor.caretCornerRadius
        caret.isHidden = true
    }

    /// True when the caret shows and may blink.
    var isActive: Bool {
        guard let window = textView.window else { return false }
        return window.isKeyWindow && window.isVisible && window.occlusionState.contains(.visible)
            && window.firstResponder === textView
    }

    /// True while the blink animation runs, for the tests.
    var isBlinking: Bool { caret.animation(forKey: "blink") != nil }

    /// Watches the key state and the visibility of `window`.
    func observe(_ window: NSWindow?) {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        guard let window else { return }
        let names: [Notification.Name] = [
            NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
            NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification,
        ]
        observers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.update() }
            }
        }
    }

    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Moves the caret to the selection. Call it after each change of the
    /// text, the selection, the size, or the focus.
    func update() {
        if view.superview !== textView {
            view.frame = textView.bounds
            textView.addSubview(view)
            view.layer?.addSublayer(caret)
        }
        guard isActive, let frame = textView.caretFrame() else {
            caret.removeAllAnimations()
            caret.isHidden = true
            lastFrame = nil
            return
        }
        caret.isHidden = false
        caret.backgroundColor = view.resolved(NSColor(Tokens.accent))
        let glide = textView.lastInputWasKey && !reduceMotion && lastFrame != nil && lastFrame != frame
        move(to: frame, glide: glide)
        lastFrame = frame
        restartBlink()
    }

    private func move(to frame: CGRect, glide: Bool) {
        let from = caret.presentation()?.frame ?? caret.frame
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        caret.frame = frame
        CATransaction.commit()
        guard glide else {
            caret.removeAnimation(forKey: "position")
            caret.removeAnimation(forKey: "bounds.size")
            return
        }
        let position = CAKeyframeAnimation(keyPath: "position")
        position.values = Motion.caretProgress.map { progress in
            NSValue(point: CGPoint(
                x: from.minX + (frame.minX - from.minX) * progress, y: from.minY + (frame.minY - from.minY) * progress))
        }
        let size = CAKeyframeAnimation(keyPath: "bounds.size")
        size.values = Motion.caretProgress.map { progress in
            NSValue(size: CGSize(
                width: from.width + (frame.width - from.width) * progress,
                height: from.height + (frame.height - from.height) * progress))
        }
        for animation in [position, size] {
            animation.keyTimes = Motion.caretKeyTimes.map { NSNumber(value: $0) }
            animation.calculationMode = .linear
            animation.duration = Motion.caretGlide
            caret.add(animation, forKey: animation.keyPath)
        }
    }

    /// Keeps the caret solid, then blinks it after a short rest.
    private func restartBlink() {
        caret.removeAnimation(forKey: "blink")
        caret.opacity = 1
        let animation = CAKeyframeAnimation(keyPath: "opacity")
        animation.values = Motion.caretBlinkValues
        animation.keyTimes = Motion.caretBlinkKeyTimes.map { NSNumber(value: $0) }
        animation.beginTime = caret.convertTime(CACurrentMediaTime(), from: nil) + Motion.caretIdle
        animation.duration = Motion.caretBlink
        animation.repeatCount = .infinity
        caret.add(animation, forKey: "blink")
    }
}

/// The view that holds the caret. It takes no clicks.
private final class CaretView: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// The colour for the appearance of this view.
    func resolved(_ color: NSColor) -> CGColor {
        var result = color.cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance { result = color.cgColor }
        return result
    }
}
