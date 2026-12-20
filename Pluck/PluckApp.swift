import SwiftUI
import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let manager: AudioEngineManager?
    let updateController: UpdateController?

    private static var isTesting: Bool {
        NSClassFromString("XCTestCase") != nil ||
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    override init() {
        let manager = Self.isTesting ? nil : AudioEngineManager(autoActivate: false)
        self.manager = manager
        self.updateController = Self.isTesting ? nil : UpdateController(audioManager: manager)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    func applicationDidResignActive(_ notification: Notification) {
        manager?.savePluginState()
    }

    func applicationWillTerminate(_ notification: Notification) {
        manager?.stopEngineSynchronouslyForTermination()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
    }
}

private struct PluginMenuContent: View {
    @ObservedObject var manager: AudioEngineManager

    var body: some View {
        Button {
            manager.selectPlugin(.helixNative)
        } label: {
            Text(manager.selectedPlugin == .helixNative && manager.hasAnySupportedPlugin ? "✓ Helix Native" : "Helix Native")
        }
        .keyboardShortcut("1", modifiers: [.command])
        .disabled(!manager.availablePlugins.contains(.helixNative) || manager.isBusy)

        Button {
            manager.selectPlugin(.helixStadiumNative)
        } label: {
            Text(manager.selectedPlugin == .helixStadiumNative && manager.hasAnySupportedPlugin ? "✓ Helix Stadium Native" : "Helix Stadium Native")
        }
        .keyboardShortcut("2", modifiers: [.command])
        .disabled(!manager.availablePlugins.contains(.helixStadiumNative) || manager.isBusy)

        Divider()

        Button("Rescan Plugins") {
            manager.rescanPlugins()
        }
        .disabled(manager.isBusy)
    }
}

private struct CheckForUpdatesButton: View {
    @ObservedObject var updateController: UpdateController

    var body: some View {
        Button("Check for Updates…") {
            updateController.checkForUpdates()
        }
        .disabled(!updateController.canCheckForUpdates)
    }
}

@main
struct PluckApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        WindowGroup {
            if let manager = appDelegate.manager {
                ContentView(manager: manager)
            } else {
                EmptyView()
            }
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unifiedCompact(showsTitle: false))
        .commands {
            CommandGroup(after: .appInfo) {
                if let updateController = appDelegate.updateController {
                    CheckForUpdatesButton(updateController: updateController)
                }
            }
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Plugin") {
                if let manager = appDelegate.manager {
                    PluginMenuContent(manager: manager)
                }
            }
            CommandGroup(before: .sidebar) {
                SidebarToggleMenuItem()
            }
            // Engine shortcuts live here rather than on the sidebar's buttons so they keep
            // working while the sidebar is collapsed.
            CommandMenu("Engine") {
                if let manager = appDelegate.manager {
                    EngineMenuItems(manager: manager)
                }
            }
            CommandGroup(after: .help) {
                Button("Copy Audio Diagnostics") {
                    if let report = appDelegate.manager?.buildDiagnosticsReport() {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(report, forType: .string)
                    }
                }
            }
        }
    }
}

/// View menu item that shows or hides the main window's sidebar (⌃⌘S).
struct SidebarToggleMenuItem: View {
    @AppStorage(ContentView.sidebarCollapsedKey) private var isSidebarCollapsed = false

    var body: some View {
        Button(isSidebarCollapsed ? "Show Sidebar" : "Hide Sidebar") {
            isSidebarCollapsed.toggle()
        }
        .keyboardShortcut("s", modifiers: [.control, .command])
    }
}

/// Engine menu items: start/stop (⌃Space) and panic (⌘.). They are menu commands so the
/// shortcuts work regardless of what is visible in the window.
struct EngineMenuItems: View {
    @ObservedObject var manager: AudioEngineManager

    var body: some View {
        Button(manager.isRunning ? "Stop Engine" : "Start Engine") {
            if manager.isRunning {
                manager.stopEngine()
            } else {
                manager.startEngine()
            }
        }
        .keyboardShortcut(.space, modifiers: [.control])
        .disabled(manager.isBusy || !manager.hasAnySupportedPlugin)

        Divider()

        Button("Panic (Mute All)") {
            manager.stopEngine()
        }
        .keyboardShortcut(".", modifiers: [.command])
    }
}
