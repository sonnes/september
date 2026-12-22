import AppKit
import Combine

/// The app around Write. Write calls it when a window of Write takes or
/// leaves the focus, and when the panel or the caret changes.
@MainActor
public protocol WriteHost: AnyObject {
    /// Brings the paper or the desk to the front with the focus. The keyboard
    /// does this in a way that also works after a press through `AXPress`.
    func bringToFront(_ window: NSWindow)
    /// Puts a paper on the screen behind the key window, with no focus,
    /// such as an open paper that comes back when the desk closes.
    func orderFront(_ window: NSWindow)
    /// The paper or the desk closed, so that its window does not wait for
    /// the focus.
    func windowClosed(_ window: NSWindow)
    /// True when the paper or the desk becomes the key window, and false when
    /// it stops being the key window.
    func writeKeyChanged(_ isKey: Bool)
    /// The desk opened or closed.
    func writePanelChanged(_ panel: WritePanel)
    /// The paragraph at the caret after each edit or caret move, or the Find
    /// query while the desk is open. The keyboard cannot read its own window
    /// through the accessibility API, so the input bar reads the editor here.
    func writeCaretMoved(_ caret: EditorCaret)
}

/// What the session reads from Write: the caret for the input bar.
@MainActor
public protocol WriteReading: AnyObject {
    /// The paragraph at the caret, or the Find query on the desk.
    var caret: EditorCaret { get }
}

/// Write: the papers with the native Markdown editor, and the desk with the
/// documents in the folder of Write.
///
/// Each open document has its own paper, with its own editor, undo history,
/// and delayed save. A document never opens on two papers: a second open
/// brings its paper to the front. A new paper takes the first free place of
/// the cascade above the keyboard. One paper is active: it has New,
/// Documents, and Share in its header, and it is the current document of
/// the model. The other papers rest with Close and the pill of their place.
/// Command-` and the pill go to the next paper.
///
/// The model saves an open document a short time after its last edit, so
/// Write has no Save command. A link to a document opens that document on
/// its own paper. A web link opens in the browser.
///
/// Command-O turns the papers into the desk: each paper shrinks into its
/// card, and the other documents rise out of the bar as cards. A picked card
/// grows back into its paper, and the other open papers come back.
@MainActor
public final class WriteController: WriteReading, TextInserting {
    public let model: WriteModel
    public let desk: WriteDeskController
    /// The open papers, in the order they opened.
    public private(set) var papers: [WritePaperController] = []
    private var active: WritePaperController?
    /// The paper before any document opens, so that `paper` always has one.
    private lazy var blank = makePaper()
    private let relay: WriteHostRelay
    private weak var host: (any WriteHost)?

    private let openURL: (URL) -> Void
    private let reveal: (URL) -> Void
    private let shareEnvironment: WriteShareEnvironment
    private let shareDirectory: URL?
    private var started = false
    private var failure: AnyCancellable?
    /// False when Write opened the desk with no paper, so that Esc closes it.
    private var deskOverPaper = false
    /// Where the papers open: the desk uses the same space.
    private var placement: (bar: CGRect?, floor: CGFloat, screen: CGRect, margin: CGFloat)?
    /// The voice of Present and of the preview of a beat.
    let voice: any PresentVoicePlaying
    /// The preview of a beat that speaks now, and its Markdown.
    private var preview: (text: String, task: Task<Void, Never>)?
    /// The Audience Slide Window while Present runs.
    public private(set) var stage: PresentStageController?

