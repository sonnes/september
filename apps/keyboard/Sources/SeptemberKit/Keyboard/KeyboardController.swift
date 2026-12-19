import Combine
import Foundation

/// The one place a key press turns into keystrokes. Views call `press`; the
/// sink turns the result into real events (or records them, in tests).
@MainActor
public final class KeyboardController: ObservableObject {
    @Published public var style: KeyboardStyle = .rainbow
    /// The size of the keys, from the Look page.
    @Published public var keySize: KeySize = .regular
    @Published public private(set) var modifiers = ModifierState() {
        didSet { syncSystemModifiers() }
    }
    /// The modifiers that the keyboard holds down at the OS. A tapped modifier
    /// goes down at once, so a click or a key from another source gets it
    /// too, as with Sticky Keys of macOS.
    private var systemModifiers: Modifiers = []
    /// What we have typed since the last Return. Only shown when the app in
    /// front exposes no text of its own.
    private var echo = "" {
        didSet { refreshInput() }
    }
    /// What the input bar shows: the focused field mirrored back, our own echo,
    /// or nothing for a password field.
    @Published public private(set) var input: InputMirror = .local(text: "")
    /// The text field the app in front has focused, as far as accessibility
    /// can tell us.
    @Published public private(set) var focusedField: FocusedField?
    /// The name of the app in front. `nil` until an app reports its name.
    @Published public private(set) var frontmostAppName: String?
    /// True after a private text button typed into the focused field, until
    /// the focus moves. The bar hides the field, and the controller keeps none
    /// of its text, so predictions and learning never see it.
    @Published public private(set) var isFieldPrivate = false
    /// True while the bar hides the text of the field: private text, or a
    /// password field. The predictions, Speak, the text on screen, the
    /// clipboard history, and the Debug panel get no text of the field then.
    public var hidesFieldText: Bool { input == .secure }
    /// The store of the private text buttons. My Panel saves to the same store.
    public let privateTexts: any PrivateTextStore
    /// In Talk mode, the keys type into `talk` and the app in front gets no
    /// events.
    @Published public var mode: KeyboardMode = .type {
        didSet {
            accentChoices = []
            autoSpacePending = false
            if mode == .talk { modifiers.clearAutoShift() } else { syncAutoShiftFromMirror(force: true) }
            syncSystemModifiers()
        }
    }
    /// The accents of a held letter, shown over the word row until the user
    /// presses a key. Empty when no accents show.
    @Published public private(set) var accentChoices: [String] = []
    public let talk: TalkSession
    /// Called when the user submits the text in Type mode: a press on Return
    /// with no modifier.
    public var onSubmit: (() -> Void)?

    public let panels: PanelStore

    private let sink: any KeystrokeSink
    private let accents: AccentTable
    /// The last key pressed, with the modifiers it had, so a repeat types
    /// the same thing after the latched modifiers are used up.
    private var lastPress: (id: String, modifiers: ModifierState)?
    private var keyCodeMap: KeyCodeMap

    public init(
        sink: any KeystrokeSink,
        panels: PanelStore,
        accents: AccentTable,
        keyCodeMap: KeyCodeMap = SystemKeyboardLayout.currentMap(),
        privateTexts: any PrivateTextStore,
        talk: TalkSession
    ) {
        self.privateTexts = privateTexts
        self.talk = talk
        self.sink = sink
        self.panels = panels
        self.accents = accents
        self.keyCodeMap = keyCodeMap
    }

    /// Called when the user switches input source, with the map of the new
    /// layout.
    public func layoutChanged(to map: KeyCodeMap) {
        keyCodeMap = map
    }

    // MARK: - Pressing keys

    public func press(_ key: KeyDefinition) {
        accentChoices = []
        lastPress = (key.id, modifiers)
        autoSpaceBefore = autoSpacePending
        autoSpacePending = false
        apply(key, modifiers: &modifiers)
        autoSpaceBefore = false
    }

