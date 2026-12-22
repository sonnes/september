/// The panels of Write: `Resources/Panels/write.json` on the paper,
/// `write-documents.json` on the desk, and `write-present.json` while a
/// document presents.
public enum WritePanel: Equatable, Sendable {
    case paper
    case desk
    case present
}
