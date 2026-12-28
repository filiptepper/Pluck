import SwiftUI
import AppKit
import os

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let logger = Logger(subsystem: "pl.tepper.Pluck", category: "App")
    let manager: AudioEngineManager?
    let updateController: UpdateController?
    let fullScreenController: LaunchFullScreenController?
    let donationPromptController: DonationPromptController?
    let midiPanelController: MIDIPanelController?

    private static var isTesting: Bool {
        NSClassFromString("XCTestCase") != nil ||
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    override init() {
        let manager = Self.isTesting ? nil : AudioEngineManager(autoActivate: false)
        let fullScreenController = Self.isTesting ? nil : LaunchFullScreenController()
        let midiPanelController = Self.isTesting ? nil : MIDIPanelController()
        self.manager = manager
        self.updateController = Self.isTesting ? nil : UpdateController(audioManager: manager)
        self.fullScreenController = fullScreenController
        self.donationPromptController = Self.isTesting ? nil : DonationPromptController(
            isFullScreenTransitionInFlight: { [weak fullScreenController] in
                fullScreenController?.isFullScreenTransitionOrPending ?? false
            }
        )
        self.midiPanelController = midiPanelController
        super.init()
        if let manager {
            midiPanelController?.configure(manager: manager, fullScreenController: fullScreenController)
        }
        manager?.relaunchHandler = { [weak self] in self?.relaunch() ?? false }
    }

    /// Quits and reopens Pluck, so the newly selected plugin loads into a fresh process.
    /// A detached shell waits for this process to exit before reopening the app, so the
    /// two never run at once (and never compete for the audio devices).
    private func relaunch() -> Bool {
        let pid = ProcessInfo.processInfo.processIdentifier
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = [
            "-c",
            "while /bin/kill -0 \(pid) 2>/dev/null; do /bin/sleep 0.05; done; /usr/bin/open \"$0\"",
            Bundle.main.bundleURL.path
        ]
        do {
            try task.run()
        } catch {
            logger.error("Could not schedule relaunch: \(error.localizedDescription, privacy: .public)")
            return false
        }
        NSApp.terminate(nil)
        return true
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
        donationPromptController?.recordAppLaunch()
    }

    func applicationDidResignActive(_ notification: Notification) {
        manager?.savePluginState()
    }

    func applicationWillTerminate(_ notification: Notification) {
        donationPromptController?.cancelPendingPresentation()
        midiPanelController?.close()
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
        .keyboardShortcut(KeyEquivalent(SupportedPlugin.helixNative.menuShortcutKey), modifiers: [.command])
        .disabled(!manager.availablePlugins.contains(.helixNative) || manager.isBusy)

        Button {
            manager.selectPlugin(.helixStadiumNative)
        } label: {
            Text(manager.selectedPlugin == .helixStadiumNative && manager.hasAnySupportedPlugin ? "✓ Helix Stadium Native" : "Helix Stadium Native")
        }
        .keyboardShortcut(KeyEquivalent(SupportedPlugin.helixStadiumNative.menuShortcutKey), modifiers: [.command])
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
                ContentView(
                    manager: manager,
                    fullScreenController: appDelegate.fullScreenController,
                    donationPromptController: appDelegate.donationPromptController,
                    midiPanelController: appDelegate.midiPanelController
                )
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
                Button("Donate…") {
                    if let controller = appDelegate.donationPromptController {
                        controller.openDonationPage()
                    } else {
                        NSWorkspace.shared.open(DonationSupport.donateURL)
                    }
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
                    EngineMenuItems(manager: manager, midiPanelController: appDelegate.midiPanelController)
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

        Settings {
            if let manager = appDelegate.manager {
                SettingsView(manager: manager)
            }
        }
    }
}

/// View menu item that shows or hides the main window's sidebar (⌘B).
struct SidebarToggleMenuItem: View {
    @AppStorage(ContentView.sidebarCollapsedKey) private var isSidebarCollapsed = false

    var body: some View {
        Button(isSidebarCollapsed ? "Show Sidebar" : "Hide Sidebar") {
            isSidebarCollapsed.toggle()
        }
        .keyboardShortcut("b", modifiers: [.command])
    }
}

/// Engine menu items: start/stop (⌃Space), output gain, MIDI panel (⇧⌘M), and panic (⌘.).
/// They are menu commands so the shortcuts work regardless of what is visible in the window.
struct EngineMenuItems: View {
    @ObservedObject var manager: AudioEngineManager
    var midiPanelController: MIDIPanelController? = nil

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

        InputGainMenuItems(gainModel: manager.inputGainModel)

        Divider()

        OutputGainMenuItems(gainModel: manager.outputGainModel)

        Divider()

        Button("MIDI…") {
            midiPanelController?.toggle()
        }
        .keyboardShortcut("m", modifiers: [.command, .shift])

        Button("Bluetooth MIDI…") {
            manager.midiManager.showBluetoothMIDIWindow()
        }

        Divider()

        Button("Panic (Stop Engine)") {
            manager.stopEngine()
        }
        .keyboardShortcut(".", modifiers: [.command])
    }
}