    /// - Parameters:
    ///   - host: the app around Write. Write keeps a weak reference to it.
    ///   - openURL: opens a web or mail link.
    ///   - reveal: shows a file in Finder.
    ///   - shareEnvironment: the apps, services, Finder, and clipboard that
    ///     Share sends the 4:5 cards of a paper to.
    ///   - shareDirectory: the folder of the PNG files of Share. If it is
    ///     nil, each share writes them in a new temporary folder.
    ///   - scheduler: the clock of the delayed save.
    ///   - voice: the voice of Present and of the preview of a beat.
    public init(
        host: any WriteHost,
        library: DocumentLibrary = DocumentLibrary(),
        openURL: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) },
        reveal: @escaping (URL) -> Void = { NSWorkspace.shared.activateFileViewerSelecting([$0]) },
        shareEnvironment: WriteShareEnvironment = .system,
        shareDirectory: URL? = nil,
        scheduler: any DelayScheduler = MainQueueScheduler(),
        voice: any PresentVoicePlaying = SilentPresentVoice()
    ) {
        self.host = host
        self.voice = voice
        relay = WriteHostRelay(host: host, scheduler: scheduler)
        model = WriteModel(library: library, scheduler: scheduler)
        desk = WriteDeskController(host: relay)
        self.openURL = openURL
        self.reveal = reveal
        self.shareEnvironment = shareEnvironment
        self.shareDirectory = shareDirectory

        failure = model.$failure.sink { [weak self] text in
            guard let self else { return }
            for paper in papers { paper.showNotice(text) }
            desk.showNotice(text)
        }

        desk.preview = { [weak model] document in
            model?.preview(document, lines: WriteDesk.cardLines) ?? []
        }
        desk.onCommand = { [weak self] command in self?.perform(command) }
        desk.onQueryChange = { [weak self] _ in
            guard let self else { return }
            self.host?.writeCaretMoved(caret)
        }
        desk.onUndoEnd = { [weak self] in self?.model.forgetTrash() }
    }

    /// The active paper. Before any document opens, a blank paper.
    public var paper: WritePaperController { active ?? papers.last ?? blank }

    /// The windows of Write on the screen: the desk, then the active paper,
    /// then the other papers.
    public var visibleWindows: [NSWindow] {
        let others = papers.reversed().filter { $0 !== active }
        return ([stage?.window].compactMap { $0 } + [desk.window] + [active].compactMap { $0?.window } + others.map(\.window)).filter(\.isVisible)
    }

    /// Lists the folder and opens the newest document on a paper, off the
    /// screen. Only the first call does this.
    public func start() {
        guard !started else { return }
        started = true
        let paper = makePaper()
        model.start(in: paper.editor)
        guard model.url(of: paper.editor) != nil else { return }
        papers.append(paper)
        placePapers()
        activate(paper)
    }

    /// Brings Write to the front: the desk if it is open, or else each open
    /// paper with the active paper in front. With no open paper, it opens
    /// the desk of documents, and creates no document.
    public func show(from bar: CGRect?, floor: CGFloat, screen: CGRect, margin: CGFloat) {
        placement = (bar, floor, screen, margin)
        if let stage {
            // The papers stay hidden while Present runs.
            host?.bringToFront(stage.window)
            return
        }
        if desk.isOpen {
            host?.bringToFront(desk.window)
            return
        }
        if !papers.isEmpty {
            restorePapers(from: { _ in bar })
            return
        }
        started = true
        model.list()
        showDesk()
        deskOverPaper = false
    }

    public var panel: WritePanel { isPresenting ? .present : desk.isOpen ? .desk : .paper }

    /// True while the slide window of Present is open.
    public var isPresenting: Bool { stage != nil }

    /// Opens the desk. The open documents save first, and each paper
    /// shrinks into its card.
    public func showDesk() {
        guard !desk.isOpen else { return }
        start()
        save()
        deskOverPaper = true
        let (area, centre) = deskArea
        desk.show(documents: model.documents, current: model.current?.url, area: area, centre: centre)
        for paper in papers {
            paper.shrink(into: desk.cardFrame(of: model.url(of: paper.editor)))
        }
        host?.writePanelChanged(panel)
    }

    /// Saves each open document now. Call it before the app quits.
    public func save() {
        model.save()
    }

    public var caret: EditorCaret {
        if let deck = stage?.deck {
            guard let beat = deck.currentBeat else {
                return EditorCaret(text: deck.currentSlide.title ?? "", caret: 0, length: 0)
            }
            let word = deck.activeWordRange
            return EditorCaret(text: beat.cleanText, caret: word?.location ?? 0, length: word?.length ?? 0)
        }
        guard desk.isOpen else { return paper.editor.caret }
        let query = desk.desk.query
        return EditorCaret(text: query, caret: (query as NSString).length, length: 0)
    }

    /// A picked word completion replaces the typed word on the paper, or in
    /// its Find field, in one edit. On the desk, it gives false, and the
    /// keyboard types the word.
    public func replace(_ typed: String, beforeCaretWith text: String) -> Bool {
        guard !desk.isOpen, !isPresenting else { return false }
        return paper.editor.replace(typed, beforeCaretWith: text)
    }

    /// Starts a new document on a new paper. The open papers stay.
    public func newDocument() {
        openPaper(nil, from: nil)
    }

    /// Gives the focus to the next open paper, or to the previous one when
    /// `reverse` is true, after the last paper the first.
    public func cyclePapers(reverse: Bool = false) {
        guard !desk.isOpen, !isPresenting, !papers.isEmpty else { return }
        let index = papers.firstIndex { $0 === active } ?? papers.count - 1
        let next = (index + (reverse ? papers.count - 1 : 1)) % papers.count
        focus(papers[next])
    }

    /// The space above the keyboard, and the middle of the input bar.
    private var deskArea: (CGRect, CGFloat) {
        let screen = placement?.screen ?? NSScreen.main?.visibleFrame ?? .zero
        let floor = placement?.floor ?? screen.minY
        let margin = placement?.margin ?? 0
        let bottom = floor + margin
        let area = CGRect(
            x: screen.minX + margin, y: bottom, width: max(0, screen.width - 2 * margin),
            height: max(0, screen.maxY - margin - bottom))
        return (area, placement?.bar?.midX ?? screen.midX)
    }

    // MARK: - The papers

    private func makePaper() -> WritePaperController {
        let paper = WritePaperController(host: relay)
        paper.isActive = false
        paper.onTool = { [weak self, weak paper] tool in
            guard let self, let paper else { return }
            perform(tool, on: paper)
        }
        let editor = paper.editor
        editor.onTextChange = { [weak model, weak editor, weak paper] in
            guard let model, let editor else { return }
            model.edited(editor)
            // The cards of the share panel show the text before the edit.
            paper?.sharePanel.dismiss()
        }
        editor.onCaretChange = { [weak self, weak paper] caret in
            guard let self, paper === active else { return }
            host?.writeCaretMoved(caret)
        }
        editor.onOpenLink = { [weak self] link in self?.open(link) }
        editor.onPreviewBeat = { [weak self] text in self?.previewBeat(text) }
        editor.documentTitles = { [weak model] in model?.documents.map(\.title) ?? [] }
        paper.window.onNewDocument = { [weak self] in self?.newDocument() }
        paper.window.onShowDocuments = { [weak self] in self?.showDesk() }
        paper.window.onNextPaper = { [weak self] reverse in self?.cyclePapers(reverse: reverse) }
        paper.window.onPresent = { [weak self, weak paper] in
            guard let self, let paper else { return }
            perform(.present, on: paper)
        }
        paper.onFocus = { [weak self, weak paper] in
            guard let self, let paper, papers.contains(where: { $0 === paper }) else { return }
            activate(paper)
        }
        paper.onClose = { [weak self, weak paper] in
            guard let self, let paper else { return }
            closed(paper)
        }
        paper.showNotice(model.failure)
        return paper
    }

    /// Opens the document at `url`, or a new document for nil, on its own
    /// paper. The paper grows out of `start`. A document with an open paper
    /// brings that paper to the front.
    @discardableResult
    private func openPaper(_ url: URL?, from start: CGRect?) -> WritePaperController? {
        if let url, let open = papers.first(where: { model.url(of: $0.editor) == url }) {
            focus(open)
            return open
        }
        let paper = makePaper()
        let opened = url.map { model.open($0, in: paper.editor) } ?? model.newDocument(in: paper.editor)
        guard opened != nil else { return nil }
        let page = nextPage()
        let first = papers.isEmpty
        let outgoing = active
        papers.append(paper)
        placePapers()
        activate(paper)
        outgoing?.dismissPanels()
        let margin = placement?.margin ?? 0
        if start == nil, let placement, !first {
            // A next paper rises into its place of the cascade.
            paper.deal(on: page, margin: margin, floor: placement.floor)
        } else {
            // The first paper rises out of the input bar.
            paper.open(on: page, margin: margin, from: start ?? placement?.bar)
        }
        return paper
    }

    /// The page of a new paper: the first free place of the cascade.
    private func nextPage() -> CGRect {
        let screen = placement?.screen ?? NSScreen.main?.visibleFrame ?? .zero
        let floor = placement?.floor ?? screen.minY
        let margin = placement?.margin ?? 0
        let bar = placement?.bar ?? CGRect(x: screen.midX, y: floor, width: 0, height: 0)
        let base = WritePaper.page(bar: bar, floor: floor, screen: screen, margin: margin)
        return WritePaper.nextPage(
            base: base, screen: screen, margin: margin, open: papers.map(\.page).filter { $0 != .zero })
    }

    /// Shows the place of each open paper in the pill of its header.
    private func placePapers() {
        for (index, paper) in papers.enumerated() { paper.setPlace(index + 1, of: papers.count) }
    }

    /// Makes `paper` the active paper: the current document, with the
    /// tools of its header and the caret of the input bar.
    private func activate(_ paper: WritePaperController) {
        let changed = active !== paper
        active = paper
        for other in papers { other.isActive = other === paper }
        model.activate(paper.editor)
        if changed { host?.writeCaretMoved(paper.editor.caret) }
    }

    /// Brings `paper` to the front with the focus, and makes it active. A
    /// paper that takes the focus from another paper settles up into place.
    private func focus(_ paper: WritePaperController) {
        let outgoing = active
        let switches = outgoing !== paper && paper.isOpen && paper.window.alphaValue >= 1
        outgoing?.dismissPanels()
        present(paper, from: nil, focus: true)
        activate(paper)
        if switches { paper.settle() }
    }

    /// Puts each open paper back on the screen, with the active paper in
    /// front and with the focus. A paper that never opened takes a place of
    /// the cascade.
    private func restorePapers(from start: (WritePaperController) -> CGRect?) {
        let front = active ?? papers.last
        for paper in papers where paper !== front {
            present(paper, from: start(paper), focus: false)
        }
        guard let front else { return }
        present(front, from: start(front), focus: true)
        activate(front)
        host?.writeCaretMoved(caret)
    }

    private func present(_ paper: WritePaperController, from start: CGRect?, focus: Bool) {
        if paper.page == .zero {
            paper.open(on: nextPage(), margin: placement?.margin ?? 0, from: start, focus: focus)
        } else if paper.isOpen, paper.window.alphaValue >= 1 {
            if focus {
                host?.bringToFront(paper.window)
                paper.window.makeFirstResponder(paper.editor.textView)
            } else {
                host?.orderFront(paper.window)
            }
        } else {
            paper.reopen(from: start, focus: focus)
        }
    }

    /// A paper closed. Its document saves, and the last other paper takes
    /// the focus.
    private func closed(_ paper: WritePaperController) {
        model.close(paper.editor)
        let wasActive = active === paper
        papers.removeAll { $0 === paper }
        placePapers()
        guard wasActive else { return }
        active = nil
        if let last = papers.last, !desk.isOpen {
            focus(last)
        } else if let last = papers.last {
            activate(last)
        }
    }

    /// Takes away the paper of a document that went to the Trash, with no save.
    private func discardPapers() {
        for paper in papers where model.url(of: paper.editor) == nil {
            papers.removeAll { $0 === paper }
            paper.onClose = nil
            paper.close()
            if active === paper { active = nil }
        }
        placePapers()
        if active == nil, let last = papers.last { activate(last) }
    }

    // MARK: - The tools of the paper header

    /// Does the action of a tool of the header of the active paper.
    public func perform(_ tool: WriteTool) {
        perform(tool, on: paper)
    }

    /// Does the action of a tool of the header of `paper`. Close closes that
    /// paper. The other tools act on the active paper.
    private func perform(_ tool: WriteTool, on paper: WritePaperController) {
        switch tool {
        case .present:
            isPresenting ? endPresent() : present()
        case .newDocument:
            newDocument()
        case .documents:
            showDesk()
        case .share:
            share()
        case .close:
            paper.close()
        }
    }

    // MARK: - Present

    /// Opens the active paper as slides in one window above the keyboard,
    /// paused on the first beat. Nothing speaks until Play. The papers hide,
    /// and stay open.
    private func present() {
        guard !desk.isOpen, !isPresenting, !papers.isEmpty else { return }
        save()
        stopPreview()
        let deck = PresentDeck(content: PresentDeckParser.parse(paper.editor.text), voice: voice)
        let stage = PresentStageController(deck: deck, host: relay)
        stage.onClose = { [weak self] in self?.endPresent() }
        stage.onChange = { [weak self] in
            guard let self, isPresenting else { return }
            host?.writeCaretMoved(caret)
        }
        self.stage = stage
        for paper in papers {
            paper.dismissPanels()
            paper.window.orderOut(nil)
        }
        stage.show(in: deskArea.0)
        host?.writePanelChanged(.present)
        host?.writeCaretMoved(caret)
    }

    /// Stops the speech, closes the slide window, and brings the papers back.
    private func endPresent() {
        guard let stage else { return }
        self.stage = nil
        stage.onClose = nil
        stage.onChange = nil
        stage.deck.stop()
        stage.window.orderOut(nil)
        host?.windowClosed(stage.window)
        restorePapers(from: { _ in nil })
        host?.writePanelChanged(.paper)
        host?.writeCaretMoved(caret)
    }

    // MARK: - The preview of a beat

    /// Speaks one spoken paragraph of a paper. A second preview of the
    /// paragraph that speaks stops it.
    private func previewBeat(_ markdown: String) {
        let again = preview?.text == markdown
        stopPreview()
        guard !again else { return }
        let lines = markdown.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        let beat = PresentBeat(
            rawText: lines.filter { !$0.isEmpty }.joined(separator: " "),
            sourceRange: NSRange(location: 0, length: (markdown as NSString).length))
        let voice = voice
        let task = Task { [weak self] in
            try? await voice.speak(beat) { _ in }
            guard let self, self.preview?.text == markdown, !Task.isCancelled else { return }
            self.preview = nil
        }
        preview = (markdown, task)
    }

    private func stopPreview() {
        guard let preview else { return }
        self.preview = nil
        preview.task.cancel()
        voice.stop()
    }

    /// Saves the active paper, draws it as 4:5 PNG cards, and opens the
    /// share panel with each destination of the cards.
    /// A second press of Share closes the open share panel.
    private func share() {
        let paper = self.paper
        if paper.sharePanel.isOpen {
            paper.sharePanel.dismiss()
            return
        }
        save()
        guard let document = model.current else { return }
        let cards: [WriteShareCard]
        do {
            cards = try WriteShareImages.export(paper.editor.text, title: document.title, to: shareDirectory)
        } catch {
            paper.showNotice("Could not make the images to share")
            return
        }
        let environment = shareEnvironment
        let destinations = WriteShareDestination.available(in: environment, urls: cards.map(\.url))
        paper.showShare(
            cards, destinations: destinations,
            icon: { destination in
                environment.applicationURL(of: destination).flatMap(environment.icon).map(WriteSharePanel.smallIcon)
            },
            onPick: { [weak paper] destination, cards in
                guard let paper else { return }
                environment.share(cards, to: destination, anchor: paper.header.button(for: .share))
            })
    }

    // MARK: - The desk

    private func perform(_ command: WriteDeskCommand) {
        let selected = desk.desk.selected
        switch command {
        case .open:
            open(selected)
        case .rename:
            open(selected)
            paper.editor.selectTitle()
        case .newDocument:
            open(.newDocument)
        case .back:
            if papers.isEmpty, !deskOverPaper {
                closeDesk()
            } else if papers.isEmpty {
                open(selected)
            } else {
                leaveDesk(opening: nil)
            }
        case .duplicate:
            guard let url = selected.url, let copy = model.duplicate(url) else { return }
            desk.update(documents: model.documents, select: copy.url)
        case .reveal:
            guard let url = selected.url else { return }
            reveal(url)
        case .trash:
            guard case .document(let document) = selected else { return }
            model.moveToTrash(document.url)
            discardPapers()
            desk.update(documents: model.documents)
            if model.trashed != nil { desk.showUndo(title: document.title) }
        case .undo:
            guard let back = model.undoTrash() else { return }
            desk.hideUndo()
            desk.update(documents: model.documents, select: back.url)
        case .close:
            closeDesk()
        }
    }

    /// Opens a card on a paper. The open papers come back out of their
    /// cards, the picked paper grows out of its card in front, and the other
    /// cards go down into the bar.
    private func open(_ item: WriteDesk.Item) {
        model.forgetTrash()
        if item.url.flatMap(model.editor(of:)) == nil {
            leaveDesk(opening: item)
        } else {
            if let url = item.url, let open = papers.first(where: { model.url(of: $0.editor) == url }) {
                active = open
            }
            leaveDesk(opening: nil)
        }
    }

    /// Closes the desk, brings back the open papers, and opens `item` on a
    /// new paper in front.
    private func leaveDesk(opening item: WriteDesk.Item?) {
        let cards = Dictionary(
            papers.compactMap { paper in model.url(of: paper.editor).map { (ObjectIdentifier(paper), $0) } },
            uniquingKeysWith: { first, _ in first })
        let frames = cards.mapValues { desk.cardFrame(of: $0) }
        let start = item.map { desk.cardFrame(of: $0.url) } ?? nil
        let front = active.flatMap { model.url(of: $0.editor) }
        desk.hide(opening: item?.url ?? front, newDocument: item == .newDocument)
        if let item {
            for paper in papers {
                present(paper, from: frames[ObjectIdentifier(paper)] ?? nil, focus: false)
            }
            switch item {
            case .newDocument: openPaper(nil, from: start)
            case .document(let document): openPaper(document.url, from: start)
            }
        } else {
            restorePapers(from: { frames[ObjectIdentifier($0)] ?? nil })
        }
        host?.writePanelChanged(panel)
        host?.writeCaretMoved(caret)
    }

    private func closeDesk() {
        save()
        model.forgetTrash()
        desk.hide()
        host?.windowClosed(desk.window)
        host?.writePanelChanged(panel)
    }

    private func open(_ link: WriteLink) {
        switch link {
        case .wiki(let target):
            guard let document = model.document(titled: target) else { return }
            openPaper(document.url, from: nil)
        case .url(let text):
            guard let url = URL(string: text),
                ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "")
            else { return }
            openURL(url)
        }
    }
}

