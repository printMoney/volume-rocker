import AppKit
import SwiftUI
import Testing
@testable import VolumeRocker

/// Opens the real mixer panel under a stand-in menu bar icon and checks that the visible glass card always
/// stays pinned below the menu bar, fits on screen, never jumps its top edge, and never resizes the panel
/// window while open.
@MainActor
@Suite(.needsInteractiveSession)
struct PanelLayoutTests {
    private func previewItem(_ name: String) -> AppAudioItem {
        let item = AppAudioItem(
            app: ResolvedApp(id: "test.\(name)", name: name, bundlePath: nil, isRegularApp: true),
            setting: .default
        )
        item.setPlaying(true, at: Date())
        return item
    }

    private func settle() async throws {
        for _ in 0 ..< 10 {
            try await Task.sleep(for: .milliseconds(30))
            NSApp.windows.forEach { $0.contentView?.layoutSubtreeIfNeeded() }
        }
    }

    private func verifyCard(
        _ stage: String,
        controller: MixerPanelController,
        visible: NSRect,
        expectedTop: CGFloat,
        expectedPanelFrame: NSRect
    ) throws {
        let panel = try #require(controller.panel)
        let card = controller.cardFrame
        #expect(card.height > 100, "\(stage): card height \(card.height) unexpectedly tiny")
        #expect(card.maxY <= visible.maxY + 0.5, "\(stage): card top \(card.maxY) above menu bar \(visible.maxY)")
        #expect(card.minY >= visible.minY - 0.5, "\(stage): card bottom \(card.minY) below screen \(visible.minY)")
        #expect(
            abs(card.maxY - expectedTop) < 0.5,
            "\(stage): card top jumped from \(expectedTop) to \(card.maxY)"
        )
        #expect(
            panel.frame == expectedPanelFrame,
            "\(stage): panel frame moved during interaction (\(expectedPanelFrame) -> \(panel.frame))"
        )
    }

    @Test func panelFitsContentAndStaysBelowMenuBar() async throws {
        let screen = try #require(NSScreen.main)
        let visible = screen.visibleFrame
        let model = try MixerModel(defaults: #require(UserDefaults(suiteName: "panel.\(UUID())")))
        model.completeOnboarding()
        model.output.setPreview(deviceName: "Speakers", volume: 0.5)
        model.input.setPreview(deviceName: "Microphone", volume: 0.5)
        model.apps = [previewItem("One")]
        model.devices.start() // the Mac's real devices, so expanding the device list adds real rows

        // A stand-in for the menu bar icon, placed in the menu bar area at the top right.
        let iconWindow = NSWindow(
            contentRect: NSRect(x: visible.maxX - 200, y: visible.maxY, width: 30, height: screen.frame.maxY - visible.maxY),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        let icon = NSButton(frame: NSRect(x: 0, y: 0, width: 30, height: screen.frame.maxY - visible.maxY))
        iconWindow.contentView = icon
        iconWindow.orderFront(nil)
        defer { iconWindow.orderOut(nil) }

        let controller = MixerPanelController(model: model)
        controller.anchor = { icon }
        controller.show()
        defer { controller.close() }
        try await settle()

        let panel = try #require(controller.panel)
        let initialPanelFrame = panel.frame
        let initialTop = controller.cardFrame.maxY
        try verifyCard("small", controller: controller, visible: visible, expectedTop: initialTop, expectedPanelFrame: initialPanelFrame)

        // Grow the content a lot while the panel is open.
        model.apps = (1 ... 12).map { previewItem("App \($0)") }
        try await settle()
        try verifyCard("grown", controller: controller, visible: visible, expectedTop: initialTop, expectedPanelFrame: initialPanelFrame)

        model.apps = [previewItem("One")]
        try await settle()
        try verifyCard("shrunk", controller: controller, visible: visible, expectedTop: initialTop, expectedPanelFrame: initialPanelFrame)

        // Click the "Output" header to expand the device list (animated), like a user would.
        let before = controller.cardFrame.height
        try clickHeader(of: panel)
        try await settle()
        try await Task.sleep(for: .milliseconds(450))
        try await settle()
        #expect(controller.cardFrame.height > before, "expanding the device list should make the card taller")
        try verifyCard("expanded", controller: controller, visible: visible, expectedTop: initialTop, expectedPanelFrame: initialPanelFrame)

        // Click again to collapse it and verify smooth return with zero top jump.
        try clickHeader(of: panel)
        try await settle()
        try await Task.sleep(for: .milliseconds(450))
        try await settle()
        #expect(abs(controller.cardFrame.height - before) < 1, "collapsing should return card to its original height")
        try verifyCard(
            "collapsed",
            controller: controller,
            visible: visible,
            expectedTop: initialTop,
            expectedPanelFrame: initialPanelFrame
        )
    }

    private func clickHeader(of panel: NSPanel) throws {
        let headerPoint = NSPoint(
            x: panel.frame.width / 2,
            y: panel.frame.height - MixerPanelController.topMargin - 32
        )
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(NSEvent.mouseEvent(
                with: type, location: headerPoint, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ))
            panel.sendEvent(event)
        }
    }

    @Test func appListShrinksWhenScreenSpaceIsTight() async throws {
        let screen = try #require(NSScreen.main)
        let visible = screen.visibleFrame
        let model = try MixerModel(defaults: #require(UserDefaults(suiteName: "panel.\(UUID())")))
        model.completeOnboarding()
        model.output.setPreview(deviceName: "Speakers", volume: 0.5)
        model.input.setPreview(deviceName: "Microphone", volume: 0.5)
        model.apps = (1 ... 12).map { previewItem("App \($0)") }

        // Only ~400 points of room below the icon.
        let iconWindow = NSWindow(
            contentRect: NSRect(x: visible.maxX - 200, y: visible.minY + 410, width: 30, height: 24),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        let icon = NSButton(frame: NSRect(x: 0, y: 0, width: 30, height: 24))
        iconWindow.contentView = icon
        iconWindow.orderFront(nil)
        defer { iconWindow.orderOut(nil) }

        let controller = MixerPanelController(model: model)
        controller.anchor = { icon }
        controller.show()
        defer { controller.close() }
        try await settle()

        let card = controller.cardFrame
        #expect(card.minY >= visible.minY - 0.5, "bottom \(card.minY) below screen \(visible.minY)")
        #expect(card.maxY <= visible.minY + 410, "top \(card.maxY) above the icon")
        #expect(card.height <= 400, "card \(card.height) should shrink to fit available room")
    }
}
