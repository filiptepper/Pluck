import AppKit
import SwiftUI

/// Tabs displayed inside Pluck's floating MIDI utility panel.
public enum MIDIPanelTab: String, CaseIterable, Identifiable, Sendable {
    case control
    case monitor

    public var id: String { rawValue }
}

/// Bordered floating utility panel that intercepts `Esc` to cancel an active MIDI Learn
/// before falling back to closing the panel.
private final class MIDIUtilityPanel: NSPanel {
    var onEscapeKey: (() -> Bool)?

    override func cancelOperation(_ sender: Any?) {
        if onEscapeKey?() == true {
            return
        }
        performClose(sender)
    }
}

/// Owns Pluck's non-blocking floating MIDI window (`⇧⌘M` / `Engine → MIDI…`).
/// Uses `.fullScreenAuxiliary` so it stays usable over native macOS Full Screen without jumping Spaces.
@MainActor
public final class MIDIPanelController: NSObject, ObservableObject, NSWindowDelegate {
    @Published public private(set) var isVisible: Bool = false
    @Published public var selectedTab: MIDIPanelTab = .control {
        didSet {
            guard selectedTab != oldValue else { return }
            DispatchQueue.main.async { [weak self] in
                self?.updatePanelSizeKeepingTopEdge()
            }
        }
    }

    private weak var manager: AudioEngineManager?
    private weak var fullScreenController: LaunchFullScreenController?
    private var panel: MIDIUtilityPanel?
    private var hasPositionedOnce = false

    public override init() {
        super.init()
    }

    public func configure(manager: AudioEngineManager, fullScreenController: LaunchFullScreenController?) {
        self.manager = manager
        self.fullScreenController = fullScreenController
    }

    public func toggle() {
        if isVisible, let panel, panel.isVisible {
            close()
        } else {
            show()
        }
    }

    public func show(tab: MIDIPanelTab? = nil) {
        if let tab {
            selectedTab = tab
        }
        guard let manager else { return }

        let panel = ensurePanel(manager: manager)
        if !hasPositionedOnce {
            positionPanelInitially(panel)
            hasPositionedOnce = true
        }
        panel.makeKeyAndOrderFront(nil)
        isVisible = true
    }

    public func close() {
        manager?.midiManager.cancelLearn()
        panel?.orderOut(nil)
        isVisible = false
    }

    public func windowWillClose(_ notification: Notification) {
        manager?.midiManager.cancelLearn()
        isVisible = false
    }

    private func ensurePanel(manager: AudioEngineManager) -> MIDIUtilityPanel {
        if let panel {
            return panel
        }

        let contentRect = NSRect(x: 0, y: 0, width: 560, height: 290)
        let newPanel = MIDIUtilityPanel(
            contentRect: contentRect,
            styleMask: [.titled, .closable, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        newPanel.title = "MIDI"
        newPanel.isFloatingPanel = true
        newPanel.hidesOnDeactivate = true
        newPanel.isReleasedWhenClosed = false
        newPanel.level = .floating
        newPanel.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        newPanel.delegate = self
        newPanel.onEscapeKey = { [weak manager] in
            guard let midi = manager?.midiManager, midi.learningAction != nil else { return false }
            midi.cancelLearn()
            return true
        }

        let rootView = MIDIPanelHostView(
            controller: self,
            manager: manager,
            midiManager: manager.midiManager,
            activityModel: manager.midiManager.activityModel,
            fullScreenController: fullScreenController,
            onLayoutHeightMayChange: { [weak self] in
                DispatchQueue.main.async { [weak self] in
                    self?.updatePanelSizeKeepingTopEdge()
                }
            }
        )
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        newPanel.contentView = hostingView
        newPanel.setContentSize(hostingView.fittingSize)
        self.panel = newPanel
        return newPanel
    }

    private func updatePanelSizeKeepingTopEdge() {
        guard let panel, let contentView = panel.contentView else { return }
        contentView.layoutSubtreeIfNeeded()
        let newContentSize = contentView.fittingSize
        guard newContentSize.width > 0, newContentSize.height > 0 else { return }
        let newFrameSize = panel.frameRect(forContentRect: NSRect(origin: .zero, size: newContentSize)).size
        var frame = panel.frame
        let topY = frame.maxY
        frame.size = newFrameSize
        frame.origin.y = topY - newFrameSize.height
        panel.setFrame(frame, display: true, animate: false)
    }

    private func positionPanelInitially(_ panel: NSPanel) {
        let panelSize = panel.frame.size
        if let mainWindow = NSApp.windows.first(where: { $0 !== panel && $0.isVisible && !$0.isMiniaturized }) {
            let mainFrame = mainWindow.frame
            var x = mainFrame.maxX - panelSize.width - 20
            var y = mainFrame.maxY - panelSize.height - 64
            if let visible = (mainWindow.screen ?? NSScreen.main)?.visibleFrame {
                x = min(max(x, visible.minX + 12), visible.maxX - panelSize.width - 12)
                y = min(max(y, visible.minY + 12), visible.maxY - panelSize.height - 12)
            }
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        } else {
            panel.center()
        }
    }
}

/// Thin wrapper binding `MIDIPanelController.selectedTab` to `MIDIPanelView` and keeping
/// the panel's top edge pinned when dynamic content changes height on any macOS version.
private struct MIDIPanelHostView: View {
    @ObservedObject var controller: MIDIPanelController
    @ObservedObject var manager: AudioEngineManager
    @ObservedObject var midiManager: MIDIManager
    @ObservedObject var activityModel: MIDIActivityModel
    let fullScreenController: LaunchFullScreenController?
    let onLayoutHeightMayChange: () -> Void

    var body: some View {
        MIDIPanelView(
            manager: manager,
            midiManager: midiManager,
            fullScreenController: fullScreenController,
            selectedTab: $controller.selectedTab
        )
        .onChange(of: midiManager.learnReassignedNotice) { _ in
            onLayoutHeightMayChange()
        }
        .onChange(of: midiManager.learningAction) { _ in
            onLayoutHeightMayChange()
        }
        .onChange(of: activityModel.recentEvents.count) { newCount in
            if newCount <= 12 {
                onLayoutHeightMayChange()
            }
        }
    }
}
