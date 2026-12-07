import AppKit
import XCTest

@testable import Nab

@MainActor
final class ShelfControllerTests: XCTestCase {
    func testDragReplacesShelfStuckOffTheActiveSpace() throws {
        let monitor = makeDragMonitor()
        var panels: [ShelfPanel] = []
        let controller = ShelfController(
            materializedFileStore: try makeStore(),
            dragMonitor: monitor,
            makePanel: { view in
                let isStuck = panels.isEmpty
                let panel = ShelfPanel(rootView: view, isOnActiveSpace: { _ in !isStuck })
                panels.append(panel)
                return panel
            }
        )
        controller.start()
        defer {
            controller.stop()
            panels.forEach { $0.close() }
        }

        monitor.poll(at: .zero)

        XCTAssertEqual(panels.count, 2)
        let replacement = try XCTUnwrap(panels.dropFirst().first)
        XCTAssertFalse(panels[0].isVisible)
        XCTAssertTrue(replacement.isVisible)
        XCTAssertFalse(replacement.isKeyWindow)
    }

    func testDragKeepsShelfThatReachesTheActiveSpace() throws {
        let monitor = makeDragMonitor()
        var panels: [ShelfPanel] = []
        let controller = ShelfController(
            materializedFileStore: try makeStore(),
            dragMonitor: monitor,
            makePanel: { view in
                let panel = ShelfPanel(rootView: view, isOnActiveSpace: { _ in true })
                panels.append(panel)
                return panel
            }
        )
        controller.start()
        defer {
            controller.stop()
            panels.forEach { $0.close() }
        }

        monitor.poll(at: .zero)

        XCTAssertEqual(panels.count, 1)
        XCTAssertTrue(panels[0].isVisible)
    }

    private func makeDragMonitor() -> DragMonitor {
        DragMonitor(
            isPrimaryButtonPressed: { true },
            isDragSessionActive: { true },
            beginActivity: { NSObject() },
            endActivity: { _ in },
            recordDiagnostic: { _, _ in }
        )
    }

    private func makeStore() throws -> MaterializedFileStore {
        let applicationSupportURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: applicationSupportURL,
            withIntermediateDirectories: true
        )
        addTeardownBlock {
            try? FileManager.default.removeItem(at: applicationSupportURL)
        }
        return MaterializedFileStore(
            applicationSupportURL: applicationSupportURL,
            trashItem: { url in try FileManager.default.removeItem(at: url) }
        )
    }
}
