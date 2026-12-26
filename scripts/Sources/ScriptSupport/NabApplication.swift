import AppKit
import Darwin

public enum NabApplicationError: LocalizedError {
    case invalidBundle(URL)
    case invalidInfoPlist(URL)
    case missingInfoValue(String, BuildConfiguration)
    case didNotQuit([pid_t])
    case didNotStayRunning(URL)

    public var errorDescription: String? {
        switch self {
        case .invalidBundle(let url):
            "Expected an application bundle at \(url.path)"
        case .invalidInfoPlist(let url):
            "Expected an Info.plist dictionary at \(url.path)"
        case .missingInfoValue(let key, let configuration):
            "No \(key) in the Info.plist of the \(configuration.rawValue) build"
        case .didNotQuit(let processIDs):
            "Nab is still running (pid \(processIDs.map(String.init).joined(separator: ", "))). "
                + "Quit it from the menu bar and try again."
        case .didNotStayRunning(let url):
            "Nab exited right after it was launched from \(url.path)"
        }
    }
}

/// The Info.plist that a copy of Nab is built with. A Debug copy has its own
/// identifier and name, so that it can run beside the installed copy.
public func nabInfo(for configuration: BuildConfiguration) throws -> [String: Any] {
    let resources = projectRoot.appending(path: "Sources/Nab/Resources")
    var info = try infoDictionary(at: resources.appending(path: "Info.plist"))
    if configuration == .debug {
        let debugInfo = try infoDictionary(at: resources.appending(path: "InfoDebug.plist"))
        info.merge(debugInfo) { _, debugValue in debugValue }
    }
    return info
}

public func nabBundleIdentifier(for configuration: BuildConfiguration) throws -> String {
    try nabInfoValue("CFBundleIdentifier", for: configuration)
}

/// The name that a copy of Nab shows and keeps its logs under.
public func nabName(for configuration: BuildConfiguration) throws -> String {
    try nabInfoValue("CFBundleName", for: configuration)
}

private func nabInfoValue(_ key: String, for configuration: BuildConfiguration) throws -> String {
    guard let value = try nabInfo(for: configuration)[key] as? String else {
        throw NabApplicationError.missingInfoValue(key, configuration)
    }
    return value
}

private func infoDictionary(at url: URL) throws -> [String: Any] {
    let data = try Data(contentsOf: url)
    guard let info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    else { throw NabApplicationError.invalidInfoPlist(url) }
    return info
}

/// Quits every running copy of Nab that was built with a configuration and
/// waits for the processes to exit. Nab refuses to launch beside another copy
/// with the same identifier, so a launch that follows depends on them being
/// gone.
public func quitNab(_ configuration: BuildConfiguration, timeout: Duration = .seconds(20)) throws {
    let applications = NSRunningApplication.runningApplications(
        withBundleIdentifier: try nabBundleIdentifier(for: configuration)
    )
    guard !applications.isEmpty else { return }
    applications.forEach { $0.terminate() }

    let deadline = ContinuousClock.now + timeout
    var remaining = applications.map(\.processIdentifier)
    while true {
        remaining.removeAll { !isRunning($0) }
        if remaining.isEmpty { return }
        guard ContinuousClock.now < deadline else {
            throw NabApplicationError.didNotQuit(remaining)
        }
        usleep(100_000)
    }
}

/// Launches exactly this copy of Nab, and fails if it does not keep running.
public func launchNab(at application: URL) async throws -> pid_t {
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.activates = false
    configuration.allowsRunningApplicationSubstitution = false
    let processID = try await NSWorkspace.shared
        .openApplication(at: application, configuration: configuration)
        .processIdentifier
    try await Task.sleep(for: .seconds(1))
    guard isRunning(processID) else {
        throw NabApplicationError.didNotStayRunning(application)
    }
    return processID
}

private func isRunning(_ processID: pid_t) -> Bool {
    kill(processID, 0) == 0 || errno == EPERM
}
