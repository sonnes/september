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
            if mode != oldValue {
                clearTypingTracking()
                modifiers.clearAutoShift()
            }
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
    @Published public private(set) var keyCodeMap: KeyCodeMap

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
        autoSpacePending = nil
        autoSpaceAnchor = nil
        apply(key, modifiers: &modifiers)
        autoSpaceBefore = nil
    }

    /// The typing aids of the Apple Accessibility Keyboard. They act in Type
    /// mode, and never in a password field or private text.
    @Published public var typingAids = TypingAids() {
        didSet {
            if !typingAids.autoCapital {
                modifiers.clearAutoShift()
            }
            if !typingAids.autoSpace {
                autoSpacePending = nil
                autoSpaceAnchor = nil
            }
        }
    }
    /// Roles where auto-capitalization stays off.
    private static let nonAutoCapitalRoles: Set<String> = ["AXSearchField", "AXComboBox"]
    /// Bundle identifiers where auto-capitalization stays off (`clientShouldIgnoreAutomaticCapitalization:`).
    private static let nonAutoCapitalBundles: Set<String> = ["com.microsoft.VSCode"]

    /// True when automatic capitalization is enabled for the active input.
    public var allowsAutoCapital: Bool {
        guard typingAids.autoCapital else { return false }
        guard mode == .type, let field = focusedField else { return true }
        if let bundle = field.bundleIdentifier, Self.nonAutoCapitalBundles.contains(bundle) {
            return false
        }
        if Self.nonAutoCapitalRoles.contains(field.role) { return false }
        if field.subrole == "AXSearchField" { return false }
        return true
    }

    private var canAutoShift: Bool {
        guard mode == .type, allowsAutoCapital, !isFieldPrivate else { return false }
        if case .mirrored = input { return true }
        return false
    }

    /// Where a tracked automatic space is anchored in the mirrored field.
    private enum AutoSpaceAnchor: Equatable {
        case awaitingSpace(previousInput: InputMirror)
        case at(before: String)
    }

    /// The automatic space immediately before the caret, after a mark or a
    /// picked word.
    private var autoSpacePending: TypingAids.AutoSpace?
    /// `autoSpacePending` at the start of the current press.
    private var autoSpaceBefore: TypingAids.AutoSpace?
    private var autoSpaceAnchor: AutoSpaceAnchor?
    /// Optimistic text around the caret after our own keystrokes while
    /// mirroring, cleared once the mirror catches up or external input arrives.
    private var optimisticBefore: String?
    private var optimisticAfter: String?
    private var optimisticFloor = 0
    private var lastMirroredInput: InputMirror?

    private func clearTypingTracking() {
        autoSpacePending = nil
        autoSpaceAnchor = nil
        optimisticBefore = nil
        optimisticAfter = nil
        optimisticFloor = 0
        lastMirroredInput = nil
    }

    @discardableResult
    private func recordOptimisticEdit(deleting: Int, inserting: String) -> String? {
        guard mode == .type, !isFieldPrivate,
            case .mirrored(let text, let caret, let selectionLength) = input
        else { return nil }
        let split = InputMirror.split(text, caret: caret, selectionLength: selectionLength)
        let baseBefore = optimisticBefore ?? split.before
        let deleted = max(0, deleting)
        let trimmedCount = max(0, baseBefore.count - deleted)
        if optimisticBefore == nil {
            optimisticAfter = split.after
            optimisticFloor = trimmedCount
        } else {
            optimisticFloor = min(optimisticFloor, trimmedCount)
        }
        let next = String(baseBefore.dropLast(deleted)) + inserting
        optimisticBefore = next
        return next
    }

    /// The session typed a picked word and its space. Punctuation next
    /// replaces that space, and latched modifiers expire.
    public func wordInserted(replacing replaced: String? = nil, with replacement: String? = nil) {
        modifiers.consume()
        if let replaced, let replacement {
            recordOptimisticEdit(deleting: replaced.count, inserting: replacement)
            if !isMirroring, !isFieldPrivate {
                echo = String(echo.dropLast(replaced.count)) + replacement
            }
        }
        guard typingAids.autoSpace else {
            autoSpacePending = nil
            autoSpaceAnchor = nil
            return
        }
        autoSpacePending = .suggestion
        guard case .mirrored(let text, let caret, let selectionLength) = input else {
            autoSpaceAnchor = nil
            optimisticBefore = nil
            optimisticAfter = nil
            optimisticFloor = 0
            return
        }
        if let optimisticBefore, optimisticBefore.last == " " {
            autoSpaceAnchor = .at(before: optimisticBefore)
            return
        }
        optimisticBefore = nil
        optimisticAfter = nil
        optimisticFloor = 0
        let mirroredBefore = InputMirror.split(text, caret: caret, selectionLength: selectionLength).before
        if selectionLength == 0, mirroredBefore.last == " " {
            autoSpaceAnchor = .at(before: mirroredBefore)
        } else {
            autoSpaceAnchor = .awaitingSpace(previousInput: input)
        }
    }

    /// The text before and after the caret, or `nil` when the aids must not act.
    private var aidedContext: (before: String, after: String)? {
        guard mode == .type else { return nil }
        switch input {
        case .mirrored(let text, let caret, let selectionLength):
            let split = InputMirror.split(text, caret: caret, selectionLength: selectionLength)
            return (optimisticBefore ?? split.before, optimisticAfter ?? split.after)
        case .local(let text):
            return (text, "")
        case .secure:
            return nil
        }
    }

    /// Types `key` again while the user holds it, with the modifiers of its
    /// first press.
    public func repeatPress(_ key: KeyDefinition) {
        guard let lastPress, lastPress.id == key.id else { return press(key) }
        var held = lastPress.modifiers
        autoSpaceBefore = autoSpacePending
        autoSpacePending = nil
        autoSpaceAnchor = nil
        isRepeating = true
        defer {
            isRepeating = false
            autoSpaceBefore = nil
        }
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
        recordOptimisticEdit(deleting: 1, inserting: choice)
    }

    private func apply(_ key: KeyDefinition, modifiers: inout ModifierState) {
        if let control = control(for: key.action, modifiers: modifiers) { return run(control) }
        if mode == .talk { return talk.press(key, modifiers: &modifiers, layout: keyCodeMap) }
        switch key.action {
        case .modifier(let modifier):
            modifiers.tap(modifier)
        case .character(let character):
            type(character, secondary: key.secondaryLabel, modifiers: &modifiers)
        case .virtual(let virtual):
            let chord = modifiers.chord
            if chord.isEmpty {
                modifiers.clearAutoShift()
                if isRepeating { self.modifiers.clearAutoShift() }
            }
            var spacePlan: TypingAids.Plan?
            var beforeVirtual: String?
            if chord.isEmpty, modifiers.flags.isEmpty, !isRepeating,
                virtual == .space || virtual == .return,
                let context = aidedContext
            {
                let typed = virtual == .space ? " " : "\n"
                let plan = typingAids.plan(
                    typing: typed, before: context.before, after: context.after,
                    autoSpace: autoSpaceBefore)
                postDeletes(plan.deleteBefore)
                spacePlan = plan
                beforeVirtual = context.before
            }
            if virtual == .return, modifiers.flags.isEmpty { onSubmit?() }
            post(virtual, modifiers: modifiers.flags)
            modifiers.consume()
            if chord.isEmpty, mode == .type {
                switch virtual {
                case .return, .space:
                    let typed = virtual == .space ? " " : "\n"
                    if let before = beforeVirtual ?? aidedContext?.before {
                        let deleted = spacePlan?.deleteBefore ?? 0
                        recordOptimisticEdit(deleting: deleted, inserting: typed)
                        if !isRepeating, canAutoShift,
                            typingAids.shouldAutoShift(typing: typed, before: before, plan: spacePlan)
                        {
                            modifiers.latchAutoShift()
                        }
                    }
                case .delete:
                    recordOptimisticEdit(deleting: 1, inserting: "")
                    modifiers.clearAutoShift()
                case .forwardDelete, .left, .right, .up, .down, .home, .end, .pageUp, .pageDown:
                    optimisticBefore = nil
                    optimisticAfter = nil
                    optimisticFloor = 0
                    modifiers.clearAutoShift()
                default:
                    optimisticBefore = nil
                    optimisticAfter = nil
                    optimisticFloor = 0
                }
            } else {
                optimisticBefore = nil
                optimisticAfter = nil
                optimisticFloor = 0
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
            autoSpacePending = nil
            autoSpaceAnchor = nil
            optimisticBefore = nil
            optimisticAfter = nil
            optimisticFloor = 0
            guard post(shortcut) else { return }
        case .sequence(let steps):
            autoSpacePending = nil
            autoSpaceAnchor = nil
            optimisticBefore = nil
            optimisticAfter = nil
            optimisticFloor = 0
            for step in steps {
                guard post(step) else { return }
            }
        case .text(let text):
            sink.type(text)
            append(text)
            recordOptimisticEdit(deleting: 0, inserting: text)
            autoSpacePending = nil
            autoSpaceAnchor = nil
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
        clearTypingTracking()
        modifiers.clearAutoShift()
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
        clearTypingTracking()
        modifiers.clearAutoShift()
        echo = ""
    }

    /// Called when focus lands on a different element. Private text stays in
    /// the field it went into, so the bar can show the new field.
    public func focusMoved() {
        isFieldPrivate = false
        clearTypingTracking()
        modifiers.clearAutoShift()
        echo = ""
    }

    private func hideField() {
        isFieldPrivate = true
        clearTypingTracking()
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
        if !canAutoShift { modifiers.clearAutoShift() }

        guard case .mirrored(let text, let caret, let selectionLength) = input else {
            optimisticBefore = nil
            optimisticAfter = nil
            optimisticFloor = 0
            lastMirroredInput = nil
            if input == .secure || field == nil {
                autoSpacePending = nil
                autoSpaceAnchor = nil
            }
            return
        }

        let previousMirror = lastMirroredInput
        let split = InputMirror.split(text, caret: caret, selectionLength: selectionLength)
        if let expected = optimisticBefore {
            if selectionLength == 0, split.before == expected {
                optimisticBefore = nil
                optimisticAfter = nil
                optimisticFloor = 0
            } else if input == previousMirror {
                return
            } else if selectionLength == 0,
                split.after == (optimisticAfter ?? split.after),
                split.before.count >= optimisticFloor,
                expected.hasPrefix(split.before),
                expected.count > split.before.count
            {
                optimisticFloor = split.before.count
                lastMirroredInput = input
                return
            } else {
                optimisticBefore = nil
                optimisticAfter = nil
                optimisticFloor = 0
            }
        }
        lastMirroredInput = input

        if autoSpacePending != nil {
            switch autoSpaceAnchor {
            case .at(let anchoredBefore):
                if selectionLength != 0 || split.before != anchoredBefore {
                    autoSpacePending = nil
                    autoSpaceAnchor = nil
                }
            case .awaitingSpace(let previousInput):
                if input == previousInput {
                    break
                } else if selectionLength == 0, split.before.last == " " {
                    autoSpaceAnchor = .at(before: split.before)
                } else {
                    autoSpacePending = nil
                    autoSpaceAnchor = nil
                }
            case nil:
                if selectionLength != 0 || split.before.last != " " {
                    autoSpacePending = nil
                }
            }
        }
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
        let hasManualShift =
            modifiers.active.contains(.shift)
            && (!modifiers.isAutoShifted
                || modifiers.mac.contains(.shift)
                || modifiers.locked.contains(.shift))

        if chord.isEmpty {
            let plain = keyCodeMap.display(for: base, modifiers: []) ?? base
            let isLetter = plain.lowercased() != plain.uppercased()
            let text: String
            if hasManualShift {
                if let secondary {
                    text = keyCodeMap.display(for: base, modifiers: .shift) ?? secondary
                } else {
                    text = modifiers.apply(to: plain)
                }
            } else if modifiers.isAutoShifted {
                text = (secondary == nil && isLetter) ? plain.uppercased() : plain
            } else if secondary != nil {
                text = plain
            } else {
                text = modifiers.apply(to: plain)
            }
            guard let context = aidedContext else {
                send(text: text)
                append(text)
                modifiers.consume()
                return
            }
            let plan = typingAids.plan(
                typing: text, before: context.before, after: context.after,
                autoSpace: autoSpaceBefore)
            postDeletes(plan.deleteBefore)
            for character in plan.text {
                send(text: String(character))
            }
            append(plan.text)
            let nextBefore = recordOptimisticEdit(deleting: plan.deleteBefore, inserting: plan.text)
            if !isRepeating {
                autoSpacePending = plan.autoSpace
                if plan.autoSpace != nil, let nextBefore {
                    autoSpaceAnchor = .at(before: nextBefore)
                } else {
                    autoSpaceAnchor = nil
                }
            }
            modifiers.consume()
            if !isRepeating, canAutoShift,
                typingAids.shouldAutoShift(typing: text, before: context.before, plan: plan)
            {
                modifiers.latchAutoShift()
            }
            return
        } else if chord == .option {
            var flags: Modifiers = .option
            if hasManualShift { flags.insert(.shift) }
            optimisticBefore = nil
            optimisticAfter = nil
            optimisticFloor = 0
            guard post(shortcut: base, modifiers: flags) else { return }
            if let produced = keyCodeMap.display(for: base, modifiers: flags) {
                append(produced)
            }
        } else {
            // A chord (⌘C): send the base key with every active modifier, the
            // way a hardware keyboard would.
            var flags = chord
            if hasManualShift { flags.insert(.shift) }
            optimisticBefore = nil
            optimisticAfter = nil
            optimisticFloor = 0
            guard post(shortcut: base, modifiers: flags) else { return }
        }
        modifiers.consume()
    }

    private func postDeletes(_ count: Int) {
        for _ in 0..<max(0, count) { post(.delete, modifiers: []) }
    }

    /// Presses Delete `count` times with no modifier, such as before a
    /// correction replaces the typed word.
    public func deleteBackward(_ count: Int) {
        let count = max(0, count)
        postDeletes(count)
        if count > 0 {
            recordOptimisticEdit(deleting: count, inserting: "")
        }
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