/// Shared menu items group for Input and Output gain controls.
private struct GainMenuItemsGroup: View {
    let channelName: String
    let isMuted: Bool
    let canIncrease: Bool
    let canDecrease: Bool
    let isUnity: Bool
    let increaseShortcutModifiers: EventModifiers
    let onToggleMute: () -> Void
    let onIncrease: () -> Void
    let onDecrease: () -> Void
    let onReset: () -> Void

    var body: some View {
        Button(isMuted ? "Unmute \(channelName)" : "Mute \(channelName)", action: onToggleMute)

        Button("Increase \(channelName) Gain", action: onIncrease)
            .keyboardShortcut(.upArrow, modifiers: increaseShortcutModifiers)
            .disabled(!canIncrease)

        Button("Decrease \(channelName) Gain", action: onDecrease)
            .keyboardShortcut(.downArrow, modifiers: increaseShortcutModifiers)
            .disabled(!canDecrease)

        Button("Reset \(channelName) Gain (0 dB)", action: onReset)
            .keyboardShortcut("0", modifiers: increaseShortcutModifiers)
            .disabled(isUnity)
    }
}

/// Isolated Engine menu items observing `InputGainModel` so gain drags don't invalidate `EngineMenuItems`.
private struct InputGainMenuItems: View {
    @ObservedObject var gainModel: InputGainModel

    var body: some View {
        GainMenuItemsGroup(
            channelName: "Input",
            isMuted: gainModel.isMuted,
            canIncrease: gainModel.canIncrease,
            canDecrease: gainModel.canDecrease,
            isUnity: InputGain.isUnity(gainModel.gainDB),
            increaseShortcutModifiers: [.shift, .option, .command],
            onToggleMute: { gainModel.toggleMute() },
            onIncrease: { gainModel.increase() },
            onDecrease: { gainModel.decrease() },
            onReset: { gainModel.reset() }
        )
    }
}

/// Isolated Engine menu items observing `OutputGainModel` so gain drags don't invalidate `EngineMenuItems`.
private struct OutputGainMenuItems: View {
    @ObservedObject var gainModel: OutputGainModel

    var body: some View {
        GainMenuItemsGroup(
            channelName: "Output",
            isMuted: gainModel.isMuted,
            canIncrease: gainModel.canIncrease,
            canDecrease: gainModel.canDecrease,
            isUnity: OutputGain.isUnity(gainModel.gainDB),
            increaseShortcutModifiers: [.option, .command],
            onToggleMute: { gainModel.toggleMute() },
            onIncrease: { gainModel.increase() },
            onDecrease: { gainModel.decrease() },
            onReset: { gainModel.reset() }
        )
    }
}
