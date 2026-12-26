import AppKit
import SwiftUI

struct ShelfDropResultHandler {
    typealias AddResult = (added: Int, duplicates: Int)

    let addEntries: ([FileEntry]) -> AddResult
    let rejectDrop: () -> Void
    let onDropReceived: () -> Void
    let onDropPartiallyFailed: (InboundDropResult) -> Void

    func handle(_ result: InboundDropResult) {
        if result.successfulEntries.isEmpty {
            rejectDrop()
        } else {
            let addResult = addEntries(result.successfulEntries)
            if addResult.added == 0 && addResult.duplicates > 0 {
                rejectDrop()
            }
            onDropReceived()
        }
        if result.partialFailureMessage != nil {
            onDropPartiallyFailed(result)
        }
    }
}

struct ShelfView: View {
    @Bindable var model: ShelfModel
    let exportCoordinator: FileExportCoordinator
    let materializedFileStore: MaterializedFileStore
    var onDropReceived: () -> Void = {}
    var onDropPartiallyFailed: (InboundDropResult) -> Void = { _ in }
    var onPromiseDropStarted: () -> Void = {}
    var onPromiseDropFinished: () -> Void = {}
    var onItemDragStarted: () -> Void = {}
    var onItemDragEnded: () -> Void = {}
    var onHeaderDragEnded: () -> Void = {}

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
        }
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(.white.opacity(0.08), lineWidth: 0.5)
        )
        .background(
            ShelfDropTarget(
                materializedFileStore: materializedFileStore,
                onDrop: handleDrop,
                onPromiseDropStarted: onPromiseDropStarted,
                onPromiseDropFinished: onPromiseDropFinished
            )
        )
    }

    private func handleDrop(_ result: InboundDropResult) {
        DiagnosticsRecorder.shared.record(
            "shelf_drop_result_received",
            details: [
                "failure_count": String(result.failures.count),
                "successful_entry_count": String(result.successfulEntries.count),
            ]
        )
        ShelfDropResultHandler(
            addEntries: {
                let addResult = model.add($0)
                DiagnosticsRecorder.shared.record(
                    "shelf_drop_entries_added",
                    details: [
                        "added_count": String(addResult.added),
                        "duplicate_count": String(addResult.duplicates),
                        "shelf_item_count": String(model.items.count),
                    ]
                )
                return addResult
            },
            rejectDrop: ShelfFeedback.rejectedDrop,
            onDropReceived: onDropReceived,
            onDropPartiallyFailed: onDropPartiallyFailed
        ).handle(result)
        DiagnosticsRecorder.shared.record(
            "shelf_drop_result_handled",
            details: ["shelf_item_count": String(model.items.count)]
        )
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(AppIdentity.name)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .allowsHitTesting(false)
            Spacer()
            if !model.items.isEmpty {
                Button(action: { model.clear() }) {
                    Image(systemName: "trash")
                        .font(.system(size: 10))
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Clear all")
            }
            lockButton
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(WindowDragHandle(onDragEnded: onHeaderDragEnded))
    }

    private var lockButton: some View {
        Button(action: { model.isLocked.toggle() }) {
            Image(systemName: model.isLocked ? "lock.fill" : "lock.open")
                .font(.system(size: 10))
                .frame(width: 14)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(model.isLocked ? .primary : .secondary)
        .help(model.isLocked ? "Unlock to hide the shelf when it is empty" : "Lock to keep the shelf on screen")
        .accessibilityLabel(model.isLocked ? "Unlock shelf" : "Lock shelf")
    }

    @ViewBuilder
    private var content: some View {
        if model.items.isEmpty {
            emptyState
        } else {
            itemGrid
        }
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: "tray")
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(.tertiary)
            Text("Drop files here")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }

    private var itemGrid: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                ForEach(model.items) { item in
                    ShelfIcon(
                        item: item,
                        model: model,
                        exportCoordinator: exportCoordinator,
                        onDragStarted: onItemDragStarted,
                        onDragEnded: onItemDragEnded
                    )
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
        }
    }
}
