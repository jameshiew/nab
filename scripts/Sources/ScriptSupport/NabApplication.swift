import AppKit
import Darwin

public enum NabApplicationError: LocalizedError {
    case invalidBundle(URL)
    case didNotQuit([pid_t])
    case didNotStayRunning(URL)

    public var errorDescription: String? {
        switch self {
        case .invalidBundle(let url):
            "Expected an application bundle at \(url.path)"
        case .didNotQuit(let processIDs):
            "Nab is still running (pid \(processIDs.map(String.init).joined(separator: ", "))). "
                + "Quit it from the menu bar and try again."
        case .didNotStayRunning(let url):
            "Nab exited right after it was launched from \(url.path)"
        }
    }
}

/// The bundle identifier every copy of Nab is built with.
public func nabBundleIdentifier() throws -> String {
    let infoPlist = projectRoot.appending(path: "Sources/Nab/Resources/Info.plist")
    guard let info = NSDictionary(contentsOf: infoPlist),
        let identifier = info["CFBundleIdentifier"] as? String
    else { throw NabApplicationError.invalidBundle(infoPlist) }
    return identifier
}

/// Quits every running copy of Nab and waits for the processes to exit. Nab
/// refuses to launch beside another copy, so a launch that follows depends on
/// them being gone.
public func quitNab(timeout: Duration = .seconds(20)) throws {
    let applications = NSRunningApplication.runningApplications(
        withBundleIdentifier: try nabBundleIdentifier()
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
