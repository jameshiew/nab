import AppKit
import XCTest

@testable import Nab

@MainActor
final class SettingsPanelTests: XCTestCase {
    func testFirstSettingsRequestShowsAndFocusesOneReusablePanel() throws {
        let application = NSApplication.shared
        let delegate = AppDelegate()

        delegate.showSettings()

        let panel = try XCTUnwrap(application.keyWindow as? SettingsPanel)
        defer { panel.close() }
        XCTAssertTrue(panel.isVisible)

        delegate.showSettings()
        XCTAssertIdentical(application.keyWindow, panel)

        panel.close()
        XCTAssertFalse(panel.isVisible)
        delegate.showSettings()
        XCTAssertIdentical(application.keyWindow, panel)
        XCTAssertTrue(panel.isVisible)
    }
}