    /// The typing aids of the Apple Accessibility Keyboard. They act in Type
    /// mode, and never in a password field or private text.
    public var typingAids = TypingAids() {
        didSet {
            guard typingAids.autoCapital != oldValue.autoCapital else { return }
            syncAutoShiftFromMirror(force: true)
        }
    }
    /// Roles where auto-capitalization stays off.
    private static let nonAutoCapitalRoles: Set<String> = ["AXSearchField", "AXComboBox"]
    /// True when the last character in the field is a space that the
    /// keyboard added, after a mark or a picked word.
    private var autoSpacePending = false
    /// `autoSpacePending` at the start of the current press.
    private var autoSpaceBefore = false
    /// The last `input` snapshot used to evaluate auto-Shift, so a stale read
    /// does not re-latch Shift after the user cancels it.
    private var lastAutoShiftMirror: InputMirror?
    /// Optimistic text before the caret after our own keystrokes while
    /// mirroring, cleared once the mirror catches up or external input arrives.
    private var optimisticBefore: String?
    /// True right after Delete, so deleting back to a sentence boundary leaves
    /// Shift off until the user types or moves focus.
    private var suppressNextAutoShift = false

    /// The session typed a picked word and its space. Punctuation next
    /// replaces that space.
    public func wordInserted() {
        autoSpacePending = true
        optimisticBefore = nil
    }

    /// The text before the caret, or `nil` when the aids must not act.
    private var aidedBefore: String? {
        guard mode == .type else { return nil }
        switch input {
        case .mirrored(let text, let caret, let selectionLength):
            return optimisticBefore ?? InputMirror.split(text, caret: caret, selectionLength: selectionLength).before
        case .local(let text):
            return text
        case .secure:
            return nil
        }
    }

    /// The mirrored text before the caret when auto-Shift is allowed for the
    /// focused field, or `nil` otherwise.
    private var autoShiftBefore: String? {
        guard mode == .type, typingAids.autoCapital, !isFieldPrivate else { return nil }
        if let role = focusedField?.role, Self.nonAutoCapitalRoles.contains(role) { return nil }
        if focusedField?.subrole == "AXSearchField" { return nil }
        guard case .mirrored(let text, let caret, let selectionLength) = input else { return nil }
        return InputMirror.split(text, caret: caret, selectionLength: selectionLength).before
    }

    private func syncAutoShiftFromMirror(force: Bool = false) {
        guard let before = autoShiftBefore else {
            lastAutoShiftMirror = nil
            optimisticBefore = nil
            modifiers.clearAutoShift()
            return
        }
        if !force, input == lastAutoShiftMirror { return }
        lastAutoShiftMirror = input
        if let expected = optimisticBefore {
            if before == expected {
                optimisticBefore = nil
            } else if expected.hasPrefix(before), expected.count > before.count {
                // Ignore lagging intermediate snapshots behind our last key.
                return
            } else {
                optimisticBefore = nil
            }
        }
        if typingAids.startsSentence(before: before) {
            if !suppressNextAutoShift { modifiers.latchAutoShift() }
        } else {
            suppressNextAutoShift = false
            modifiers.clearAutoShift()
        }
    }

    private func updateAutoShiftAfterTyping(deleting: Int, inserting: String, modifiers: inout ModifierState) {
        guard !isRepeating, let mirrored = autoShiftBefore else { return }
        let base = optimisticBefore ?? mirrored
        let next = String(base.dropLast(max(0, deleting))) + inserting
        optimisticBefore = next
        suppressNextAutoShift = false
        if typingAids.startsSentence(before: next) {
            modifiers.latchAutoShift()
        }
    }


    /// Types `key` again while the user holds it, with the modifiers of its
    /// first press.
    public func repeatPress(_ key: KeyDefinition) {
        guard let lastPress, lastPress.id == key.id else { return press(key) }
        var held = lastPress.modifiers
        isRepeating = true
        defer { isRepeating = false }
        apply(key, modifiers: &held)
    }

    /// True while `repeatPress` applies a key, so its events are repeats.
    private var isRepeating = false

