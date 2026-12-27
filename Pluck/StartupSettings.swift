import AppKit
import SwiftUI

/// `UserDefaults` keys for startup preferences and one-shot relaunch coordination.
public enum StartupPreferenceKeys {
    public static let openInFullScreen = "pluck.openInFullScreen"
    public static let autoStartEngine = "pluck.autoStartEngine"
    public static let autoReconnectAudio = "pluck.autoReconnectAudio"
    public static let suppressAutoStartOnNextLaunch = "pluck.suppressAutoStartOnNextLaunch"

    public static func isAutoReconnectEnabled(in defaults: UserDefaults) -> Bool {
        guard let stored = defaults.object(forKey: autoReconnectAudio) as? Bool else {
            return true
        }
        return stored
    }
}

/// Enters native macOS full screen at most once on launch when enabled, and coordinates
/// the MIDI-controllable Full-Screen Helix View toggle (native Full Screen + auto-hidden sidebar).
@MainActor
public final class LaunchFullScreenController: ObservableObject {
    @Published public private(set) var isWindowFullScreen: Bool = false

    /// Called after native macOS full screen exits so `ContentView` can restore the sidebar state.
    public var onFullScreenExited: (@MainActor () -> Void)? = nil

    private let userDefaults: UserDefaults
    private var didAttempt = false
    private var isTransitioning = false
    private var isPendingToggle = false
    private var transitionGeneration = 0
    private var savedSidebarCollapsedBeforeFullScreenHelix: Bool? = nil
    private weak var observedWindow: NSWindow?
    private var observers: [NotificationObserverToken] = []

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
    }

    public var isEnabled: Bool {
        userDefaults.bool(forKey: StartupPreferenceKeys.openInFullScreen)
    }

    public var isFullScreenTransitionOrPending: Bool {
        isPendingToggle || isTransitioning
    }

    public func shouldEnterFullScreen(isAlreadyFullScreen: Bool, isEnteringFullScreen: Bool) -> Bool {
        guard !didAttempt else { return false }
        didAttempt = true
        return isEnabled && !isAlreadyFullScreen && !isEnteringFullScreen
    }

    /// Toggles Full-Screen Helix View (native macOS Full Screen + collapsed sidebar together),
    /// remembering the prior sidebar state and restoring it on exit.
    public func toggleFullScreenHelix(
        isSidebarCollapsed: Bool,
        setSidebarCollapsed: (Bool) -> Void,
        triggerNativeFullScreenToggle: (() -> Void)? = nil
    ) {
        let shouldEnter = !(isWindowFullScreen && isSidebarCollapsed)
        setFullScreenHelix(
            shouldEnter,
            isSidebarCollapsed: isSidebarCollapsed,
            setSidebarCollapsed: setSidebarCollapsed,
            triggerNativeFullScreenToggle: triggerNativeFullScreenToggle
        )
    }

    /// Explicitly enters or exits Full-Screen Helix View (used by MIDI Toggle and Follow/Hold modes).
    public func setFullScreenHelix(
        _ enabled: Bool,
        isSidebarCollapsed: Bool,
        setSidebarCollapsed: (Bool) -> Void,
        triggerNativeFullScreenToggle: (() -> Void)? = nil
    ) {
        let toggleFullScreen = triggerNativeFullScreenToggle ?? { [weak self] in
            self?.toggleObservedWindowFullScreen()
        }

        if enabled {
            if isWindowFullScreen && isSidebarCollapsed {
                return
            }
            if savedSidebarCollapsedBeforeFullScreenHelix == nil {
                savedSidebarCollapsedBeforeFullScreenHelix = isSidebarCollapsed
            }
            if !isSidebarCollapsed {
                setSidebarCollapsed(true)
            }
            if !isWindowFullScreen {
                toggleFullScreen()
            }
        } else {
            let hadSaved = savedSidebarCollapsedBeforeFullScreenHelix != nil
            guard isWindowFullScreen || hadSaved else { return }
            let restoreCollapsed = savedSidebarCollapsedBeforeFullScreenHelix ?? false
            savedSidebarCollapsedBeforeFullScreenHelix = nil
            if isWindowFullScreen {
                toggleFullScreen()
            }
            setSidebarCollapsed(restoreCollapsed)
        }
    }

    /// Restores the sidebar state if the user exits native Full Screen manually (e.g., green button or Esc).
    public func handleManualFullScreenExit(setSidebarCollapsed: (Bool) -> Void) {
        guard let saved = savedSidebarCollapsedBeforeFullScreenHelix else { return }
        savedSidebarCollapsedBeforeFullScreenHelix = nil
        setSidebarCollapsed(saved)
    }

    /// Updates tracked full-screen state (used by window notifications and unit tests).
    func setWindowFullScreenStateForTesting(_ fullScreen: Bool) {
        isWindowFullScreen = fullScreen
    }

    public func attachIfNeeded(to window: NSWindow) {
        if observedWindow !== window {
            observedWindow = window
            let fullScreen = window.styleMask.contains(.fullScreen)
            if isWindowFullScreen != fullScreen {
                Task { @MainActor [weak self] in
                    self?.isWindowFullScreen = fullScreen
                }
            }
            registerObservers(for: window)
        }

        guard !didAttempt else { return }
        guard isEnabled else {
            didAttempt = true
            return
        }

        isPendingToggle = true
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self = self else { return }
            self.isPendingToggle = false
            guard let window = window else { return }
            guard self.shouldEnterFullScreen(
                isAlreadyFullScreen: window.styleMask.contains(.fullScreen),
                isEnteringFullScreen: self.isTransitioning
            ) else {
                return
            }

            if !window.collectionBehavior.contains(.fullScreenPrimary) {
                window.collectionBehavior.insert(.fullScreenPrimary)
            }
            if #available(macOS 14.0, *) {
                NSApp.activate()
            } else {
                NSApp.activate(ignoringOtherApps: true)
            }
            window.makeKeyAndOrderFront(nil)
            window.toggleFullScreen(nil)
        }
    }

    private func registerObservers(for window: NSWindow) {
        observers.removeAll()
        let center = NotificationCenter.default

        let enterStart = center.addObserver(
            forName: NSWindow.willEnterFullScreenNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.beginTransition()
            }
        }
        let enterEnd = center.addObserver(
            forName: NSWindow.didEnterFullScreenNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.endTransition(isFullScreen: true)
            }
        }
        let exitStart = center.addObserver(
            forName: NSWindow.willExitFullScreenNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.beginTransition()
            }
        }
        let exitEnd = center.addObserver(
            forName: NSWindow.didExitFullScreenNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.endTransition(isFullScreen: false)
            }
        }

        observers = [
            NotificationObserverToken(enterStart),
            NotificationObserverToken(enterEnd),
            NotificationObserverToken(exitStart),
            NotificationObserverToken(exitEnd)
        ]
    }

    private func toggleObservedWindowFullScreen() {
        guard !isTransitioning else { return }
        guard let window = observedWindow ?? NSApp.mainWindow else { return }
        if !window.collectionBehavior.contains(.fullScreenPrimary) {
            window.collectionBehavior.insert(.fullScreenPrimary)
        }
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        window.makeKeyAndOrderFront(nil)
        window.toggleFullScreen(nil)
    }

    private func beginTransition() {
        transitionGeneration += 1
        let generation = transitionGeneration
        isTransitioning = true
        // AppKit only reports failed full-screen entry via NSWindowDelegate; clear if no end notification arrives.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
            guard let self = self, self.transitionGeneration == generation else { return }
            self.isTransitioning = false
        }
    }

    private func endTransition(isFullScreen: Bool) {
        transitionGeneration += 1
        isTransitioning = false
        isWindowFullScreen = isFullScreen
        if !isFullScreen {
            onFullScreenExited?()
        }
    }
}

