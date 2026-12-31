import AppKit
import SeptemberKit

/// The C interface over `WriteController`. `write.blood` declares each
/// function. Call them on the main thread. A function that gives text returns
/// its length, and `write_result` hands the bytes over one time.

// MARK: - Text in and out

/// The length that says "no value", as opposed to an empty text.
let none = UInt64.max

@MainActor private var result = Data()

func text(_ bytes: UnsafePointer<UInt8>?, _ length: UInt64) -> String {
    guard let bytes, length > 0 else { return "" }
    return String(decoding: UnsafeBufferPointer(start: bytes, count: Int(length)), as: UTF8.self)
}

@MainActor func give(_ value: some Encodable) -> UInt64 {
    guard let json = try? JSONEncoder().encode(value) else { return none }
    result = json
    return UInt64(json.count)
}

/// Copies the last answer and forgets it, because it can hold the text of a
/// document.
@_cdecl("write_result") @MainActor
public func takeResult(_ out: UnsafeMutablePointer<UInt8>, _ capacity: UInt64) -> UInt64 {
    let count = min(result.count, Int(capacity))
    result.copyBytes(to: out, count: count)
    result.resetBytes(in: 0..<result.count)
    result = Data()
    return UInt64(count)
}

// MARK: - Events

/// What happened in Write since the last look. Each kind waits one time,
/// because the app reads the new state from `write_state`.
@MainActor final class Changes {
    static let shared = Changes()
    private var kinds: [String] = []
    private var ends: [Int32] = [-1, -1]

    /// The end of the pipe that `Shell.fd` watches.
    var descriptor: Int32 { ends[0] }

    private init() {
        guard pipe(&ends) == 0 else { return }
        for end in ends {
            _ = fcntl(end, F_SETFL, O_NONBLOCK)
            _ = fcntl(end, F_SETFD, FD_CLOEXEC)
        }
    }

    func add(_ kind: String) {
        guard !kinds.contains(kind) else { return }
        kinds.append(kind)
        if kinds.count == 1 { _ = write(ends[1], "e", 1) }
    }

    func take() -> [String] {
        var bytes = [UInt8](repeating: 0, count: 16)
        while read(ends[0], &bytes, bytes.count) > 0 {}
        defer { kinds = [] }
        return kinds
    }
}

@_cdecl("write_events_fd") @MainActor
public func eventsDescriptor() -> Int32 { Changes.shared.descriptor }

@_cdecl("write_events_take") @MainActor
public func takeEvents() -> UInt64 { give(Changes.shared.take()) }

// MARK: - The host

extension NSApplication: @retroactive ActivatingApp {}
extension NSWindow: @retroactive FocusWindow {}

/// Holds Write, and stands in for the `AppDelegate` of the Swift app.
@MainActor final class Host: WriteHost {
    static let shared = Host()
    var write: WriteController?
    /// False in a check: the windows of Write then stay off the screen.
    var showsWindows = true
    private(set) var isKey = false
    private let activation = WindowActivation(app: NSApplication.shared)

    private init() {
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [activation] _ in
            MainActor.assumeIsolated { activation.appBecameActive(keyWindow: NSApp.keyWindow) }
        }
    }

    func bringToFront(_ window: NSWindow) {
        if showsWindows { activation.bringToFront(window) }
    }

    func orderFront(_ window: NSWindow) {
        if showsWindows { window.orderFront(nil) }
    }

    func windowClosed(_ window: NSWindow) {
        activation.windowClosed(window)
        Changes.shared.add("closed")
    }

    func writeKeyChanged(_ isKey: Bool) {
        self.isKey = isKey
        Changes.shared.add("key")
    }

    func writePanelChanged(_ panel: WritePanel) { Changes.shared.add("panel") }
    func writeCaretMoved(_ caret: EditorCaret) { Changes.shared.add("caret") }

    /// The window of Write with the focus, or the first one on the screen.
    var frontWindow: NSWindow? {
        guard let windows = write?.visibleWindows else { return nil }
        if let key = NSApp.keyWindow, windows.contains(key) { return key }
        return windows.first
    }
}

