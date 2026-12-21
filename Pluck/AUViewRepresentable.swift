import SwiftUI
import AppKit
import AVFoundation
import CoreAudioKit

/// Flipped document view for the editor's scroll view, so the editor is anchored top-left.
@MainActor
private final class AUPluginDocumentView: NSView {
    override var isFlipped: Bool { true }
}

/// Scroll view that keeps its document (the AU editor) filling the visible area, but never
/// smaller than the plugin's minimum editor size: below that the editor scrolls instead of
/// being squeezed or clipped. Sizing happens in `tile()`, in step with the window.
@MainActor
private final class AUPluginScrollView: NSScrollView {
    var minimumDocumentSize: NSSize = .zero {
        didSet { tile() }
    }

    override func tile() {
        super.tile()
        guard let documentView else { return }
        let visible = contentView.bounds.size
        let target = NSSize(
            width: max(visible.width, minimumDocumentSize.width),
            height: max(visible.height, minimumDocumentSize.height)
        )
        if documentView.frame.size != target {
            documentView.setFrameSize(target)
        }
    }
}

/// Hosts an `AVAudioUnit`'s native Cocoa `NSViewController` inside SwiftUI without
/// letting fixed-size out-of-process AU views overflow or displace surrounding layout.
public struct AUViewRepresentable: NSViewControllerRepresentable {
    public let audioUnit: AVAudioUnit?
    /// Smallest size the editor is laid out at; below it the editor scrolls instead of shrinking.
    private let minimumEditorSize: CGSize
    private let sidebarWidth: CGFloat

    public init(audioUnit: AVAudioUnit?, minimumEditorSize: CGSize = .zero, sidebarWidth: CGFloat = 291) {
        self.audioUnit = audioUnit
        self.minimumEditorSize = minimumEditorSize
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

                let scrollView = AUPluginScrollView(frame: containerVC.view.bounds)
                scrollView.translatesAutoresizingMaskIntoConstraints = false
                scrollView.hasVerticalScroller = true
                scrollView.hasHorizontalScroller = true
                scrollView.autohidesScrollers = true
                scrollView.drawsBackground = false
                scrollView.borderType = .noBorder
                scrollView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                scrollView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

                let documentView = AUPluginDocumentView(frame: containerVC.view.bounds)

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

                // The plugin's default size isn't a minimum (both Helix editors lay out at any
                // size), so the floor is the plugin's minimum editor size instead.
                scrollView.minimumDocumentSize = minimumEditorSize

                if nativeSize.width > 0 && nativeSize.height > 0 {
                    self.fitWindowToPlugin(nativeSize: nativeSize, containerView: containerVC.view)
                }
            }
        }
    }

    private func fitWindowToPlugin(nativeSize: NSSize, containerView: NSView) {
        guard let window = containerView.window else { return }

        let desiredContentWidth = sidebarWidth + nativeSize.width
        let desiredContentHeight = max(minimumEditorSize.height, nativeSize.height)

        var targetContentSize = NSSize(width: desiredContentWidth, height: desiredContentHeight)

        if let visibleFrame = (window.screen ?? NSScreen.main)?.visibleFrame {
            let frameRect = window.frameRect(forContentRect: NSRect(origin: .zero, size: targetContentSize))
            let chromeWidth = frameRect.width - targetContentSize.width
            let chromeHeight = frameRect.height - targetContentSize.height
            let maxContentWidth = max(sidebarWidth + minimumEditorSize.width, visibleFrame.width - chromeWidth)
            let maxContentHeight = max(minimumEditorSize.height, visibleFrame.height - chromeHeight)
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
    }
}
