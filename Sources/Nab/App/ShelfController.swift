import AppKit
import Observation
import SwiftUI

@MainActor
final class ShelfController {
    private let materializedFileStore: MaterializedFileStore
    private let model: ShelfModel
    private let dragMonitor: DragMonitor
    private let panelFactory: @MainActor (NSView) -> ShelfPanel

    init(
        materializedFileStore: MaterializedFileStore = .shared,
        dragMonitor: DragMonitor = DragMonitor(),
        makePanel: @escaping @MainActor (NSView) -> ShelfPanel = { ShelfPanel(content: $0) }
    ) {
        self.materializedFileStore = materializedFileStore
        self.dragMonitor = dragMonitor
        panelFactory = makePanel
        model = ShelfModel(materializedFileStore: materializedFileStore)
    }

    private lazy var exportCoordinator = FileExportCoordinator(
        materializedFileStore: materializedFileStore,
        onItemsExported: { [weak self] itemIDs in
            self?.model.remove(ids: itemIDs)
        }
    )
    /// Outlives any one panel, so replacing the panel keeps drops and drags that
    /// are still in progress.
    private lazy var content = NSHostingView(
        rootView: ShelfView(
            model: model,
            exportCoordinator: exportCoordinator,
            materializedFileStore: materializedFileStore,
            onDropReceived: { [weak self] in self?.handleDrop() },
            onDropPartiallyFailed: { [weak self] in self?.presentPartialDropFailure($0) },
            onPromiseDropStarted: { [weak self] in self?.promiseDropStarted() },
            onPromiseDropFinished: { [weak self] in self?.promiseDropFinished() },
            onItemDragStarted: { [weak self] in self?.itemDragStarted() },
            onItemDragEnded: { [weak self] in self?.itemDragEnded() },
            onHeaderDragEnded: { [weak self] in self?.panel.userDidFinishDragging() }
        )
    )
    private lazy var panel = makePanel()
    private var hideTask: Task<Void, Never>?
    private var inDrag = false
    private var isDraggingItem = false
    private var pendingPromiseDropCount = 0
    private var cursorInsideShelf = false
    private var pendingDropFailureMessages: [String] = []
    private var presentedDropFailureMessage: String?

    private static let emptyHideDelay: Duration = .milliseconds(400)

    func start() {
        materializedFileStore.trashAbandonedMaterializations()
        dragMonitor.dragStarted = { [weak self] in self?.onDragStarted() }
        dragMonitor.dragEnded = { [weak self] in self?.onDragEnded() }
        dragMonitor.dragMoved = { [weak self] point in self?.onDragMoved(at: point) }
        dragMonitor.start()
        _ = panel
        observeItems()
    }

    func stop() {
        cancelHide()
        dragMonitor.stop()
        model.clear()
        materializedFileStore.waitForPendingOperations()
    }

    private func observeItems() {
        withObservationTracking {
            _ = model.items
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.observeItems()
                self.panel.updateHeight(forItemCount: self.model.items.count)
                self.updateHideSchedule()
            }
        }
    }

    private func makePanel() -> ShelfPanel {
        let panel = panelFactory(content)
        panel.onStranded = { [weak self] in self?.recoverStrandedPanel() }
        panel.updateHeight(forItemCount: model.items.count)
        return panel
    }

    private func onDragStarted() {
        inDrag = true
        cancelHide()
        let point = NSEvent.mouseLocation
        if !panel.slideIn(at: point) {
            replacePanel()
            panel.slideIn(at: point)
        }
        cursorInsideShelf = panel.visibleFrame.contains(point)
    }

    private func recoverStrandedPanel() {
        // The window under an item drag has to survive until the drag ends.
        guard !isDraggingItem else { return }
        let stranded = replacePanel()
        panel.takeOver(from: stranded)
    }

    @discardableResult
    private func replacePanel() -> ShelfPanel {
        let stranded = panel
        panel = makePanel()
        if let sheet = stranded.attachedSheet {
            if let presentedDropFailureMessage {
                pendingDropFailureMessages.insert(presentedDropFailureMessage, at: 0)
            }
            stranded.endSheet(sheet)
        }
        stranded.retire()
        DiagnosticsRecorder.shared.record("shelf_panel_replaced")
        return stranded
    }

    private func itemDragStarted() {
        isDraggingItem = true
    }

    private func itemDragEnded() {
        isDraggingItem = false
        dragMonitor.endDrag()
        if !model.items.isEmpty {
            panel.reportIfStranded()
        }
    }

    private func onDragEnded() {
        inDrag = false
        updateHideSchedule()
    }

    private func onDragMoved(at point: NSPoint) {
        let inside = panel.visibleFrame.contains(point)
        guard inside != cursorInsideShelf else { return }
        cursorInsideShelf = inside
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    private func handleDrop() {
        cancelHide()
    }

    private func promiseDropStarted() {
        pendingPromiseDropCount += 1
        cancelHide()
    }

    private func promiseDropFinished() {
        pendingPromiseDropCount = max(0, pendingPromiseDropCount - 1)
        updateHideSchedule()
    }

    private func presentPartialDropFailure(_ result: InboundDropResult) {
        guard let message = result.partialFailureMessage else { return }
        pendingDropFailureMessages.append(message)
        presentNextDropFailure()
    }

    private func presentNextDropFailure() {
        guard presentedDropFailureMessage == nil, !pendingDropFailureMessages.isEmpty else { return }
        let message = pendingDropFailureMessages.removeFirst()
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Some Files Couldn’t Be Parked"
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        presentedDropFailureMessage = message
        NSApp.activate()
        alert.beginSheetModal(for: panel) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.presentedDropFailureMessage = nil
                self.presentNextDropFailure()
            }
        }
    }

    private func updateHideSchedule() {
        if !inDrag && pendingPromiseDropCount == 0 && model.items.isEmpty {
            scheduleHide(after: Self.emptyHideDelay)
        } else {
            cancelHide()
        }
    }

    private func scheduleHide(after delay: Duration) {
        cancelHide()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            if self.model.items.isEmpty {
                self.panel.slideOut()
            }
        }
    }

    private func cancelHide() {
        hideTask?.cancel()
        hideTask = nil
    }
}
