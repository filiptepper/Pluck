import AppKit
import SwiftUI

/// Shared donation destination used by both the menu bar item and the one-time prompt.
public enum DonationSupport {
    public static let donateURL = URL(string: "https://ko-fi.com/filiptepper")!
}

/// `UserDefaults` keys for the one-time 5th-launch donation prompt.
public enum DonationPromptKeys {
    public static let launchCount = "pluck.donationLaunchCount"
    public static let hasShownPrompt = "pluck.hasShownDonationPrompt"
    public static let skipLaunchCountOnNextLaunch = "pluck.skipDonationLaunchCountOnNextLaunch"
}

/// Tracks user launches and presents a one-time native donation alert sheet on the 5th launch.
@MainActor
public final class DonationPromptController {
    public static let promptThreshold = 5
    public static let alertTitle = "Enjoying Pluck?"
    public static let alertMessage = "Pluck is free and open source. Consider supporting development with a donation."
    public static let donateButtonTitle = "Donate"
    public static let dismissButtonTitle = "Not Now"

    private let userDefaults: UserDefaults
    private let settleDelay: TimeInterval
    private let fullScreenPollInterval: TimeInterval
    private let isFullScreenTransitionInFlight: @MainActor () -> Bool
    private let openURL: @MainActor (URL) -> Void
    private let presentAlert: @MainActor (NSWindow, @escaping @MainActor (Bool) -> Void) -> Void

    private var didRecordLaunch = false
    private var shouldPromptThisLaunch = false
    private var didSchedulePresentation = false
    private var deferredForFullScreen = false
    private weak var attachedWindow: NSWindow?
    private var pendingWorkItem: DispatchWorkItem?

    public init(
        userDefaults: UserDefaults = .standard,
        settleDelay: TimeInterval = 1.0,
        fullScreenPollInterval: TimeInterval = 0.15,
        isFullScreenTransitionInFlight: @escaping @MainActor () -> Bool = { false },
        openURL: @escaping @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) },
        presentAlert: @escaping @MainActor (NSWindow, @escaping @MainActor (Bool) -> Void) -> Void = DonationPromptController.defaultPresentAlert
    ) {
        self.userDefaults = userDefaults
        self.settleDelay = settleDelay
        self.fullScreenPollInterval = fullScreenPollInterval
        self.isFullScreenTransitionInFlight = isFullScreenTransitionInFlight
        self.openURL = openURL
        self.presentAlert = presentAlert
    }

    public static func defaultPresentAlert(
        for window: NSWindow,
        completion: @escaping @MainActor (Bool) -> Void
    ) {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = alertTitle
        alert.informativeText = alertMessage
        alert.addButton(withTitle: donateButtonTitle)
        let dismissButton = alert.addButton(withTitle: dismissButtonTitle)
        dismissButton.keyEquivalent = "\u{1b}"
        alert.beginSheetModal(for: window) { response in
            completion(response == .alertFirstButtonReturn)
        }
    }

    /// Marks the upcoming launch as an internal relaunch (plugin switch or update) so it is not counted.
    public static func markInternalRelaunch(in userDefaults: UserDefaults = .standard) {
        userDefaults.set(true, forKey: DonationPromptKeys.skipLaunchCountOnNextLaunch)
    }

    /// Opens the donation page without suppressing the one-time 5th-launch prompt.
    public func openDonationPage() {
        openURL(DonationSupport.donateURL)
    }

    /// Records the current process launch once. Returns `true` if this launch should show the prompt.
    @discardableResult
    public func recordAppLaunch() -> Bool {
        guard !didRecordLaunch else { return shouldPromptThisLaunch }
        didRecordLaunch = true

        if userDefaults.bool(forKey: DonationPromptKeys.skipLaunchCountOnNextLaunch) {
            userDefaults.set(false, forKey: DonationPromptKeys.skipLaunchCountOnNextLaunch)
            shouldPromptThisLaunch = false
            return false
        }

        if userDefaults.bool(forKey: DonationPromptKeys.hasShownPrompt) {
            shouldPromptThisLaunch = false
            return false
        }

        let previousCount = max(0, (userDefaults.object(forKey: DonationPromptKeys.launchCount) as? Int) ?? 0)
        let newCount = previousCount + 1
        userDefaults.set(newCount, forKey: DonationPromptKeys.launchCount)

        shouldPromptThisLaunch = (newCount >= Self.promptThreshold)
        if shouldPromptThisLaunch && attachedWindow != nil {
            schedulePresentationIfNeeded()
        }
        return shouldPromptThisLaunch
    }

    public func attachIfNeeded(to window: NSWindow) {
        attachedWindow = window
        schedulePresentationIfNeeded()
    }

    public func cancelPendingPresentation() {
        pendingWorkItem?.cancel()
        pendingWorkItem = nil
        didSchedulePresentation = false
    }

    private func schedulePresentationIfNeeded() {
        guard shouldPromptThisLaunch,
              !didSchedulePresentation,
              !userDefaults.bool(forKey: DonationPromptKeys.hasShownPrompt),
              attachedWindow != nil else {
            return
        }

        didSchedulePresentation = true
        scheduleAttempt(after: settleDelay)
    }

    private func scheduleAttempt(after delay: TimeInterval) {
        pendingWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.attemptPresentation()
            }
        }
        pendingWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    private func attemptPresentation() {
        pendingWorkItem = nil

        guard shouldPromptThisLaunch,
              !userDefaults.bool(forKey: DonationPromptKeys.hasShownPrompt),
              let window = attachedWindow else {
            didSchedulePresentation = false
            return
        }

        if isFullScreenTransitionInFlight() {
            deferredForFullScreen = true
            scheduleAttempt(after: fullScreenPollInterval)
            return
        }

        if window.attachedSheet != nil {
            scheduleAttempt(after: fullScreenPollInterval)
            return
        }

        if deferredForFullScreen {
            deferredForFullScreen = false
            scheduleAttempt(after: settleDelay)
            return
        }

        // Mark shown before presenting so quitting while the sheet is open never repeats it.
        userDefaults.set(true, forKey: DonationPromptKeys.hasShownPrompt)
        shouldPromptThisLaunch = false
        didSchedulePresentation = false

        presentAlert(window) { [weak self] didChooseDonate in
            if didChooseDonate {
                self?.openDonationPage()
            }
        }
    }
}

/// Zero-size bridge attached to the main window so `DonationPromptController` can attach its sheet.
struct DonationPromptAccessor: NSViewRepresentable {
    let controller: DonationPromptController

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
