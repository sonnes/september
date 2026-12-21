import Foundation

/// The editor of a `WriteModel`.
@MainActor
public protocol WriteEditing: AnyObject {
    /// Shows the Markdown of a document. An empty text is a new document.
    func show(_ text: String)
    /// The Markdown of the editor, for a save.
    var text: String { get }
}

/// The documents of Write: the document list, the open documents, and the
/// saves of the editor texts.
///
/// Each open document has its own session: its file, its `WriteEditing`
/// editor, and its own delayed save. The model shows a document in the
/// editor of its session, and reads the text of that editor for each save.
/// The editor calls `edited(_:)` after each edit. The model saves the edits
/// of a session `saveDelay` after its last edit, and before another
/// document opens in its editor. A load of a document is not an edit, so it
/// saves nothing. `current` is the document of the active session.
@MainActor
public final class WriteModel: ObservableObject {
    @Published public private(set) var documents: [WriteDocument] = []
    /// The document of the active editor, or nil when no document is open.
    @Published public private(set) var current: WriteDocument?
    /// The last error of the folder, for the paper and the desk to show. A
    /// list or an open of a document that succeeds clears it. It never holds
    /// document text.
    @Published public private(set) var failure: String?
    /// The document of the last Move to Trash, until Undo or the next move.
    @Published public private(set) var trashed: WriteDocument?
    /// Where the last Move to Trash put the file.
    private var trashedFile: URL?

    public let library: DocumentLibrary

    public static let saveDelay: TimeInterval = 0.12

    private let scheduler: any DelayScheduler

    /// One open document in one editor.
    private final class Session {
        let editor: any WriteEditing
        var url: URL
        var isEdited = false
        var pendingSave: (any ScheduledWork)?

        init(editor: any WriteEditing, url: URL) {
            self.editor = editor
            self.url = url
        }
    }

    /// The open documents, in the order they opened.
    private var sessions: [Session] = []
    private weak var active: Session?

    public init(library: DocumentLibrary, scheduler: any DelayScheduler = MainQueueScheduler()) {
        self.library = library
        self.scheduler = scheduler
    }

    /// The open documents, in the order they opened.
    public var openDocuments: [WriteDocument] { sessions.map(document(of:)) }

    /// The file of the document in `editor`, or nil when it shows none.
    public func url(of editor: any WriteEditing) -> URL? {
        session(of: editor)?.url
    }

    /// The editor that shows the document at `url`, if one does.
    public func editor(of url: URL) -> (any WriteEditing)? {
        sessions.first { $0.url == url }?.editor
    }

    /// The user changed the text in `editor`. The model saves it
    /// `saveDelay` after the last edit.
    public func edited(_ editor: any WriteEditing) {
        guard let session = session(of: editor) else { return }
        session.isEdited = true
        session.pendingSave?.cancel()
        session.pendingSave = scheduler.schedule(after: Self.saveDelay) { [weak self, weak session] in
            guard let self, let session else { return }
            self.save(session)
        }
    }

    /// Lists the folder and opens the newest document in `editor`, or a new one.
    public func start(in editor: any WriteEditing) {
        reload()
        if let newest = documents.first {
            open(newest.url, in: editor)
        } else {
            newDocument(in: editor)
        }
    }

    /// Lists the folder again. It opens no document.
    public func list() {
        reload()
    }

    /// Creates a document and opens it in `editor`. Each open document saves first.
    @discardableResult
    public func newDocument(in editor: any WriteEditing) -> WriteDocument? {
        save()
        do {
            let document = try library.create()
            reload()
            return open(document, in: editor)
        } catch {
            report(error)
            return nil
        }
    }

    /// Opens the document at `url` in `editor`, and makes it the active
    /// editor. If `editor` shows another document, that document saves
    /// first. If it shows this document, it stays as it is.
    @discardableResult
    public func open(_ url: URL, in editor: any WriteEditing) -> WriteDocument? {
        if let session = session(of: editor), session.url == url {
            activate(editor)
            return current
        }
        guard let document = documents.first(where: { $0.url == url }) else { return nil }
        return open(document, in: editor)
    }

    /// Makes the document of `editor` the current document.
    public func activate(_ editor: any WriteEditing) {
        guard let session = session(of: editor) else { return }
        active = session
        current = document(of: session)
    }

