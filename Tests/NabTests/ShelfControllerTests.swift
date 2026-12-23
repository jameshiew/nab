import AppKit
import SwiftUI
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
            makePanel: { content in
                let isStuck = panels.isEmpty
                let panel = ShelfPanel(content: content, isOnActiveSpace: { _ in !isStuck })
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
            makePanel: { content in
                let panel = ShelfPanel(content: content, isOnActiveSpace: { _ in true })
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

    func testSpaceChangeMovesParkedItemsToAPanelOnTheActiveSpace() throws {
        let shelf = try makeParkedShelf()
        let dropView = try XCTUnwrap(descendant(of: shelf.content, as: ShelfDropTarget.DropView.self))
        let frame = shelf.panels[0].visibleFrame

        shelf.strandCurrentPanel()
        postSpaceChange()

        XCTAssertEqual(shelf.panels.count, 2)
        XCTAssertFalse(shelf.panels[0].isVisible)
        XCTAssertTrue(shelf.panels[1].isVisible)
        XCTAssertFalse(shelf.panels[1].isKeyWindow)
        XCTAssertEqual(shelf.panels[1].frame, frame)
        XCTAssertIdentical(dropView.window, shelf.panels[1])
        XCTAssertEqual(shelf.content.rootView.model.items.count, 1)
    }

    func testShelfCanBeStrandedAndRecoveredRepeatedly() throws {
        let shelf = try makeParkedShelf()

        for expectedCount in 2...4 {
            shelf.strandCurrentPanel()
            postSpaceChange()
            postSpaceChange()

            XCTAssertEqual(shelf.panels.count, expectedCount)
            XCTAssertEqual(shelf.panels.filter(\.isVisible).count, 1)
            XCTAssertTrue(shelf.panels[expectedCount - 1].isVisible)
        }
    }

    func testStrandedShelfIsKeptUntilItsItemDragEnds() throws {
        let shelf = try makeParkedShelf()
        shelf.content.rootView.onItemDragStarted()

        shelf.strandCurrentPanel()
        postSpaceChange()
        XCTAssertEqual(shelf.panels.count, 1)

        shelf.content.rootView.onItemDragEnded()
        XCTAssertEqual(shelf.panels.count, 2)
        XCTAssertTrue(shelf.panels[1].isVisible)
    }

    func testStrandedShelfIsNotReplacedWhenItsLastItemWasDraggedOut() throws {
        let shelf = try makeParkedShelf()
        shelf.content.rootView.onItemDragStarted()
        shelf.strandCurrentPanel()
        postSpaceChange()

        shelf.content.rootView.model.clear()
        shelf.content.rootView.onItemDragEnded()

        XCTAssertEqual(shelf.panels.count, 1)
    }

    func testDropFailureAlertFollowsTheShelfToItsNewPanel() async throws {
        let shelf = try makeParkedShelf()
        shelf.content.rootView.onDropPartiallyFailed(
            InboundDropResult(
                successfulEntries: [FileEntry(url: URL(filePath: "/tmp/kept"))],
                failures: [InboundDropFailure(errorDescription: "failed")]
            )
        )
        XCTAssertNotNil(shelf.panels[0].attachedSheet)

        shelf.strandCurrentPanel()
        postSpaceChange()
        try await Task.sleep(for: .milliseconds(500))

        XCTAssertNil(shelf.panels[0].attachedSheet)
        let sheet = try XCTUnwrap(shelf.panels[1].attachedSheet)
        shelf.panels[1].endSheet(sheet)
    }

    @MainActor
    private final class ParkedShelf {
        var panels: [ShelfPanel] = []
        var content: NSHostingView<ShelfView>!
        var controller: ShelfController!
        private var strandedPanels: Set<ObjectIdentifier> = []

        func strandCurrentPanel() {
            guard let panel = panels.last else { return }
            strandedPanels.insert(ObjectIdentifier(panel))
        }

        func isStranded(_ window: NSWindow) -> Bool {
            strandedPanels.contains(ObjectIdentifier(window))
        }
    }

    private func makeParkedShelf() throws -> ParkedShelf {
        let shelf = ParkedShelf()
        let monitor = makeDragMonitor()
        shelf.controller = ShelfController(
            materializedFileStore: try makeStore(),
            dragMonitor: monitor,
            makePanel: { content in
                shelf.content = content as? NSHostingView<ShelfView>
                let panel = ShelfPanel(content: content, isOnActiveSpace: { !shelf.isStranded($0) })
                shelf.panels.append(panel)
                return panel
            }
        )
        shelf.controller.start()
        addTeardownBlock { @MainActor in
            shelf.controller.stop()
            shelf.panels.forEach { $0.close() }
        }
        monitor.poll(at: .zero)
        shelf.content.layoutSubtreeIfNeeded()
        _ = shelf.content.rootView.model.add([FileEntry(url: URL(filePath: "/bin/ls"))])
        return shelf
    }

    private func descendant<View: NSView>(of view: NSView, as type: View.Type) -> View? {
        if let match = view as? View { return match }
        return view.subviews.lazy.compactMap { self.descendant(of: $0, as: type) }.first
    }

    private func postSpaceChange() {
        NSWorkspace.shared.notificationCenter.post(
            name: NSWorkspace.activeSpaceDidChangeNotification,
            object: NSWorkspace.shared
        )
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
