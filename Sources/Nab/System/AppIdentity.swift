import Foundation

nonisolated enum AppIdentity {
    static let defaultBundleIdentifier = "net.hiew.Nab"
    static let debugBundleIdentifier = "net.hiew.Nab.debug"
    static let bundleIdentifier = Bundle.main.bundleIdentifier ?? defaultBundleIdentifier
    static let name = name(forBundleIdentifier: bundleIdentifier) ?? "Nab"

    /// The name that a copy of Nab shows and keeps its files under. A Debug
    /// copy has its own, so that it can run beside the installed copy without
    /// touching that copy's files. Any other process only hosts this code.
    static func name(forBundleIdentifier bundleIdentifier: String) -> String? {
        switch bundleIdentifier {
        case defaultBundleIdentifier: "Nab"
        case debugBundleIdentifier: "Nab Debug"
        default: nil
        }
    }

    static func namespaced(_ name: String) -> String {
        "\(bundleIdentifier).\(name)"
    }
}
