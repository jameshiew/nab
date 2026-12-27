import AppKit
import ServiceManagement
import SwiftUI

@main
struct NabApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra(AppIdentity.name, systemImage: "tray") {
            NabMenu(showShelf: appDelegate.showShelf, showSettings: appDelegate.showSettings)
        }
    }
}

struct NabMenu: View {
    let showShelf: () -> Void
    let showSettings: () -> Void

    var body: some View {
        Button("Show Shelf", action: showShelf)
        Divider()
        Button("Settings...", action: showSettings)
            .keyboardShortcut(",")
        Divider()
        Button("About \(AppIdentity.name)", action: showAbout)
        Button("Reveal Diagnostics in Finder") {
            DiagnosticsRecorder.shared.revealInFinder()
        }
        Divider()
        Button("Quit \(AppIdentity.name)") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private func showAbout() {
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(nil)
    }
}

final class SettingsPanel: NSPanel {
    convenience init() {
        self.init(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 260),
            styleMask: [.titled, .closable, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        title = "\(AppIdentity.name) Settings"
        contentView = NSHostingView(rootView: SettingsView())
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .canJoinAllApplications]
        center()
    }
}

private struct SettingsView: View {
    @Environment(\.appearsActive) private var appearsActive

    @State private var loginItemState = LoginItemService.state
    @State private var errorMessage: String?

    var body: some View {
        Form {
            Toggle("Start at login", isOn: startAtLoginBinding)
                .disabled(!loginItemState.isAvailable)

            switch loginItemState {
            case .requiresApproval:
                VStack(alignment: .leading, spacing: 8) {
                    Text(
                        "Nab needs your approval in System Settings before it can start "
                            + "automatically."
                    )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                    Button("Open Login Items Settings") {
                        LoginItemService.openSystemSettings()
                    }
                }
            case .unavailable:
                Text("Start at login is unavailable for this copy of Nab.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            case .disabled, .enabled:
                EmptyView()
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .padding(20)
        .onChange(of: appearsActive, initial: true) { _, active in
            guard active else { return }
            refreshStartAtLogin()
        }
    }

    private var startAtLoginBinding: Binding<Bool> {
        Binding {
            loginItemState.isOn
        } set: { isEnabled in
            setStartAtLogin(isEnabled)
        }
    }

    private func setStartAtLogin(_ isEnabled: Bool) {
        errorMessage = nil

        do {
            try LoginItemService.setEnabled(isEnabled)
            refreshStartAtLogin()
        } catch {
            refreshStartAtLogin()
            errorMessage = error.localizedDescription
        }
    }

    private func refreshStartAtLogin() {
        loginItemState = LoginItemService.state
    }
}

enum LoginItemState: Equatable {
    case disabled
    case enabled
    case requiresApproval
    case unavailable

    init(_ status: SMAppService.Status) {
        switch status {
        case .notRegistered, .notFound:
            self = .disabled
        case .enabled:
            self = .enabled
        case .requiresApproval:
            self = .requiresApproval
        @unknown default:
            self = .unavailable
        }
    }

    var isOn: Bool {
        self == .enabled || self == .requiresApproval
    }

    var isAvailable: Bool {
        self != .unavailable
    }
}

private enum LoginItemService {
    static var state: LoginItemState {
        LoginItemState(SMAppService.mainApp.status)
    }

    static func setEnabled(_ isEnabled: Bool) throws {
        if isEnabled {
            guard state == .disabled else { return }
            try SMAppService.mainApp.register()
        } else {
            guard state == .enabled || state == .requiresApproval else { return }
            try SMAppService.mainApp.unregister()
        }
    }

    static func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
