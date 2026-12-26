import Foundation

public enum SigningError: LocalizedError {
    case identityNotFound(URL)

    public var errorDescription: String? {
        switch self {
        case .identityNotFound(let keychain):
            "No \"\(signingCertificateName)\" identity in \(keychain.path)"
        }
    }
}

/// The self-signed certificate that builds are signed with on this machine.
/// macOS ties the permissions that it grants an app to the app's signature.
/// An ad hoc signature identifies one exact build, so macOS asks again after
/// each install. A signature from one certificate identifies every build.
public let signingCertificateName = "Nab Local Code Signing"

/// The certificate has a keychain of its own, which is not on the user's
/// search list. Other tools do not find the identity there, and codesign can
/// use it without a prompt from the login keychain.
public let signingKeychain: URL = {
    if let path = ProcessInfo.processInfo.environment["NAB_SIGNING_KEYCHAIN"], !path.isEmpty {
        return URL(filePath: path)
    }
    return FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Library/Keychains/nab-signing.keychain-db")
}()

/// Not a secret. The file's permissions protect the key, as they would
/// protect a key file, and a script has to unlock the keychain unattended.
private let signingKeychainPassword = "nab"

private let security = "/usr/bin/security"

/// The hash of the signing certificate, if this machine has the identity.
public func signingIdentity() throws -> String? {
    guard FileManager.default.fileExists(atPath: signingKeychain.path) else { return nil }
    let identities = try run(
        security, ["find-identity", "-p", "codesigning", signingKeychain.path],
        capturingOutput: true
    )
    for line in identities.split(separator: "\n") where line.contains("\"\(signingCertificateName)\"") {
        let hash = line.split(separator: " ").first { $0.count == 40 && $0.allSatisfy(\.isHexDigit) }
        if let hash { return String(hash) }
    }
    return nil
}

/// Creates the signing identity. Call this only when there is none: a new
/// certificate is a new signature, and macOS asks for every permission again.
public func createSigningIdentity() throws -> String {
    let fileManager = FileManager.default
    let workDirectory = fileManager.temporaryDirectory.appending(path: "nab-signing-\(UUID().uuidString)")
    try fileManager.createDirectory(
        at: workDirectory,
        withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700]
    )
    defer { try? fileManager.removeItem(at: workDirectory) }

    let configuration = workDirectory.appending(path: "openssl.cnf")
    let key = workDirectory.appending(path: "key.pem")
    let certificate = workDirectory.appending(path: "certificate.pem")
    let identity = workDirectory.appending(path: "identity.p12")
    try """
    [req]
    distinguished_name = name
    x509_extensions = extensions
    prompt = no
    [name]
    CN = \(signingCertificateName)
    [extensions]
    basicConstraints = critical,CA:false
    keyUsage = critical,digitalSignature
    extendedKeyUsage = critical,codeSigning
    """.write(to: configuration, atomically: true, encoding: .utf8)

    let openssl = "/usr/bin/openssl"
    try run(
        openssl,
        [
            "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "7300",
            "-config", configuration.path, "-keyout", key.path, "-out", certificate.path,
        ]
    )
    try run(
        openssl,
        [
            "pkcs12", "-export", "-name", signingCertificateName,
            "-inkey", key.path, "-in", certificate.path,
            "-out", identity.path, "-passout", "pass:\(signingKeychainPassword)",
        ]
    )

    if !fileManager.fileExists(atPath: signingKeychain.path) {
        try fileManager.createDirectory(
            at: signingKeychain.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try run(security, ["create-keychain", "-p", signingKeychainPassword, signingKeychain.path])
        // Without arguments, this stops the keychain locking itself after a
        // timeout or when the machine sleeps.
        try run(security, ["set-keychain-settings", signingKeychain.path])
    }
    try unlockSigningKeychain()
    try run(
        security,
        [
            "import", identity.path, "-k", signingKeychain.path,
            "-P", signingKeychainPassword, "-T", "/usr/bin/codesign",
        ],
        capturingOutput: true
    )
    // Lets Apple's own tools use the key without a prompt.
    try run(
        security,
        [
            "set-key-partition-list", "-S", "apple-tool:,apple:", "-s",
            "-k", signingKeychainPassword, signingKeychain.path,
        ],
        capturingOutput: true
    )

    guard let hash = try signingIdentity() else {
        throw SigningError.identityNotFound(signingKeychain)
    }
    return hash
}

/// The codesign arguments that sign as the signing identity, or ad hoc when
/// this machine has none.
public func signerArguments(for identity: String?) throws -> [String] {
    guard let identity else { return ["--sign", "-"] }
    try unlockSigningKeychain()
    return ["--sign", identity, "--keychain", signingKeychain.path]
}

/// A keychain that is not the login keychain is locked again after a restart.
private func unlockSigningKeychain() throws {
    try run(security, ["unlock-keychain", "-p", signingKeychainPassword, signingKeychain.path])
}