// MARK: - Write

/// Opens Write over the documents in `folder`. With a `trash`, a removed
/// document goes there, and not to the Trash of macOS.
@_cdecl("write_open") @MainActor
public func open(
    _ folder: UnsafePointer<UInt8>?, _ folderLength: UInt64, _ trash: UnsafePointer<UInt8>?, _ trashLength: UInt64,
    _ showsWindows: Bool
) {
    let folder = URL(fileURLWithPath: text(folder, folderLength), isDirectory: true)
    let bin = trashLength == 0 ? DocumentTrash.system
        : .folder(URL(fileURLWithPath: text(trash, trashLength), isDirectory: true))
    Host.shared.showsWindows = showsWindows
    Host.shared.write = WriteController(host: Host.shared, library: DocumentLibrary(folder: folder, trash: bin))
}

/// Brings Write to the front. The bar is the input bar on the screen, and it
/// has no width when the keyboard is hidden.
@_cdecl("write_show") @MainActor
public func show(
    _ barX: Double, _ barY: Double, _ barWidth: Double, _ barHeight: Double, _ floor: Double,
    _ x: Double, _ y: Double, _ width: Double, _ height: Double, _ margin: Double
) {
    let bar = barWidth > 0 ? CGRect(x: barX, y: barY, width: barWidth, height: barHeight) : nil
    Host.shared.write?.show(
        from: bar, floor: floor, screen: CGRect(x: x, y: y, width: width, height: height), margin: margin)
}

/// Opens a new document on a paper. From the desk, its card becomes the paper.
@_cdecl("write_new") @MainActor
public func newDocument() {
    guard let write = Host.shared.write else { return }
    if write.desk.isOpen { write.desk.onCommand?(.newDocument) } else { write.newDocument() }
}

@_cdecl("write_desk") @MainActor
public func desk() { Host.shared.write?.showDesk() }

/// Closes the active paper, which saves its document.
@_cdecl("write_close") @MainActor
public func close() { Host.shared.write?.paper.close() }

/// Saves each open document now.
@_cdecl("write_save") @MainActor
public func save() { Host.shared.write?.save() }

private struct State: Encodable {
    let key: Bool
    let panel: String
    let text: String
    let caret: Int
    let length: Int
    let windows: Int
}

/// The state that the app follows, as JSON.
@_cdecl("write_state") @MainActor
public func state() -> UInt64 {
    guard let write = Host.shared.write else { return none }
    let caret = write.caret
    let panel = switch write.panel {
    case .paper: "paper"
    case .desk: "desk"
    case .present: "present"
    }
    return give(
        State(
            key: Host.shared.isKey, panel: panel, text: caret.text, caret: caret.caret, length: caret.length,
            windows: write.visibleWindows.count))
}

/// Replaces the typed word before the caret in one edit. It gives false when
/// Write cannot, and then the keyboard types the word.
@_cdecl("write_replace") @MainActor
public func replace(
    _ typed: UnsafePointer<UInt8>?, _ typedLength: UInt64, _ word: UnsafePointer<UInt8>?, _ wordLength: UInt64
) -> Bool {
    Host.shared.write?.replace(text(typed, typedLength), beforeCaretWith: text(word, wordLength)) ?? false
}

private struct Frame: Encodable {
    let x: Double
    let y: Double
    let w: Double
    let h: Double

    init(_ rect: CGRect) {
        (x, y, w, h) = (rect.minX, rect.minY, rect.width, rect.height)
    }
}

/// The frame of the window of Write in front.
@_cdecl("write_frame") @MainActor
public func frame() -> UInt64 {
    Host.shared.frontWindow.map { give(Frame($0.frame)) } ?? none
}

/// Moves the window of Write in front, and gives its new frame.
@_cdecl("write_set_frame") @MainActor
public func setFrame(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> UInt64 {
    Host.shared.frontWindow?.setFrame(CGRect(x: x, y: y, width: width, height: height), display: true)
    return frame()
}
