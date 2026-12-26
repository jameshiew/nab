// Makes sure this machine has the certificate that builds are signed with, so
// that macOS keeps the permissions it granted Nab when Nab is installed again.
// An existing certificate is kept, because a new one is a new signature.

import ScriptSupport

do {
    if let identity = try signingIdentity() {
        print("Signing certificate \"\(signingCertificateName)\" (\(identity)) is in \(signingKeychain.path)")
    } else {
        let identity = try createSigningIdentity()
        print(
            "Created signing certificate \"\(signingCertificateName)\" (\(identity)) in \(signingKeychain.path)"
        )
    }
} catch {
    fail(error)
}
