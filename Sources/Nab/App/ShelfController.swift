import AppKit
import Observation
import SwiftUI

@MainActor
final class ShelfController {
    private let materializedFileStore: MaterializedFileStore
    private let model: ShelfModel
    private let dragMonitor: DragMonitor
    private let saveIsLocked: @MainActor (Bool) -> Void
    private let panelFactory: @MainActor (NSView) -> ShelfPanel

    init(
        materializedFileStore: MaterializedFileStore = .shared,
        dragMonitor: DragMonitor = DragMonitor(),
        isLocked: Bool = ShelfPreferences.isLocked,
        saveIsLocked: @escaping @MainActor (Bool) -> Void = { ShelfPreferences.isLocked = $0 },
        makePanel: @escaping @MainActor (NSView) -> ShelfPanel = { ShelfPanel(content: $0) }
    ) {
        self.materializedFileStore = materializedFileStore
        self.dragMonitor = dragMonitor
        self.saveIsLocked = saveIsLocked
        panelFactory = makePanel
        model = ShelfModel(materializedFileStore: materializedFileStore)
        model.isLocked = isLocked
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
    private var keepVisibleUntilNextDrag = false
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
        if model.isLocked {
            presentPanel(at: NSEvent.mouseLocation)
        }
        observeItems()
        observeLock()
    }

    func stop() {
        cancelHide()
        dragMonitor.stop()
        model.clear()
        materializedFileStore.waitForPendingOperations()
    }

    func showUntilNextDrag() {
        keepVisibleUntilNextDrag = true
        cancelHide()
        presentPanel(at: NSEvent.mouseLocation)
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

    private func observeLock() {
        withObservationTracking {
            _ = model.isLocked
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.observeLock()
                self.saveIsLocked(self.model.isLocked)
                DiagnosticsRecorder.shared.record(
                    "shelf_lock_changed",
                    details: ["is_locked": String(self.model.isLocked)]
                )
                self.updateHideSchedule()
            }
        }
    }

    /// Whether the shelf stays on screen when no drag is in progress.
    private var staysVisibleWhenIdle: Bool {
        keepVisibleUntilNextDrag || model.isLocked || !model.items.isEmpty
    }

    private func makePanel() -> ShelfPanel {
        let panel = panelFactory(content)
        panel.onStranded = { [weak self] in self?.recoverStrandedPanel() }
        panel.updateHeight(forItemCount: model.items.count)
        return panel
    }

    private func onDragStarted() {
        keepVisibleUntilNextDrag = false
        inDrag = true
        cancelHide()
        let point = NSEvent.mouseLocation
        presentPanel(at: point)
        cursorInsideShelf = panel.visibleFrame.contains(point)
    }

    private func presentPanel(at point: NSPoint) {
        if !panel.slideIn(at: point) {
            replacePanel()
            panel.slideIn(at: point)
        }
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
        keepVisibleUntilNextDrag = false
        isDraggingItem = true
    }

    private func itemDragEnded() {
        isDraggingItem = false
        dragMonitor.endDrag()
        if staysVisibleWhenIdle {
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
        if !inDrag && pendingPromiseDropCount == 0 && !staysVisibleWhenIdle {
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
            if !self.staysVisibleWhenIdle {
                self.panel.slideOut()
            }
        }
    }

    private func cancelHide() {
        hideTask?.cancel()
        hideTask = nil
    }
}
