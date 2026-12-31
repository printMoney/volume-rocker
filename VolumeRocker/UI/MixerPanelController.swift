import AppKit
import SwiftUI

/// Shows the SwiftUI mixer as a Liquid Glass card inside a transparent, top-anchored floating panel below the
/// menu bar icon, like Control Center's modules.
///
/// The panel window keeps a fixed frame while open (sized to the screen's available vertical room plus shadow
/// padding) so expanding/collapsing device lists and adding/removing apps animates purely inside SwiftUI and
/// Core Animation — zero `NSWindow.setFrame` calls during interaction, zero coordinate-origin jumps, and an
/// immovable top edge pinned below the menu bar.
@MainActor
final class MixerPanelController {
    /// The view the panel hangs below (the menu bar button).
    var anchor: (() -> NSView?)?
    var onVisibilityChange: ((Bool) -> Void)?

    private let model: MixerModel
    let layoutState = PanelLayoutState()
    private(set) var panel: MixerPanel?
    private var outsideClickMonitor: Any?
    /// When the panel was last closed by a click outside it.
    private var closedByOutsideClickAt: ContinuousClock.Instant?
    private var screenObserver: (any NSObjectProtocol)?

    /// Shadow margins around the glass card inside the transparent panel window.
    static let horizontalMargin: CGFloat = 24
    static let topMargin: CGFloat = 8
    static let bottomMargin: CGFloat = 28
    static var cornerRadius: CGFloat {
        if #available(macOS 26.0, *) {
            return 18
        }
        return 16
    }

    private static let gap: CGFloat = 6

    init(model: MixerModel) {
        self.model = model
    }

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    /// Current size of the visible glass card.
    var cardSize: CGSize {
        layoutState.cardSize
    }

    /// Screen-coordinate rectangle of the visible glass card.
    var cardFrame: NSRect {
        guard let panel else { return .zero }
        let local = cardFrameInWindow(for: panel)
        return local.offsetBy(dx: panel.frame.origin.x, dy: panel.frame.origin.y)
    }

    func toggle() {
        if isVisible {
            close()
        } else if !Self.wasJustClosed(at: closedByOutsideClickAt, now: .now) {
            show()
        }
    }

    /// A click on the menu bar icon can reach the "click outside" handler first (the menu bar belongs to
    /// another process on recent macOS). That click already closed the panel, so it must not reopen it.
    nonisolated static func wasJustClosed(at closedAt: ContinuousClock.Instant?, now: ContinuousClock.Instant) -> Bool {
        guard let closedAt else { return false }
        return now - closedAt < .milliseconds(300)
    }

    /// Builds the panel ahead of time, so even the first click opens it instantly (~15 ms instead of ~125 ms).
    func prepare() {
        guard panel == nil else { return }
        let panel = makePanel()
        self.panel = panel
        position(panel)
        panel.contentView?.layoutSubtreeIfNeeded()
    }

    func show() {
        let panel = panel ?? makePanel()
        self.panel = panel
        position(panel)
        panel.contentView?.layoutSubtreeIfNeeded()
        // VoiceOver only moves into windows of the frontmost app, so bring the app forward for VoiceOver users.
        if NSWorkspace.shared.isVoiceOverEnabled {
            NSApp.activate()
        }
        panel.makeKeyAndOrderFront(nil)
        model.setPanelVisible(true)
        onVisibilityChange?(true)

        // Close when the user clicks into another app or the desktop. A click on the menu bar icon is left to
        // the icon, which toggles the panel closed.
        closedByOutsideClickAt = nil
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            let location = NSEvent.mouseLocation
            MainActor.assumeIsolated {
                guard let self, !self.isOnIcon(location) else { return }
                self.close()
                self.closedByOutsideClickAt = .now
            }
        }
    }

    func close() {
        layoutState.activePopover = nil
        guard let panel, panel.isVisible else { return }
        panel.orderOut(nil)
        if let outsideClickMonitor {
            NSEvent.removeMonitor(outsideClickMonitor)
        }
        outsideClickMonitor = nil
        model.setPanelVisible(false)
        onVisibilityChange?(false)
    }

    private func isOnIcon(_ screenPoint: NSPoint) -> Bool {
        guard let button = anchor?(), let window = button.window else { return false }
        let frame = window.convertToScreen(button.convert(button.bounds, to: nil))
        return frame.insetBy(dx: -2, dy: -2).contains(screenPoint)
    }

    private func cardFrameInWindow(for panel: NSPanel) -> NSRect {
        let size = layoutState.cardSize
        let width = size.width > 0 ? size.width : MixerPanelView.cardWidth
        let height = size.height
        return NSRect(
            x: Self.horizontalMargin,
            y: panel.frame.height - Self.topMargin - height,
            width: width,
            height: height
        )
    }

    private func makePanel() -> MixerPanel {
        let container = MixerPanelContainer(
            model: model,
            layoutState: layoutState,
            onRequestClose: { [weak self] in self?.close() }
        )
        let hosting = NSHostingView(rootView: container)
        hosting.sizingOptions = []

        let panel = MixerPanel(
            contentRect: NSRect(
                x: 0,
                y: 0,
                width: MixerPanelView.cardWidth + Self.horizontalMargin * 2,
                height: 600
            ),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: true
        )
        panel.isFloatingPanel = true
        // Sit strictly below `.popUpMenu` so native SwiftUI `Menu`s and popovers always float above the panel.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - 1)
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovable = false
        panel.isMovableByWindowBackground = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.onCancel = { [weak self] in self?.close() }
        panel.isPointInCard = { [weak self, weak panel] point in
            guard let self, let panel else { return false }
            return cardFrameInWindow(for: panel).contains(point)
        }
        panel.contentView = hosting
        panel.setAccessibilityLabel(String(localized: "Volume Rocker Mixer"))

        // Re-anchor cleanly if displays, resolution, Dock or menu bar change while the panel is open.
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isVisible, let panel = self.panel else { return }
                self.position(panel)
            }
        }
        return panel
    }

    /// The screen area the panel may use, and the point the glass card's top edge hangs from.
    private struct Placement {
        let visible: NSRect
        let anchorX: CGFloat
        let top: CGFloat

        var maxHeight: CGFloat {
            max(160, top - visible.minY - 12)
        }
    }

    private func placement() -> Placement? {
        let anchorButton = anchor?()
        let iconFrame: NSRect? = anchorButton.flatMap { button in
            guard let window = button.window else { return nil }
            let rect = window.convertToScreen(button.convert(button.bounds, to: nil))
            return rect.width > 0 && rect.height > 0 ? rect : nil
        }
        let iconMidPoint = iconFrame.map { NSPoint(x: $0.midX, y: $0.midY) }
        let screen = anchorButton?.window?.screen
            ?? NSScreen.screens.first { screen in iconMidPoint.map { screen.frame.contains($0) } ?? false }
            ?? NSScreen.main
        guard let screen else { return nil }
        let visible = screen.visibleFrame
        // If macOS reports the icon somewhere off this screen, fall back to the top-right corner.
        guard let iconFrame, screen.frame.intersects(iconFrame) else {
            return Placement(visible: visible, anchorX: visible.maxX - 200, top: visible.maxY - Self.gap)
        }
        // Never start under the menu bar, wherever the icon is reported.
        return Placement(visible: visible, anchorX: iconFrame.midX, top: min(iconFrame.minY, visible.maxY) - Self.gap)
    }

    /// Positions the transparent panel canvas once so the card's top edge is locked below the menu bar icon.
    private func position(_ panel: NSPanel) {
        guard let placement = placement() else { return }
        let visible = placement.visible
        let maxHeight = floor(placement.maxHeight)
        if abs(layoutState.maxHeight - maxHeight) > 0.5 {
            layoutState.maxHeight = maxHeight
        }

        let cardWidth = MixerPanelView.cardWidth
        var cardX = placement.anchorX - cardWidth / 2
        cardX = min(max(cardX, visible.minX + 8), visible.maxX - cardWidth - 8)

        let windowWidth = cardWidth + Self.horizontalMargin * 2
        let windowHeight = maxHeight + Self.topMargin + Self.bottomMargin
        let windowTop = round(placement.top + Self.topMargin)
        let frame = NSRect(
            x: round(cardX - Self.horizontalMargin),
            y: round(windowTop - windowHeight),
            width: windowWidth,
            height: windowHeight
        )
        if panel.frame != frame {
            panel.setFrame(frame, display: true, animate: false)
        }
    }
}