/// Zero-size bridge attached to the main window so `LaunchFullScreenController` can enter full screen on launch.
struct LaunchFullScreenAccessor: NSViewRepresentable {
    let controller: LaunchFullScreenController

    func makeNSView(context: Context) -> WindowObserverView {
        let view = WindowObserverView(frame: .zero)
        view.isHidden = true
        view.onWindowAttached = { [controller] window in
            controller.attachIfNeeded(to: window)
        }
        return view
    }

    func updateNSView(_ nsView: WindowObserverView, context: Context) {
        nsView.onWindowAttached = { [controller] window in
            controller.attachIfNeeded(to: window)
        }
        if let window = nsView.window {
            controller.attachIfNeeded(to: window)
        }
    }

    @MainActor
    final class WindowObserverView: NSView {
        var onWindowAttached: ((NSWindow) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window {
                onWindowAttached?(window)
            }
        }
    }
}

/// Standard macOS Settings window (`Pluck → Settings…`, `⌘,`).
struct SettingsView: View {
    @ObservedObject var manager: AudioEngineManager
    @AppStorage(StartupPreferenceKeys.openInFullScreen) private var openInFullScreen = false
    @AppStorage(StartupPreferenceKeys.autoStartEngine) private var autoStartEngine = false
    @AppStorage(StartupPreferenceKeys.autoReconnectAudio) private var autoReconnectAudio = true

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Startup")
                .font(.headline)

            VStack(alignment: .leading, spacing: 4) {
                Toggle("Open in Full Screen", isOn: $openInFullScreen)
                Text("Enters native macOS full screen on launch while preserving the sidebar state.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 20)
            }

            VStack(alignment: .leading, spacing: 4) {
                Toggle("Auto-Start Engine", isOn: $autoStartEngine)
                    .onChange(of: autoStartEngine) { enabled in
                        if enabled {
                            manager.persistCurrentDeviceSelectionsIfNeeded()
                        }
                    }
                Text("Starts the engine once the plugin loads. Waits if your saved audio device is disconnected, and skips when built-in feedback risk is detected.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 20)
            }

            Divider()

            Text("Audio")
                .font(.headline)

            VStack(alignment: .leading, spacing: 4) {
                Toggle("Auto-Reconnect Audio", isOn: $autoReconnectAudio)
                    .onChange(of: autoReconnectAudio) { enabled in
                        manager.handleAutoReconnectSettingChanged(enabled: enabled)
                    }
                Text("Re-selects a disconnected audio interface when it returns, and resumes audio if the engine was running.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 20)
            }
        }
        .padding(20)
        .frame(width: 400)
        .fixedSize()
    }
}
