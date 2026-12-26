// Installs the release build and leaves it running. Everything that can fail is
// done to a staged copy first, so a failed install keeps the previous one.

import Foundation
import ScriptSupport

func install(_ source: URL, to destination: URL) async throws -> pid_t {
    let fileManager = FileManager.default
    guard Bundle(url: source)?.executableURL != nil else {
        throw NabApplicationError.invalidBundle(source)
    }

    // Staged beside the destination, because a rename has to stay on one volume.
    let applications = destination.deletingLastPathComponent()
    let staging = applications.appending(path: ".Nab-\(UUID().uuidString)")
    let staged = staging.appending(path: destination.lastPathComponent)
    try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
    defer { try? fileManager.removeItem(at: staging) }
    try fileManager.copyItem(at: source, to: staged)
    try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", staged.path])

    try quitNab(.release)
    guard fileManager.fileExists(atPath: destination.path) else {
        try fileManager.moveItem(at: staged, to: destination)
        return try await launchNab(at: destination)
    }
    do {
        _ = try fileManager.replaceItemAt(
            destination, withItemAt: staged, options: .usingNewMetadataOnly
        )
    } catch {
        _ = try? await launchNab(at: destination)
        throw error
    }
    return try await launchNab(at: destination)
}

do {
    let source = projectRoot.appending(path: "build/release/Nab.app")
    let destination = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Applications/Nab.app")
    let processID = try await install(source, to: destination)
    let revision =
        NSDictionary(contentsOf: destination.appending(path: "Contents/Info.plist"))?["NabSourceRevision"]
        as? String ?? "unknown"
    print("Installed \(destination.path) (\(revision)), running as pid \(processID)")
} catch {
    fail(error)
}