    /// What `key` does while the user holds it. Call this before `press`,
    /// because a press uses up the latched modifiers.
    public func holdBehavior(for key: KeyDefinition) -> HoldBehavior {
        switch key.action {
        case .modifier:
            return .once
        case .virtual(let virtual):
            return .forKey(virtual, modifiers: modifiers.flags)
        case .function:
            guard case .media(let media) = control(for: key.action, modifiers: modifiers) else { return .once }
            return media.repeatsWhenHeld ? .repeats : .once
        case .system:
            return .once
        case .character(let character):
            guard modifiers.chord.isEmpty else { return .once }
            guard character.count == 1, character.first?.isLetter == true else { return .repeats }
            return .letter(choices: accents.choices(for: modifiers.apply(to: character)))
        }
    }

    public func showAccents(_ choices: [String]) {
        accentChoices = choices
    }

    /// Replaces the held letter with `choice`, as the press and hold menu of
    /// macOS does.
    public func chooseAccent(_ choice: String) {
        accentChoices = []
        if mode == .talk { return talk.replaceLast(with: choice) }
        post(.delete, modifiers: [])
        send(text: choice)
        append(choice)
    }

    private func apply(_ key: KeyDefinition, modifiers: inout ModifierState) {
        if let control = control(for: key.action, modifiers: modifiers) { return run(control) }
        if mode == .talk { return talk.press(key, modifiers: &modifiers) }
        switch key.action {
        case .modifier(let modifier):
            modifiers.tap(modifier)
        case .character(let character):
            type(character, secondary: key.secondaryLabel, modifiers: &modifiers)
        case .virtual(let virtual):
            if virtual == .return, modifiers.flags.isEmpty { onSubmit?() }
            let chord = modifiers.chord
            post(virtual, modifiers: modifiers.flags)
            modifiers.consume()
            if chord.isEmpty, mode == .type {
                switch virtual {
                case .return:
                    updateAutoShiftAfterTyping(deleting: 0, inserting: "\n", modifiers: &modifiers)
                case .space:
                    updateAutoShiftAfterTyping(deleting: 0, inserting: " ", modifiers: &modifiers)
                case .delete:
                    if let mirrored = autoShiftBefore {
                        let base = optimisticBefore ?? mirrored
                        optimisticBefore = String(base.dropLast())
                    }
                    suppressNextAutoShift = true
                    modifiers.clearAutoShift()
                default:
                    optimisticBefore = nil
                }
            }
        case .function(let number):
            guard let virtual = VirtualKey.function(number) else { return sink.beep() }
            post(virtual, modifiers: modifiers.flags)
            modifiers.consume()
        case .system:
            // `control(for:modifiers:)` runs every system key above.
            break
        }
    }

    /// A press that controls the Mac, not the text. It acts in Type and
    /// Talk mode, and it keeps a latched modifier for the next key.
    private enum MacControl {
        case media(MediaKey)
        case system(SystemKey)
        case scroll(ScrollDirection)
        case window(WindowPlace)
    }

    private func control(for action: KeyAction, modifiers: ModifierState) -> MacControl? {
        switch action {
        case .system(let system):
            return .system(system)
        case .function(let number) where !modifiers.holdsChord:
            return MediaKey.onFunctionKey(number).map(MacControl.media)
        default:
            return nil
        }
    }

    private func run(_ control: MacControl) {
        switch control {
        case .media(let media):
            sink.post(media: media)
        case .system(let system):
            postKey(
                Keystroke.events(
                    virtualKey: system.virtualKey, modifiers: system.modifiers, held: heldAtOS))
        case .scroll(let direction):
            guard let scrollPoint else { return sink.beep() }
            sink.scroll(direction, at: scrollPoint)
        case .window(let place):
            guard windows?.place(place) == true else { return sink.beep() }
        }
    }

    /// Places the focused window for the window buttons. Without it, a
    /// window button beeps.
    public var windows: WindowPlacer?

    /// The place where the pointer last rested outside the keyboard. A
    /// scroll button scrolls it.
    private var scrollPoint: CGPoint?

    /// The pointer rested outside the keyboard, at `point` in screen
    /// coordinates from the top left.
    public func pointerRested(at point: CGPoint) {
        scrollPoint = point
    }

    // MARK: - Panel buttons

