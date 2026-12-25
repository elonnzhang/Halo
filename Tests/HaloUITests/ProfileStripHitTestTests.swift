import XCTest
import AppKit
import SwiftUI
@testable import HaloUI

/// The wheel's profile strip lives inside RadialView's hit-test shape. A wide
/// strip (ALL, ALL-New and several profiles) reaches past the circle inscribed
/// in the panel; every pill, including those outermost ones, must still get
/// its own tap. Positions come from a bare `ProfileTabBar`, so the test needs
/// no knowledge of the strip's layout.
@MainActor
final class ProfileStripHitTestTests: XCTestCase {
    private final class TestPanel: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
    }

    private final class TapRecorder {
        var last: String?
    }

    /// Points from the panel top: 38pt strip padding plus half of the capsule.
    private let stripRow: CGFloat = 55
    private let names = ["ALL", "Default", "默认", "日常", "开发", "Profile 5", "Profile 6", "Profile 7"]

    private func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    private func host(_ root: AnyView, side: CGFloat) -> NSPanel {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let panel = TestPanel(contentRect: NSRect(x: 200, y: 200, width: side, height: side),
                              styleMask: [.borderless, .nonactivatingPanel],
                              backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        let view = NSHostingView(rootView: root)
        view.frame = NSRect(x: 0, y: 0, width: side, height: side)
        view.autoresizingMask = [.width, .height]
        panel.contentView = view
        panel.orderFrontRegardless()
        panel.makeKey()
        view.layoutSubtreeIfNeeded()
        spin(0.6)
        addTeardownBlock { panel.orderOut(nil) }
        return panel
    }

    private func click(_ panel: NSPanel, x: CGFloat, side: CGFloat) {
        let point = CGPoint(x: x, y: side - stripRow)
        func event(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                               timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: panel.windowNumber, context: nil,
                               eventNumber: 0, clickCount: 1,
                               pressure: type == .leftMouseDown ? 1 : 0)!
        }
        panel.sendEvent(event(.mouseMoved)); spin(0.004)
        panel.sendEvent(event(.leftMouseDown)); spin(0.004)
        panel.sendEvent(event(.leftMouseUp)); spin(0.006)
    }

    func test_everyPill_receivesItsTap_insideRadialView() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        let side = HaloUI.Geometry.scaledTotalDiameter
        let pills = names.enumerated().map { index, name in
            ProfilePill(id: index == 0 ? GridProfile.id : UUID(), name: name, tint: nil)
        }
        let nameByID = Dictionary(uniqueKeysWithValues: pills.map { ($0.id, $0.name) })
        let recorder = TapRecorder()

        // Positive control: a bare strip taps every pill along the row, which
        // gives each pill's horizontal extent.
        let bare = ProfileTabBar(pills: pills, activeID: pills[6].id,
                                 onSwitch: { recorder.last = nameByID[$0] })
            .padding(.top, 38)
            .frame(width: side, height: side, alignment: .top)
        let barePanel = host(AnyView(bare), side: side)
        var extents: [String: ClosedRange<CGFloat>] = [:]
        for x in stride(from: CGFloat(0), through: side, by: 6) {
            recorder.last = nil
            click(barePanel, x: x, side: side)
            if let name = recorder.last {
                extents[name] = min(extents[name]?.lowerBound ?? x, x)...max(extents[name]?.upperBound ?? x, x)
            }
        }
        barePanel.orderOut(nil)
        XCTAssertEqual(Set(extents.keys), Set(names), "bare strip should tap every pill (harness check)")

        let state = HaloState()
        state.profilePills = pills
        state.activeProfileID = pills[6].id
        state.phase = .idle
        state.summonProgress = 1
        state.dismissProgress = 0
        state.onSwitchProfile = { recorder.last = nameByID[$0] }
        let wheelPanel = host(AnyView(RadialView(state: state)), side: side)

        var missed: [String] = []
        for name in names {
            guard let extent = extents[name] else { continue }
            recorder.last = nil
            click(wheelPanel, x: (extent.lowerBound + extent.upperBound) / 2, side: side)
            if recorder.last != name { missed.append(name) }
        }
        XCTAssertTrue(missed.isEmpty, "pills that never received a tap inside RadialView: \(missed)")
    }

    func test_envelopeCanvas_keepsPanelFrameAndTabRowFixedAcrossSingleAndDualRing() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        let screen = try XCTUnwrap(NSScreen.main)

        let state = HaloState()
        state.profilePills = [
            ProfilePill(id: UUID(), name: "Dock Apps", tint: nil),
            ProfilePill(id: UUID(), name: "Default", tint: nil),
        ]
        state.activeProfileID = state.profilePills[1].id
        state.slotCount = 8
        state.layoutEnvelopeSlotCount = 18

        let window = HaloWindow(state: state)
        addTeardownBlock { window.dismiss(animated: false) }

        let anchor = CGPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY)
        window.summon(at: anchor)
        spin(0.15)
        let singleRingFrame = window.panel.frame

        // Switch from 8-slot single ring to 18-slot dual ring under the same envelope.
        state.slotCount = 18
        spin(0.15)
        let dualRingFrame = window.panel.frame

        XCTAssertEqual(dualRingFrame.origin.x, singleRingFrame.origin.x, accuracy: 0.5)
        XCTAssertEqual(dualRingFrame.origin.y, singleRingFrame.origin.y, accuracy: 0.5)
        XCTAssertEqual(dualRingFrame.width, singleRingFrame.width, accuracy: 0.5)
        XCTAssertEqual(dualRingFrame.height, singleRingFrame.height, accuracy: 0.5)

        // Gesture hit-test on an 8-slot single ring centred inside an 18-slot envelope
        // canvas must still map dead-centre to nil (deadzone) and 12 o'clock icon to slot 0.
        let singleLayout = RadialGeometry.liveRingLayout(slotCount: 8)
        let envelopeLayout = RadialGeometry.liveRingLayout(slotCount: 18)
        let canvas = envelopeLayout.totalDiameter
        let deadCenter = CGPoint(x: canvas / 2, y: canvas / 2)
        XCTAssertNil(
            singleLayout.sectorIndex(
                forGestureLocation: deadCenter,
                panelScale: 1.0,
                outerReachRadius: singleLayout.reachRadius,
                canvasDiameter: canvas
            )
        )
        let topSlotPoint = CGPoint(x: canvas / 2, y: canvas / 2 - singleLayout.rings[0].iconRadius)
        XCTAssertEqual(
            singleLayout.sectorIndex(
                forGestureLocation: topSlotPoint,
                panelScale: 1.0,
                outerReachRadius: singleLayout.reachRadius,
                canvasDiameter: canvas
            ),
            0
        )
    }
}
