import Foundation

/// The panels shipped with the app: the Text and System keypads, and the
/// three panels of Write.
///
/// File names are the identity: `text.json`, `system.json`, `write.json`,
/// `write-documents.json`, and `write-present.json`.
public struct PanelStore: Sendable {
    public let text: PanelDefinition
    public let system: PanelDefinition
    /// The keys of the Write paper.
    public let write: PanelDefinition
    /// The keys of the Write desk.
    public let writeDocuments: PanelDefinition
    /// The keys of Present: play, move, and go back to the paper.
    public let writePresent: PanelDefinition

    public init(
        text: PanelDefinition,
        system: PanelDefinition,
        write: PanelDefinition,
        writeDocuments: PanelDefinition,
        writePresent: PanelDefinition
    ) {
        self.text = text
        self.system = system
        self.write = write
        self.writeDocuments = writeDocuments
        self.writePresent = writePresent
    }

    /// The key combinations of the Text and System keypads.
    public var keypadShortcuts: Set<Shortcut> {
        Set(
            [text, system]
                .flatMap { $0.buttons + ($0.footer?.buttons ?? []) }
                .compactMap { button -> Shortcut? in
                    if case .shortcut(let shortcut) = button.action { return shortcut }
                    return nil
                })
    }

    /// The keys of the paper, the desk, or Present of Write.
    public func writePanel(for panel: WritePanel) -> PanelDefinition {
        switch panel {
        case .paper: write
        case .desk: writeDocuments
        case .present: writePresent
        }
    }

    /// Loads the panels from `Resources/Panels`. Throws when a panel is
    /// missing or a file does not decode.
    public static func bundled() throws -> PanelStore {
        guard let root = Bundle.module.url(forResource: "Panels", withExtension: nil) else {
            throw PanelDecodingError.missingPanel("Panels")
        }
        let decoder = JSONDecoder()

        func load(_ name: String) throws -> PanelDefinition {
            let url = root.appendingPathComponent(name).appendingPathExtension("json")
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw PanelDecodingError.missingPanel(name)
            }
            return try decoder.decode(PanelDefinition.self, from: Data(contentsOf: url))
        }

        return PanelStore(
            text: try load("text"),
            system: try load("system"),
            write: try load("write"),
            writeDocuments: try load("write-documents"),
            writePresent: try load("write-present")
        )
    }
}