/// Top-anchored Liquid Glass card hosted inside the transparent `MixerPanel`.
private struct MixerPanelContainer: View {
    let model: MixerModel
    let layoutState: PanelLayoutState
    let onRequestClose: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: MixerPanelController.cornerRadius, style: .continuous)
        MixerPanelView(
            model: model,
            onRequestClose: onRequestClose,
            layoutState: layoutState
        )
        .clipShape(shape)
        .background {
            PanelGlassBackground(cornerRadius: MixerPanelController.cornerRadius)
                .allowsHitTesting(false)
                .shadow(color: .black.opacity(0.22), radius: 16, y: 8)
        }
        .onGeometryChange(for: CGSize.self, of: \.size) { size in
            layoutState.cardSize = size
        }
        .padding(.horizontal, MixerPanelController.horizontalMargin)
        .padding(.top, MixerPanelController.topMargin)
        .padding(.bottom, MixerPanelController.bottomMargin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

/// Authentic behind-window Liquid Glass on macOS 26+ (`NSGlassEffectView`), frosted popover material on macOS 15.
/// Because it lives inside SwiftUI's layout tree, its height interpolates every frame in lockstep with spring animations.
private struct PanelGlassBackground: NSViewRepresentable {
    let cornerRadius: CGFloat

    func makeNSView(context _: Context) -> NSView {
        if #available(macOS 26.0, *) {
            let glass = PassthroughGlassView()
            glass.cornerRadius = cornerRadius
            return glass
        }
        let effect = PassthroughVisualEffectView()
        effect.material = .popover
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = cornerRadius
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 0.5
        effect.layer?.borderColor = NSColor.separatorColor.cgColor
        return effect
    }

    func updateNSView(_: NSView, context _: Context) {}
}

