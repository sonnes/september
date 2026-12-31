import Foundation

/// SwiftPM makes this for the package. The Blood app reads the files itself,
/// so nothing here needs them.
extension Bundle {
    static let module = Bundle.main
}
