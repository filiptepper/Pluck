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

/// Enters native macOS full screen at most once on launch when enabled.
@MainActor
public final class LaunchFullScreenController {
    private let userDefaults: UserDefaults
    private var didAttempt = false
    private var isTransitioning = false
    private var isPendingToggle = false
    private var transitionGeneration = 0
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

    public func attachIfNeeded(to window: NSWindow) {
        if observedWindow !== window {
            observedWindow = window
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
                self?.endTransition()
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
                self?.endTransition()
            }
        }

        observers = [
            NotificationObserverToken(enterStart),
            NotificationObserverToken(enterEnd),
            NotificationObserverToken(exitStart),
            NotificationObserverToken(exitEnd)
        ]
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

    private func endTransition() {
        transitionGeneration += 1
        isTransitioning = false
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