    /// Saves the document of `editor`, and closes its session. The last
    /// other open document becomes current.
    public func close(_ editor: any WriteEditing) {
        guard let session = session(of: editor) else { return }
        save(session)
        remove(session)
    }

    /// Copies a document as "Title 2". The open documents save first, so
    /// the copy has their last words.
    @discardableResult
    public func duplicate(_ url: URL) -> WriteDocument? {
        save()
        guard let document = documents.first(where: { $0.url == url }) else { return nil }
        do {
            let copy = try library.duplicate(document)
            reload()
            return documents.first { $0.url == copy.url } ?? copy
        } catch {
            report(error)
            return nil
        }
    }

    /// Moves a document to the Trash. The other open documents save first.
    /// An open document that goes closes, with no save.
    public func moveToTrash(_ url: URL) {
        let gone = sessions.first { $0.url == url }
        for session in sessions where session !== gone { save(session) }
        guard let document = documents.first(where: { $0.url == url }) else { return }
        do {
            trashedFile = try library.moveToTrash(document)
            trashed = document
            if let gone { remove(gone) }
            reload()
        } catch {
            report(error)
        }
    }

    /// Puts the document of the last Move to Trash back in the folder.
    @discardableResult
    public func undoTrash() -> WriteDocument? {
        guard let file = trashedFile, let document = trashed else { return nil }
        trashedFile = nil
        trashed = nil
        do {
            let back = try library.restore(file, as: document.title)
            reload()
            return documents.first { $0.url == back.url } ?? back
        } catch {
            report(error)
            return nil
        }
    }

    /// Forgets the last Move to Trash, so that Undo no longer offers it.
    public func forgetTrash() {
        trashedFile = nil
        trashed = nil
    }

    /// The document that a `[[` link names, in any case.
    public func document(titled title: String) -> WriteDocument? {
        documents.first { $0.title == title }
            ?? documents.first { $0.title.caseInsensitiveCompare(title) == .orderedSame }
    }

    /// The first `lines` lines of `document`, for its card on the desk. If
    /// the read fails, the model keeps the error and the card has no lines.
    public func preview(_ document: WriteDocument, lines: Int) -> [String] {
        do {
            return DocumentLibrary.preview(of: try library.read(document), lines: lines)
        } catch {
            report(error)
            return []
        }
    }

    /// Saves the edits of each open document now. A file takes the name
    /// of its first heading. A document with no edits does not save.
    public func save() {
        for session in sessions { save(session) }
    }

    /// Saves the edits of the document in `editor` now.
    public func save(_ editor: any WriteEditing) {
        guard let session = session(of: editor) else { return }
        save(session)
    }

    private func save(_ session: Session) {
        session.pendingSave?.cancel()
        session.pendingSave = nil
        guard session.isEdited else { return }
        do {
            let saved = try library.save(session.editor.text, to: session.url)
            session.isEdited = false
            session.url = saved
            reload()
            if session === active { current = document(of: session) }
        } catch {
            report(error)
        }
    }

    @discardableResult
    private func open(_ document: WriteDocument, in editor: any WriteEditing) -> WriteDocument? {
        do {
            let text = try library.read(document)
            if let old = session(of: editor) {
                save(old)
                old.url = document.url
            } else {
                sessions.append(Session(editor: editor, url: document.url))
            }
            failure = nil
            editor.show(text)
            activate(editor)
            return current
        } catch {
            report(error)
            return nil
        }
    }

    private func remove(_ session: Session) {
        session.pendingSave?.cancel()
        sessions.removeAll { $0 === session }
        guard active === session || active == nil else { return }
        active = sessions.last
        current = sessions.last.map(document(of:))
    }

    private func session(of editor: any WriteEditing) -> Session? {
        sessions.first { $0.editor === editor }
    }

    private func document(of session: Session) -> WriteDocument {
        documents.first { $0.url == session.url } ?? WriteDocument(url: session.url, modified: Date())
    }

    private func reload() {
        do {
            documents = try library.documents()
            failure = nil
        } catch {
            report(error)
        }
    }

    private func report(_ error: any Error) {
        failure = (error as NSError).localizedDescription
    }
}