/// Stands between the windows of Write and the host, so that a move of the
/// focus from one window of Write to another is no change of the key window
/// for the keyboard. A window that stops being key says so on the next turn
/// of the run loop, when the next key window of Write has said that it took
/// the focus.
@MainActor
private final class WriteHostRelay: WriteHost {
    private weak var host: (any WriteHost)?
    private let scheduler: any DelayScheduler
    private var isKey = false
    /// Counts the windows of Write that became key.
    private var keyTurns = 0

    init(host: any WriteHost, scheduler: any DelayScheduler) {
        self.host = host
        self.scheduler = scheduler
    }

    func bringToFront(_ window: NSWindow) { host?.bringToFront(window) }
    func orderFront(_ window: NSWindow) { host?.orderFront(window) }
    func windowClosed(_ window: NSWindow) { host?.windowClosed(window) }
    func writePanelChanged(_ panel: WritePanel) { host?.writePanelChanged(panel) }
    func writeCaretMoved(_ caret: EditorCaret) { host?.writeCaretMoved(caret) }

    func writeKeyChanged(_ isKey: Bool) {
        guard !isKey else {
            keyTurns += 1
            if !self.isKey {
                self.isKey = true
                host?.writeKeyChanged(true)
            }
            return
        }
        let turn = keyTurns
        _ = scheduler.schedule(after: 0) { [weak self] in
            guard let self, self.isKey, self.keyTurns == turn else { return }
            self.isKey = false
            self.host?.writeKeyChanged(false)
        }
    }
}