    /// A press on a button of a panel, of My Panel, or of the shortcut
    /// suggestions. The button sends only its own shortcut. A latched,
    /// locked, or held modifier does not add to it. The press uses up the
    /// latched modifiers.
    public func perform(_ action: PanelAction) {
        accentChoices = []
        switch action {
        case .scroll(let direction):
            return run(.scroll(direction))
        case .window(let place):
            return run(.window(place))
        case _ where mode == .talk:
            return talk.perform(action, modifiers: &modifiers)
        case .shortcut(let shortcut):
            guard post(shortcut) else { return }
        case .sequence(let steps):
            for step in steps {
                guard post(step) else { return }
            }
        case .text(let text):
            sink.type(text)
            append(text)
        case .privateText(let id):
            guard let text = try? privateTexts.text(for: id) else { return sink.beep() }
            sink.type(text)
            hideField()
        }
        modifiers.consume()
    }

    /// A key from another source, such as the hardware keyboard, or a click
    /// outside the keyboard. It uses up the latched modifiers, as Sticky Keys
    /// of macOS does.
    public func otherInputPressed() {
        autoSpacePending = false
        optimisticBefore = nil
        guard !modifiers.latched.isEmpty else { return }
        modifiers.consume()
    }

    /// macOS reports the modifier keys that the hardware holds. The keys
    /// show these modifiers, and the next key carries them.
    public func macModifiersChanged(_ mac: Modifiers) {
        guard mac != modifiers.mac else { return }
        if !mac.isDisjoint(with: [.shift, .capsLock]) { modifiers.clearAutoShift() }
        modifiers.mac = mac
    }

    /// Releases each modifier that the keyboard holds at the OS. Call this
    /// before the app quits, or the modifiers stay down.
    public func releaseSystemModifiers() {
        sink.post(Keystroke.modifierChanges(from: systemModifiers, to: []))
        systemModifiers = []
    }

    /// The modifiers that are down at the OS: those that the keyboard holds and
    /// those that macOS holds. A key event posts no down or up for them.
    private var heldAtOS: Modifiers { systemModifiers.union(modifiers.mac) }

    /// Posts the downs and ups that make the OS hold the active modifiers.
    /// In Talk mode the app in front gets no events, so the OS holds none.
    /// A modifier that macOS holds gets no down and no up until macOS lets
    /// go of it.
    private func syncSystemModifiers() {
        let wanted = mode == .type ? modifiers.ownFlags : []
        let target = wanted.subtracting(modifiers.mac).union(systemModifiers.intersection(modifiers.mac))
        guard target != systemModifiers else { return }
        sink.post(Keystroke.modifierChanges(from: systemModifiers, to: target))
        systemModifiers = target
    }

    public func clearEcho() {
        echo = ""
    }

    // MARK: - Mirroring the focused field

    /// Called when a different app comes to the front. Everything on screen
    /// belonged to the app we just left: the mirrored field is gone, and our
    /// own echo was typed into that app, not this one.
    public func appChanged(name: String?) {
        frontmostAppName = name
        accentChoices = []
        focusedField = nil
        isFieldPrivate = false
        autoSpacePending = false
        lastAutoShiftMirror = nil
        optimisticBefore = nil
        suppressNextAutoShift = false
        modifiers.clearAutoShift()
        echo = ""
    }

    /// Called when focus lands on a different element. Private text stays in
    /// the field it went into, so the bar can show the new field.
    public func focusMoved() {
        isFieldPrivate = false
        autoSpacePending = false
        lastAutoShiftMirror = nil
        optimisticBefore = nil
        suppressNextAutoShift = false
        modifiers.clearAutoShift()
        echo = ""
    }

    private func hideField() {
        isFieldPrivate = true
        autoSpacePending = false
        lastAutoShiftMirror = nil
        optimisticBefore = nil
        suppressNextAutoShift = false
        modifiers.clearAutoShift()
        focusedField = focusedField?.withoutText
        echo = ""
    }

    /// Called by the app whenever accessibility reports a different focused
    /// field, or new text in the one we are already watching.
    public func focusChanged(to field: FocusedField?) {
        focusedField = isFieldPrivate ? field?.withoutText : field
        if let name = field?.appName {
            frontmostAppName = name
        }
        // Whatever we typed belongs to the field we were on; a password must
        // never linger in our buffer.
        if field?.display != nil { echo = "" } else { refreshInput() }
        if input == .secure || field == nil { autoSpacePending = false }
        syncAutoShiftFromMirror()
    }