@available(macOS 26.0, *)
private final class PassthroughGlassView: NSGlassEffectView {
    override func hitTest(_: NSPoint) -> NSView? {
        nil
    }
}

private final class PassthroughVisualEffectView: NSVisualEffectView {
    override func hitTest(_: NSPoint) -> NSView? {
        nil
    }
}

/// A borderless transparent panel that can take keyboard focus, closes on Escape, and dismisses clicks that
/// land in the shadow margin outside the visible glass card.
final class MixerPanel: NSPanel {
    var onCancel: (() -> Void)?
    var isPointInCard: ((NSPoint) -> Bool)?

    override var canBecomeKey: Bool {
        true
    }

    override func cancelOperation(_: Any?) {
        onCancel?()
    }

    /// `MixerPanelController` already clamps the card strictly below the menu bar and within the target display's
    /// `visibleFrame`. Letting AppKit constrain against `self.screen` can shift the panel when switching displays
    /// or positioning the shadow padding near the screen edges.
    override func constrainFrameRect(_ frameRect: NSRect, to _: NSScreen?) -> NSRect {
        frameRect
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown || event.type == .rightMouseDown,
           let isPointInCard,
           !isPointInCard(event.locationInWindow) {
            onCancel?()
            return
        }
        super.sendEvent(event)
    }
}
