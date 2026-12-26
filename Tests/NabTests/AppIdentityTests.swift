import Foundation
import XCTest

@testable import Nab

final class AppIdentityTests: XCTestCase {
    func testUnbundledIdentifierMatchesAppMetadata() throws {
        let metadata = try metadata(in: "Info.plist")

        XCTAssertEqual(metadata["CFBundleIdentifier"] as? String, AppIdentity.defaultBundleIdentifier)
        XCTAssertEqual(
            metadata["CFBundleName"] as? String,
            AppIdentity.name(forBundleIdentifier: AppIdentity.defaultBundleIdentifier)
        )
    }

    func testDebugIdentityMatchesDebugAppMetadata() throws {
        let metadata = try metadata(in: "InfoDebug.plist")

        XCTAssertEqual(metadata["CFBundleIdentifier"] as? String, AppIdentity.debugBundleIdentifier)
        XCTAssertEqual(
            metadata["CFBundleName"] as? String,
            AppIdentity.name(forBundleIdentifier: AppIdentity.debugBundleIdentifier)
        )
    }

    func testDebugCopyDoesNotShareTheInstalledCopysIdentity() {
        XCTAssertNotEqual(AppIdentity.debugBundleIdentifier, AppIdentity.defaultBundleIdentifier)
        XCTAssertNotEqual(
            AppIdentity.name(forBundleIdentifier: AppIdentity.debugBundleIdentifier),
            AppIdentity.name(forBundleIdentifier: AppIdentity.defaultBundleIdentifier)
        )
    }

    func testProcessThatOnlyHostsTheCodeHasNoName() {
        XCTAssertNil(AppIdentity.name(forBundleIdentifier: "com.apple.dt.xctest.tool"))
    }

    private func metadata(in filename: String) throws -> [String: Any] {
        let packageRoot = URL(filePath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let data = try Data(contentsOf: packageRoot.appending(path: "Sources/Nab/Resources/\(filename)"))
        return try XCTUnwrap(
            PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        )
    }
}
