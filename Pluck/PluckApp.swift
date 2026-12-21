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
        .windowToolbarStyle(.unified)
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
