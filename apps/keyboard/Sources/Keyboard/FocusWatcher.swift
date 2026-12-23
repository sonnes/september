import AppKit
import ApplicationServices
import SeptemberKit

/// Reads the focused text field out of whatever app is in front, and keeps
/// reading it as the user types, so the input bar can mirror it.
///
/// Changes arrive through an `AXObserver` on the frontmost app's process.
/// Apps that stay quiet are caught by the refresh after every keystroke we
/// send and by a slow poll.
@MainActor
final class FocusWatcher {
    /// Called with the focused field, or `nil` when nothing readable is focused.
    var onChange: ((FocusedField?) -> Void)?
    /// Called when a different app comes to the front, before any field of
    /// its own is read, so the last app's text can be cleared first.
    var onAppChanged: ((NSRunningApplication?) -> Void)?
    /// Called when focus lands somewhere else entirely — a different element or
    /// a different app — as opposed to the same field simply changing.
    var onFocusMoved: (() -> Void)?

    /// Reading a whole document on every keystroke is wasteful; past this many
    /// characters we ask only for the text around the caret.
    private let windowThreshold = 400
    private let windowRadius = 200
    private let markerParagraphLimit = 4_000

    private let systemElement = AXUIElementCreateSystemWide()
    private var observer: AXObserver?
    private var observedElements: [AXUIElement] = []
    private var workspaceObserver: (any NSObjectProtocol)?
    private var refreshScheduled = false
    private var needsAnotherRefresh = false
    private var pollTimer: Timer?
    private var last: FocusedField?
    private var lastElement: AXUIElement?

