import SwiftUI
import AppKit

/// Title-bar button that collapses and expands the main window's sidebar.
///
/// It is drawn flat (no bezel or Liquid Glass capsule), with a soft rounded highlight on
/// hover and press, and shows a styled tooltip with its keyboard shortcut shortly after the
/// pointer rests on it, instead of the system tooltip's long delay.
struct SidebarToggleButton: View {
    /// Whether the sidebar is currently collapsed; toggled by the button.
    @Binding var isCollapsed: Bool

    @State private var isHovering = false
    @State private var isTooltipShown = false

    /// How long the pointer must rest on the button before the tooltip appears.
    private static let tooltipDelayNanoseconds: UInt64 = 150_000_000

    private var title: String { isCollapsed ? "Show Sidebar" : "Hide Sidebar" }

    var body: some View {
        Button(action: {
            isCollapsed.toggle()
        }) {
            Image(systemName: "sidebar.left")
                .font(.system(size: 14, weight: .regular))
                .foregroundColor(isHovering ? .primary : .secondary)
        }
        .buttonStyle(FlatToolbarButtonStyle(isHovering: isHovering))
        .onHover { isHovering = $0 }
        .task(id: isHovering) {
            guard isHovering else {
                isTooltipShown = false
                return
            }
            try? await Task.sleep(nanoseconds: Self.tooltipDelayNanoseconds)
            if !Task.isCancelled {
                isTooltipShown = true
            }
        }
        .background(
            TooltipPresenter(isPresented: isTooltipShown) {
                TooltipLabel(title: title, shortcut: ["⌃", "⌘", "S"])
            }
        )
        .accessibilityLabel(title)
        .accessibilityHint("Control-Command-S")
    }
}

/// Borderless icon button style: no bezel, just a rounded highlight on hover and press.
private struct FlatToolbarButtonStyle: ButtonStyle {
    /// Whether the pointer is over the button.
    var isHovering: Bool

    func makeBody(configuration: Configuration) -> some View {
        let opacity: Double = configuration.isPressed ? 0.16 : (isHovering ? 0.08 : 0)
        return configuration.label
            .frame(width: 30, height: 24)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(opacity))
            )
    }
}

/// Tooltip content: a title followed by the keys of its shortcut, each drawn as a keycap.
private struct TooltipLabel: View {
    let title: String
    let shortcut: [String]

    var body: some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.system(size: 13))
                .foregroundColor(.primary)
            HStack(spacing: 3) {
                ForEach(shortcut, id: \.self) { key in
                    Text(key)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.secondary)
                        .frame(minWidth: 18, minHeight: 18)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(Color.primary.opacity(0.1))
                        )
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(NSColor.windowBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
        )
        .fixedSize()
    }
}

/// Shows `content` in a borderless, click-through child window centred just below the view
/// it is attached to (as a `.background`). A window is used because toolbar content is
/// clipped to the title bar, so an ordinary overlay could not extend below it.
private struct TooltipPresenter<Content: View>: NSViewRepresentable {
    /// Whether the tooltip is visible.
    var isPresented: Bool
    @ViewBuilder var content: () -> Content

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ anchor: NSView, context: Context) {
        if isPresented {
            context.coordinator.show(AnyView(content()), below: anchor)
        } else {
            context.coordinator.hide()
        }
    }

    static func dismantleNSView(_ anchor: NSView, coordinator: Coordinator) {
        coordinator.hide()
    }

    /// Owns the tooltip window for one anchor view.
    @MainActor
    final class Coordinator {
        /// Gap between the bottom of the anchor and the top of the tooltip, in points.
        private static var gap: CGFloat { 6 }

        private var panel: NSPanel?
        private var hostingView: NSHostingView<AnyView>?

        /// Shows (or updates) the tooltip centred below `anchor`.
        func show(_ view: AnyView, below anchor: NSView) {
            guard let parent = anchor.window else { return }

            let panel = self.panel ?? makePanel()
            if let hostingView {
                hostingView.rootView = view
            } else {
                let hostingView = NSHostingView(rootView: view)
                panel.contentView = hostingView
                self.hostingView = hostingView
            }
            let size = hostingView?.fittingSize ?? .zero

            let anchorRect = parent.convertToScreen(anchor.convert(anchor.bounds, to: nil))
            var origin = NSPoint(x: anchorRect.midX - size.width / 2,
                                 y: anchorRect.minY - Self.gap - size.height)
            if let visible = (parent.screen ?? NSScreen.main)?.visibleFrame {
                origin.x = min(max(origin.x, visible.minX + 4), visible.maxX - size.width - 4)
            }
            panel.setFrame(NSRect(origin: origin, size: size), display: true)

            if panel.parent !== parent {
                panel.parent?.removeChildWindow(panel)
                parent.addChildWindow(panel, ordered: .above)
            }
            panel.orderFront(nil)
            panel.invalidateShadow()
        }

        /// Hides the tooltip if it is showing.
        func hide() {
            guard let panel else { return }
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
        }

        private func makePanel() -> NSPanel {
            let panel = NSPanel(contentRect: .zero,
                                styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered,
                                defer: true)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.ignoresMouseEvents = true
            panel.isReleasedWhenClosed = false
            panel.hidesOnDeactivate = true
            self.panel = panel
            return panel
        }
    }
}
