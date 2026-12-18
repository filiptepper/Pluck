import SwiftUI
import AppKit
import AVFoundation
import CoreAudioKit

/// Hosts an `AVAudioUnit`'s native Cocoa `NSViewController` inside SwiftUI.
public struct AUViewRepresentable: NSViewControllerRepresentable {
    public let audioUnit: AVAudioUnit?

    public init(audioUnit: AVAudioUnit?) {
        self.audioUnit = audioUnit
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    public func makeNSViewController(context: Context) -> NSViewController {
        let containerVC = NSViewController()
        containerVC.view = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        loadEditor(into: containerVC, coordinator: context.coordinator)
        return containerVC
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

                if let viewController = vc {
                    containerVC.addChild(viewController)

                    let targetSize = viewController.preferredContentSize
                    if targetSize.width > 0 && targetSize.height > 0 {
                        containerVC.view.frame.size = targetSize
                    }

                    viewController.view.translatesAutoresizingMaskIntoConstraints = false
                    containerVC.view.addSubview(viewController.view)

                    NSLayoutConstraint.activate([
                        viewController.view.leadingAnchor.constraint(equalTo: containerVC.view.leadingAnchor),
                        viewController.view.trailingAnchor.constraint(equalTo: containerVC.view.trailingAnchor),
                        viewController.view.topAnchor.constraint(equalTo: containerVC.view.topAnchor),
                        viewController.view.bottomAnchor.constraint(equalTo: containerVC.view.bottomAnchor)
                    ])
                } else {
                    self.showEmptyMessage(
                        vc: containerVC,
                        message: "Plugin loaded, but it did not provide a custom editor interface."
                    )
                }
            }
        }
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