    /// True while the field itself is showing us its text — our echo would only
    /// be a second, staler copy of it.
    private var isMirroring: Bool { focusedField?.display != nil }

    /// Our own text only stands in for fields that show us nothing, and never
    /// for a password.
    private func append(_ text: String) {
        guard !isMirroring, !isFieldPrivate else { return }
        echo += text
    }

    private func refreshInput() {
        input = isFieldPrivate ? .secure : focusedField?.display ?? .local(text: echo)
    }

    // MARK: - Turning presses into keystrokes

    private func type(_ base: String, secondary: String?, modifiers: inout ModifierState) {
        let chord = modifiers.chord

        if chord.isEmpty {
            let text: String
            if modifiers.active.contains(.shift), let secondary {
                text = secondary
            } else {
                text = modifiers.apply(to: base)
            }
            guard let before = aidedBefore else {
                send(text: text)
                append(text)
                modifiers.consume()
                return
            }
            let plan = typingAids.plan(typing: text, before: before, autoSpaceBefore: autoSpaceBefore)
            deleteBackward(plan.deleteBefore)
            for character in plan.text {
                send(text: String(character))
            }
            append(plan.text)
            autoSpacePending = plan.addsSpace
            modifiers.consume()
            updateAutoShiftAfterTyping(deleting: plan.deleteBefore, inserting: plan.text, modifiers: &modifiers)
            return
        } else {
            // A chord (⌘C): send the base key with every active modifier, the
            // way a hardware keyboard would.
            var flags = chord
            if modifiers.active.contains(.shift) { flags.insert(.shift) }
            guard post(shortcut: base, modifiers: flags) else { return }
        }
        modifiers.consume()
    }

    /// Presses Delete `count` times with no modifier, such as before a
    /// correction replaces the typed word.
    public func deleteBackward(_ count: Int) {
        for _ in 0..<max(0, count) { post(.delete, modifiers: []) }
    }

    /// Posts the events of one key. During a repeat, the events of the key
    /// itself are repeats. The modifier keys around it are not.
    private func postKey(_ events: [Keystroke]) {
        guard isRepeating, let key = events.first(where: { event in !Modifiers.held.contains { $0.virtualKey == event.virtualKey } })
        else { return sink.post(events) }
        sink.post(events.map { event in
            var event = event
            event.isRepeat = event.virtualKey == key.virtualKey
            return event
        })
    }

    private func send(text: String) {
        if let resolved = keyCodeMap.keystroke(for: text) {
            postKey(
                Keystroke.events(
                    virtualKey: resolved.virtualKey, modifiers: resolved.modifiers,
                    held: heldAtOS)
            )
        } else {
            sink.type(text)
        }
    }

    /// Posts a named key. Without a chord, the echo follows what the key
    /// does to the text.
    private func post(_ virtual: VirtualKey, modifiers: Modifiers) {
        postKey(
            Keystroke.events(virtualKey: virtual.rawValue, modifiers: modifiers, held: heldAtOS))
        guard !isMirroring, !isFieldPrivate, modifiers.subtracting(.shift).isEmpty else { return }
        switch virtual {
        case .delete: echo = String(echo.dropLast())
        case .return: echo = ""
        case .space: echo += " "
        default: break
        }
    }

    /// Returns false, and beeps, when no layout has a key for `character`.
    /// macOS uses the ASCII-capable layout for a shortcut on a layout without
    /// Latin letters.
    private func post(shortcut character: String, modifiers: Modifiers) -> Bool {
        guard let resolved = keyCodeMap.shortcutKeystroke(for: character) else {
            sink.beep()
            return false
        }
        postKey(
            Keystroke.events(
                virtualKey: resolved.virtualKey,
                modifiers: modifiers.union(resolved.modifiers),
                held: heldAtOS
            )
        )
        return true
    }

    private func post(_ shortcut: Shortcut) -> Bool {
        switch shortcut.key {
        case .virtual(let virtual):
            post(virtual, modifiers: shortcut.modifiers)
            return true
        case .character(let character):
            return post(shortcut: character, modifiers: shortcut.modifiers)
        }
    }
}
