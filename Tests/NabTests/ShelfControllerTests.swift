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

    func testClickingThePadlockLocksAndUnlocksTheShelf() throws {
        let shelf = try makeParkedShelf()

        clickPadlock(in: shelf.panels[0])
        XCTAssertTrue(shelf.model.isLocked)

        clickPadlock(in: shelf.panels[0])
        XCTAssertFalse(shelf.model.isLocked)
    }

    func testLockedShelfStaysOnScreenUntilItIsUnlocked() async throws {
        let shelf = try makeParkedShelf()
        let panel = shelf.panels[0]
        shelf.model.isLocked = true
        shelf.endDrag()
        shelf.model.clear()

        try await Task.sleep(for: .seconds(1))
        XCTAssertTrue(panel.isVisible)
        XCTAssertEqual(panel.frame, panel.visibleFrame)

        shelf.model.isLocked = false
        try await waitUntil { !panel.isVisible }
        XCTAssertFalse(panel.isVisible)
    }

    func testLockedShelfIsShownAtLaunch() throws {
        let shelf = try makeShelf(isLocked: true)

        XCTAssertEqual(shelf.panels.count, 1)
        XCTAssertTrue(shelf.panels[0].isVisible)
        XCTAssertFalse(shelf.panels[0].isKeyWindow)
        XCTAssertTrue(shelf.model.isLocked)
    }

    func testUnlockedShelfIsHiddenAtLaunch() throws {
        let shelf = try makeShelf(isLocked: false)

        XCTAssertEqual(shelf.panels.count, 1)
        XCTAssertFalse(shelf.panels[0].isVisible)
    }

    func testShowShelfKeepsAnEmptyShelfVisibleUntilTheNextDragEnds() async throws {
        let shelf = try makeShelf()
        let panel = shelf.panels[0]
        let menu = NSHostingMenu(rootView: NabMenu(showShelf: shelf.controller.showUntilNextDrag, showSettings: {}))
        menu.update()
        let index = try XCTUnwrap(menu.items.firstIndex { $0.title == "Show Shelf" })

        menu.performActionForItem(at: index)
        XCTAssertTrue(panel.isVisible)
        XCTAssertFalse(panel.isKeyWindow)
        XCTAssertFalse(shelf.model.isLocked)

        try await Task.sleep(for: .seconds(1))
        XCTAssertTrue(panel.isVisible)
        XCTAssertTrue(shelf.savedLockStates.isEmpty)

        shelf.startDrag()
        XCTAssertTrue(panel.isVisible)
        shelf.endDrag()
        try await waitUntil { !panel.isVisible }
        XCTAssertFalse(panel.isVisible)
    }

    func testShowShelfSurvivesPendingHideAndItemChanges() async throws {
        let shelf = try makeShelf()
        shelf.startDrag()
        shelf.endDrag()

        shelf.controller.showUntilNextDrag()
        shelf.model.add([URL(filePath: "/bin/ls")])
        shelf.model.clear()

        try await Task.sleep(for: .seconds(1))
        XCTAssertTrue(shelf.panels[0].isVisible)
    }

    func testDraggingOutLastItemEndsManualDisplay() async throws {
        let shelf = try makeParkedShelf()
        shelf.endDrag()
        shelf.controller.showUntilNextDrag()

        shelf.content.rootView.onItemDragStarted()
        shelf.model.clear()
        shelf.content.rootView.onItemDragEnded()

        try await waitUntil { !shelf.panels[0].isVisible }
        XCTAssertFalse(shelf.panels[0].isVisible)
    }

    func testShowShelfPreservesLockAfterNextDrag() async throws {
        let shelf = try makeShelf(isLocked: true)
        shelf.controller.showUntilNextDrag()
        shelf.startDrag()
        shelf.endDrag()

        try await Task.sleep(for: .seconds(1))
        XCTAssertTrue(shelf.panels[0].isVisible)
        XCTAssertTrue(shelf.model.isLocked)
        XCTAssertTrue(shelf.savedLockStates.isEmpty)

        shelf.model.isLocked = false
        try await waitUntil { !shelf.panels[0].isVisible }
        XCTAssertFalse(shelf.panels[0].isVisible)
    }

    func testLockChoiceIsSaved() async throws {
        let shelf = try makeParkedShelf()

        shelf.model.isLocked = true
        try await waitUntil { shelf.savedLockStates == [true] }
        shelf.model.isLocked = false
        try await waitUntil { shelf.savedLockStates == [true, false] }

        XCTAssertEqual(shelf.savedLockStates, [true, false])
    }

    func testLockedShelfIsReplacedWhenStrandedAfterItsLastItemWasDraggedOut() throws {
        let shelf = try makeParkedShelf()
        shelf.model.isLocked = true
        shelf.content.rootView.onItemDragStarted()
        shelf.strandCurrentPanel()
        postSpaceChange()

        shelf.model.clear()
        shelf.content.rootView.onItemDragEnded()

        XCTAssertEqual(shelf.panels.count, 2)
        XCTAssertEqual(shelf.panels.last?.isVisible, true)
    }

    @MainActor
    private final class TestShelf {
        var panels: [ShelfPanel] = []
        var content: NSHostingView<ShelfView>!
        var controller: ShelfController!
        var dragMonitor: DragMonitor!
        var savedLockStates: [Bool] = []
        private(set) var isDragging = false
        private var strandedPanels: Set<ObjectIdentifier> = []

        var model: ShelfModel { content.rootView.model }

        func startDrag() {
            isDragging = true
            dragMonitor.poll(at: .zero)
        }

        func endDrag() {
            isDragging = false
            dragMonitor.poll(at: .zero)
        }

        func strandCurrentPanel() {
            guard let panel = panels.last else { return }
            strandedPanels.insert(ObjectIdentifier(panel))
        }

        func isStranded(_ window: NSWindow) -> Bool {
            strandedPanels.contains(ObjectIdentifier(window))
        }
    }

    private func makeParkedShelf() throws -> TestShelf {
        let shelf = try makeShelf()
        shelf.startDrag()
        shelf.content.layoutSubtreeIfNeeded()
        _ = shelf.model.add([FileEntry(url: URL(filePath: "/bin/ls"))])
        return shelf
    }

    private func makeShelf(isLocked: Bool = false) throws -> TestShelf {
        let shelf = TestShelf()
        shelf.dragMonitor = makeDragMonitor(isDragging: { shelf.isDragging })
        shelf.controller = ShelfController(
            materializedFileStore: try makeStore(),
            dragMonitor: shelf.dragMonitor,
            isLocked: isLocked,
            saveIsLocked: { shelf.savedLockStates.append($0) },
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
        return shelf
    }

    private func clickPadlock(in panel: ShelfPanel) {
        let location = NSPoint(x: panel.frame.width - 17, y: panel.frame.height - 13)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard
                let event = NSEvent.mouseEvent(
                    with: type,
                    location: location,
                    modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: panel.windowNumber,
                    context: nil,
                    eventNumber: 0,
                    clickCount: 1,
                    pressure: type == .leftMouseDown ? 1 : 0
                )
            else { return XCTFail("Could not make a mouse event") }
            panel.sendEvent(event)
        }
    }

    private func waitUntil(
        timeout: Duration = .seconds(5),
        _ condition: () -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + timeout
        while !condition(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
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

    private func makeDragMonitor(
        isDragging: @escaping @MainActor () -> Bool = { true }
    ) -> DragMonitor {
        DragMonitor(
            isPrimaryButtonPressed: isDragging,
            isDragSessionActive: isDragging,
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
