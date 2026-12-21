import SwiftUI
import AppKit
import AVFoundation
import CoreAudioKit

/// Flipped clip-friendly document view that keeps an AU editor at least its native size
/// while expanding to fill larger host windows.
@MainActor
private final class AUPluginDocumentView: NSView {
    var nativeSize: NSSize = .zero {
        didSet { updateFrameToFitScrollView() }
    }

    override var isFlipped: Bool { true }

    func updateFrameToFitScrollView() {
        guard let clipView = superview as? NSClipView else { return }
        let visible = clipView.bounds.size
        let targetWidth = max(visible.width, nativeSize.width)
        let targetHeight = max(visible.height, nativeSize.height)
        if frame.size.width != targetWidth || frame.size.height != targetHeight {
            setFrameSize(NSSize(width: targetWidth, height: targetHeight))
        }
    }
}

/// Hosts an `AVAudioUnit`'s native Cocoa `NSViewController` inside SwiftUI without
/// letting fixed-size out-of-process AU views overflow or displace surrounding layout.
public struct AUViewRepresentable: NSViewControllerRepresentable {
    public let audioUnit: AVAudioUnit?
    private let sidebarWidth: CGFloat

    public init(audioUnit: AVAudioUnit?, sidebarWidth: CGFloat = 291) {
        self.audioUnit = audioUnit
        self.sidebarWidth = sidebarWidth
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    public func makeNSViewController(context: Context) -> NSViewController {
        let containerVC = NSViewController()
        let rootView = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        rootView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        rootView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        rootView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        rootView.setContentHuggingPriority(.defaultLow, for: .vertical)
        containerVC.view = rootView
        loadEditor(into: containerVC, coordinator: context.coordinator)
        return containerVC
    }

    @available(macOS 13.0, *)
    public func sizeThatFits(_ proposal: ProposedViewSize, nsViewController: NSViewController, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 800, height: 600))
    }

    public func updateNSViewController(_ nsViewController: NSViewController, context: Context) {
        let currentID = audioUnit.map(ObjectIdentifier.init)
        if context.coordinator.loadedAudioUnitID != currentID {
            loadEditor(into: nsViewController, coordinator: context.coordinator)
        }
    }

    private func loadEditor(into containerVC: NSViewController, coordinator: Coordinator) {
        coordinator.requestGeneration += 1
        let generation = coordinator.requestGeneration
        coordinator.loadedAudioUnitID = audioUnit.map(ObjectIdentifier.init)
        coordinator.clearObservers()

        for child in containerVC.children {
            child.view.removeFromSuperview()
            child.removeFromParent()
        }
        for subview in containerVC.view.subviews {
            subview.removeFromSuperview()
        }

        guard let auNode = audioUnit else {
            showEmptyMessage(vc: containerVC, message: "No Audio Unit Loaded")
            return
        }

        auNode.auAudioUnit.requestViewController { vc in
            DispatchQueue.main.async {
                guard coordinator.requestGeneration == generation else { return }

                guard let viewController = vc else {
                    self.showEmptyMessage(
                        vc: containerVC,
                        message: "Plugin loaded, but it did not provide a custom editor interface."
                    )
                    return
                }

                let preferred = viewController.preferredContentSize
                let frameSize = viewController.view.frame.size
                let nativeSize = NSSize(
                    width: preferred.width > 0 ? preferred.width : frameSize.width,
                    height: preferred.height > 0 ? preferred.height : frameSize.height
                )

                let scrollView = NSScrollView(frame: containerVC.view.bounds)
                scrollView.translatesAutoresizingMaskIntoConstraints = false
                scrollView.hasVerticalScroller = true
                scrollView.hasHorizontalScroller = true
                scrollView.autohidesScrollers = true
                scrollView.drawsBackground = false
                scrollView.borderType = .noBorder
                scrollView.contentView.postsBoundsChangedNotifications = true
                scrollView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                scrollView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

                let documentView = AUPluginDocumentView(
                    frame: NSRect(origin: .zero, size: nativeSize.width > 0 && nativeSize.height > 0 ? nativeSize : containerVC.view.bounds.size)
                )
                documentView.nativeSize = nativeSize

                containerVC.addChild(viewController)
                let pluginView = viewController.view
                pluginView.translatesAutoresizingMaskIntoConstraints = false
                documentView.addSubview(pluginView)

                NSLayoutConstraint.activate([
                    pluginView.leadingAnchor.constraint(equalTo: documentView.leadingAnchor),
                    pluginView.trailingAnchor.constraint(equalTo: documentView.trailingAnchor),
                    pluginView.topAnchor.constraint(equalTo: documentView.topAnchor),
                    pluginView.bottomAnchor.constraint(equalTo: documentView.bottomAnchor)
                ])

                scrollView.documentView = documentView
                containerVC.view.addSubview(scrollView)

                NSLayoutConstraint.activate([
                    scrollView.leadingAnchor.constraint(equalTo: containerVC.view.leadingAnchor),
                    scrollView.trailingAnchor.constraint(equalTo: containerVC.view.trailingAnchor),
                    scrollView.topAnchor.constraint(equalTo: containerVC.view.topAnchor),
                    scrollView.bottomAnchor.constraint(equalTo: containerVC.view.bottomAnchor)
                ])

                coordinator.observeClipView(scrollView.contentView, documentView: documentView)
                documentView.updateFrameToFitScrollView()

                if nativeSize.width > 0 && nativeSize.height > 0 {
                    self.fitWindowToPlugin(nativeSize: nativeSize, containerView: containerVC.view)
                }
            }
        }
    }

    private func fitWindowToPlugin(nativeSize: NSSize, containerView: NSView) {
        guard let window = containerView.window else { return }

        let desiredContentWidth = sidebarWidth + nativeSize.width
        let desiredContentHeight = max(680, nativeSize.height)

        var targetContentSize = NSSize(width: desiredContentWidth, height: desiredContentHeight)

        if let visibleFrame = (window.screen ?? NSScreen.main)?.visibleFrame {
            let frameRect = window.frameRect(forContentRect: NSRect(origin: .zero, size: targetContentSize))
            let chromeWidth = frameRect.width - targetContentSize.width
            let chromeHeight = frameRect.height - targetContentSize.height
            let maxContentWidth = max(960, visibleFrame.width - chromeWidth)
            let maxContentHeight = max(680, visibleFrame.height - chromeHeight)
            targetContentSize.width = min(targetContentSize.width, maxContentWidth)
            targetContentSize.height = min(targetContentSize.height, maxContentHeight)
        }

        let currentContentSize = window.contentRect(forFrameRect: window.frame).size
        guard abs(currentContentSize.width - targetContentSize.width) > 2 ||
              abs(currentContentSize.height - targetContentSize.height) > 2 else {
            return
        }

        let newFrameSize = window.frameRect(forContentRect: NSRect(origin: .zero, size: targetContentSize)).size
        var newOrigin = NSPoint(
            x: window.frame.origin.x,
            y: window.frame.maxY - newFrameSize.height
        )

        if let visibleFrame = (window.screen ?? NSScreen.main)?.visibleFrame {
            if newOrigin.x + newFrameSize.width > visibleFrame.maxX {
                newOrigin.x = max(visibleFrame.minX, visibleFrame.maxX - newFrameSize.width)
            }
            if newOrigin.x < visibleFrame.minX {
                newOrigin.x = visibleFrame.minX
            }
            if newOrigin.y < visibleFrame.minY {
                newOrigin.y = visibleFrame.minY
            }
        }

        window.setFrame(NSRect(origin: newOrigin, size: newFrameSize), display: true, animate: true)
    }

    private func showEmptyMessage(vc: NSViewController, message: String) {
        let textField = NSTextField(labelWithString: message)
        textField.alignment = .center
        textField.font = NSFont.systemFont(ofSize: 16, weight: .medium)
        textField.textColor = .secondaryLabelColor
        textField.frame = vc.view.bounds
        textField.autoresizingMask = [.width, .height]
        vc.view.addSubview(textField)
    }

    @MainActor
    public final class Coordinator {
        var loadedAudioUnitID: ObjectIdentifier?
        var requestGeneration: Int = 0
        private var boundsObserver: NSObjectProtocol?

        fileprivate func observeClipView(_ clipView: NSClipView, documentView: AUPluginDocumentView) {
            clearObservers()
            boundsObserver = NotificationCenter.default.addObserver(
                forName: NSView.frameDidChangeNotification,
                object: clipView,
                queue: .main
            ) { [weak documentView] _ in
                MainActor.assumeIsolated {
                    documentView?.updateFrameToFitScrollView()
                }
            }
            clipView.postsFrameChangedNotifications = true
        }

        func clearObservers() {
            if let observer = boundsObserver {
                NotificationCenter.default.removeObserver(observer)
                boundsObserver = nil
            }
        }

        deinit {
            if let observer = boundsObserver {
                NotificationCenter.default.removeObserver(observer)
            }
        }
    }
}