    func start() {
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let app =
                notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                self?.follow(app)
            }
        }
        follow(NSWorkspace.shared.frontmostApplication)

        // Not every app announces its own edits, and none of them announce a
        // caret moved with the hardware keyboard. A slow poll keeps the bar
        // honest; the reads are cheap and identical results change nothing.
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    /// Re-reads the field a moment from now. Called after we post keystrokes:
    /// not every app announces its own text changes, and the ones that do
    /// announce them just after the key lands.
    func refreshSoon() {
        if refreshScheduled {
            needsAnotherRefresh = true
            return
        }
        refreshScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self else { return }
            self.refreshScheduled = false
            self.refresh()
            if self.needsAnotherRefresh {
                self.needsAnotherRefresh = false
                self.refreshSoon()
            }
        }
    }

    func refresh() {
        let field = readFocusedField()
        guard field != last else { return }
        last = field
        onChange?(field)
    }

    /// Follows the app in front again, as if it had just come to the front.
    func refollow() {
        follow(NSWorkspace.shared.frontmostApplication)
    }

    // MARK: - Following the frontmost app

    private func follow(_ app: NSRunningApplication?) {
        tearDownObserver()
        // The field we were watching belonged to the app we just left, so the
        // next read has to publish even if it looks the same.
        last = nil
        lastElement = nil
        onAppChanged?(app)
        onFocusMoved?()
        guard let app, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            refresh()
            return
        }

        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXFocus.enableManualAccessibility(element)

        var created: AXObserver?
        guard AXObserverCreate(app.processIdentifier, focusWatcherCallback, &created) == .success,
            let created
        else {
            refresh()
            return
        }
        observer = created

        let context = Unmanaged.passUnretained(self).toOpaque()
        add(kAXFocusedUIElementChangedNotification, on: element, context: context)
        // Some apps announce text changes on the app element, some only on the
        // field itself — register for both and let the coalescing sort it out.
        add(kAXValueChangedNotification, on: element, context: context)
        add(kAXSelectedTextChangedNotification, on: element, context: context)

        CFRunLoopAddSource(
            CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .defaultMode)

        refresh()
        followFocusedElement(context: context)
        lastElement = focusedElement()
        // Focus often lands a beat after the app comes forward.
        refreshSoon()
    }

    /// Registers on the focused element too, for apps that only notify there.
    /// The previous field's registrations go first — tabbing through a form
    /// would otherwise pile them up for the life of the app.
    private func followFocusedElement(context: UnsafeMutableRawPointer) {
        if let observer {
            for element in observedElements {
                AXObserverRemoveNotification(
                    observer, element, kAXValueChangedNotification as CFString)
                AXObserverRemoveNotification(
                    observer, element, kAXSelectedTextChangedNotification as CFString)
            }
        }
        observedElements = []

        guard let element = focusedElement() else { return }
        add(kAXValueChangedNotification, on: element, context: context)
        add(kAXSelectedTextChangedNotification, on: element, context: context)
        observedElements = [element]
    }

    private func add(
        _ notification: String,
        on element: AXUIElement,
        context: UnsafeMutableRawPointer
    ) {
        guard let observer else { return }
        AXObserverAddNotification(observer, element, notification as CFString, context)
    }

    private func tearDownObserver() {
        if let observer {
            CFRunLoopRemoveSource(
                CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        }
        observer = nil
        observedElements = []
    }

    /// The observer fires for the app element, so a new focus means new
    /// notifications to register on the field itself.
    ///
    /// Some apps announce a focus change when only the text changed. Private
    /// text stays hidden until the focus leaves its field, so a focus move
    /// counts only when the element itself is a different one.
    fileprivate func focusMoved() {
        followFocusedElement(context: Unmanaged.passUnretained(self).toOpaque())
        let element = focusedElement()
        let isSame =
            (element == nil && lastElement == nil)
            || (element.flatMap { new in lastElement.map { CFEqual(new, $0) } } ?? false)
        lastElement = element
        if !isSame { onFocusMoved?() }
        refresh()
    }

    // MARK: - Reading the field

    /// The focused element, asked of the frontmost app first.
    ///
    /// The system-wide element is the documented route but it returns nothing
    /// whenever the window server's key window and `NSWorkspace`'s frontmost
    /// app disagree — which is most of the time for an app that was activated
    /// programmatically. Asking the app itself always answers.
    private func focusedElement() -> AXUIElement? {
        let ours = ProcessInfo.processInfo.processIdentifier
        if let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != ours,
            let element = AXUIElementCreateApplication(app.processIdentifier)
                .element(kAXFocusedUIElementAttribute)
        {
            return element
        }
        // Our own panel never takes focus, but the menu bar item can.
        guard let element = systemElement.element(kAXFocusedUIElementAttribute),
            element.pid != ours
        else { return nil }
        return element
    }

    func readFocusedField() -> FocusedField? {
        guard let focused = focusedElement() else {
            let ours = ProcessInfo.processInfo.processIdentifier
            guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != ours,
                let client = InputClients.shared.client(forBundleID: app.bundleIdentifier),
                let snapshot = FieldSnapshotReader.read(client)
            else { return nil }
            return snapshot.focusedField(
                appName: app.localizedName,
                bundleIdentifier: app.bundleIdentifier,
                role: "AXTextArea",
                subrole: nil
            )
        }
        let element = editableArea(of: focused)

        let role = element.string(kAXRoleAttribute) ?? "unknown"
        let subrole = element.string(kAXSubroleAttribute)
        let isSecure = FocusedField.isSecure(subrole: subrole)
        var settable: DarwinBoolean = false
        AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &settable)
        let axField = FocusedField(
            appName: nil, role: role, subrole: subrole, isEditable: settable.boolValue, isSecure: isSecure,
            text: nil, selection: nil)

        // The input method gives the text first for text inputs, as the Apple
        // Accessibility Keyboard reads it. Accessibility is the second source.
        let app = NSRunningApplication(processIdentifier: element.pid)
        if !isSecure, axField.isTextInput,
            let client = InputClients.shared.client(forBundleID: app?.bundleIdentifier),
            let snapshot = FieldSnapshotReader.read(client)
        {
            return snapshot.focusedField(
                appName: app?.localizedName,
                bundleIdentifier: app?.bundleIdentifier,
                role: role,
                subrole: subrole
            )
        }

        let selection = element.range(kAXSelectedTextRangeAttribute)
        let read = isSecure ? (text: nil, selection: selection) : readText(element, selection: selection)

        return FocusedField(
            appName: app?.localizedName,
            bundleIdentifier: app?.bundleIdentifier,
            role: role,
            subrole: subrole,
            isEditable: settable.boolValue,
            isSecure: isSecure,
            text: read.text,
            selection: read.selection
        )
    }

    /// The editable area that holds `element`. In a web or Electron editor,
    /// such as a contenteditable field, the focus can be on an element inside
    /// the area (including a child `AXGroup` whose `AXValue` reports settable
    /// with an empty string), and only the area gives the text and the caret
    /// of the field.
    private func editableArea(of element: AXUIElement) -> AXUIElement {
        var settable: DarwinBoolean = false
        AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &settable)
        let needsAncestor = !settable.boolValue || element.string(kAXRoleAttribute) == kAXGroupRole
        guard needsAncestor, let area = element.element("AXEditableAncestor") else { return element }
        return area
    }

    /// The field's active paragraph via text markers when available, or a
    /// window around the caret / full `AXValue` otherwise, with `U+FEFF` void
    /// spacers removed without shifting the UTF-16 selection.
    private func readText(
        _ element: AXUIElement,
        selection: NSRange?
    ) -> (text: String?, selection: NSRange?) {
        if let markerRead = readMarkerParagraph(element, selection: selection) {
            return (markerRead.text, markerRead.selection)
        }
        if let count = element.number(kAXNumberOfCharactersAttribute), count > windowThreshold,
            let selection
        {
            let part = FocusedField.readWindow(
                count: count, selection: selection, radius: windowRadius)
            if let window = element.string(
                kAXStringForRangeParameterizedAttribute,
                range: part.window
            ) {
                let cleaned = FocusedField.cleanFallbackRead(text: window, selection: part.selection)
                return (cleaned.text, cleaned.selection)
            }
        }
        guard let value = element.string(kAXValueAttribute) else {
            return (nil, selection)
        }
        let cleaned = FocusedField.cleanFallbackRead(text: value, selection: selection)
        return (cleaned.text, cleaned.selection)
    }

    private func readMarkerParagraph(
        _ element: AXUIElement,
        selection: NSRange?
    ) -> (text: String, selection: NSRange)? {
        guard let selectedRange = element.textMarkerRange(kAXSelectedTextMarkerRangeAttribute) else {
            return nil
        }
        let selStart = AXTextMarkerRangeCopyStartMarker(selectedRange)
        let selEnd = AXTextMarkerRangeCopyEndMarker(selectedRange)
        let isCollapsed = CFEqual(selStart, selEnd)

        let startParagraph = element.textMarkerRange(
            kAXParagraphTextMarkerRangeForTextMarkerParameterizedAttribute, marker: selStart)
        let endParagraph =
            isCollapsed
            ? startParagraph
            : element.textMarkerRange(
                kAXParagraphTextMarkerRangeForTextMarkerParameterizedAttribute, marker: selEnd)

        guard
            let paraStart = startParagraph.map({ AXTextMarkerRangeCopyStartMarker($0) })
                ?? element.textMarker(kAXStartTextMarkerAttribute),
            let paraEnd = endParagraph.map({ AXTextMarkerRangeCopyEndMarker($0) })
                ?? element.textMarker(kAXEndTextMarkerAttribute)
        else { return nil }

        let beforeRange = AXTextMarkerRangeCreate(kCFAllocatorDefault, paraStart, selStart)
        let afterRange = AXTextMarkerRangeCreate(kCFAllocatorDefault, selEnd, paraEnd)
        let beforeRaw = element.string(
            kAXStringForTextMarkerRangeParameterizedAttribute, markerRange: beforeRange)
        let afterRaw = element.string(
            kAXStringForTextMarkerRangeParameterizedAttribute, markerRange: afterRange)
        guard beforeRaw != nil || afterRaw != nil else { return nil }
        guard
            let before = beforeRaw ?? (CFEqual(paraStart, selStart) ? "" : nil),
            let after = afterRaw ?? (CFEqual(selEnd, paraEnd) ? "" : nil)
        else { return nil }

        let selected: String
        if isCollapsed {
            selected = ""
        } else if let slice = element.string(
            kAXStringForTextMarkerRangeParameterizedAttribute,
            markerRange: AXTextMarkerRangeCreate(kCFAllocatorDefault, selStart, selEnd)
        ) {
            selected = slice
        } else if (selection?.length ?? 0) == 0 {
            selected = ""
        } else {
            return nil
        }

        guard before.utf16.count + selected.utf16.count + after.utf16.count <= markerParagraphLimit else {
            return nil
        }
        return FocusedField.cleanMarkerRead(before: before, selected: selected, after: after)
    }
}

/// AXObserver callbacks are C function pointers, so the watcher travels in the
/// refcon. The observer's run loop source is on the main run loop, which is the
/// main actor.
private func focusWatcherCallback(
    _ observer: AXObserver,
    _ element: AXUIElement,
    _ notification: CFString,
    _ context: UnsafeMutableRawPointer?
) {
    guard let context else { return }
    let watcher = Unmanaged<FocusWatcher>.fromOpaque(context).takeUnretainedValue()
    let name = notification as String
    MainActor.assumeIsolated {
        if name == kAXFocusedUIElementChangedNotification {
            watcher.focusMoved()
        } else {
            watcher.refresh()
        }
    }
}
