import XCTest
import AppKit
import HaloCore
@testable import HaloUI

/// Verifies that the profile tab strip corridor threshold follows the session
/// layout envelope (`max(wheelVisibleOuterRadius, envelopeVisibleOuterRadius)`)
/// so a single-ring wheel inside a multi-ring session envelope keeps its
/// forgiving 12/6 o'clock hover cushion all the way to the envelope rim where
/// `ProfileTabBar` actually sits.
@MainActor
final class EnvelopeProfileStripCorridorTests: XCTestCase {

    private func withDefaultLiveGeometry(_ body: () throws -> Void) rethrows {
        let prefs = AppPreferences.shared
        let previous = (prefs.haloDiameter, prefs.iconSize, prefs.iconRadius, prefs.panelScale)
        defer {
            prefs.haloDiameter = previous.0
            prefs.iconSize = previous.1
            prefs.iconRadius = previous.2
            prefs.panelScale = previous.3
        }
        prefs.haloDiameter = AppPreferences.defaultHaloDiameter
        prefs.iconSize = AppPreferences.defaultIconSize
        prefs.iconRadius = prefs.defaultIconRadius
        prefs.panelScale = 1.0
        try body()
    }

    // MARK: - profileStripCorridorRadius

    func test_profileStripCorridorRadius_singleEqualsEnvelopeAndMultiRingElevates() {
        withDefaultLiveGeometry {
            let single8 = RadialGeometry.liveRingLayout(slotCount: 8)
            let dual20 = RadialGeometry.liveRingLayout(slotCount: 20)
            let triple30 = RadialGeometry.liveRingLayout(slotCount: 30)

            XCTAssertGreaterThan(dual20.visibleOuterRadius, single8.visibleOuterRadius)
            XCTAssertGreaterThan(triple30.visibleOuterRadius, single8.visibleOuterRadius)

            // Single == envelope preserves the exact single-ring outer radius.
            XCTAssertEqual(
                RadialGeometry.profileStripCorridorRadius(
                    wheelVisibleOuterRadius: single8.visibleOuterRadius,
                    envelopeVisibleOuterRadius: single8.visibleOuterRadius
                ),
                single8.visibleOuterRadius
            )

            // Single + 2-ring envelope elevates to the 2-ring outer radius.
            XCTAssertEqual(
                RadialGeometry.profileStripCorridorRadius(
                    wheelVisibleOuterRadius: single8.visibleOuterRadius,
                    envelopeVisibleOuterRadius: dual20.visibleOuterRadius
                ),
                dual20.visibleOuterRadius
            )

            // Single + 3-ring envelope elevates to the 3-ring outer radius.
            XCTAssertEqual(
                RadialGeometry.profileStripCorridorRadius(
                    wheelVisibleOuterRadius: single8.visibleOuterRadius,
                    envelopeVisibleOuterRadius: triple30.visibleOuterRadius
                ),
                triple30.visibleOuterRadius
            )

            // Symmetric defensive guarantee: if wheel somehow exceeds envelope, max wins.
            XCTAssertEqual(
                RadialGeometry.profileStripCorridorRadius(
                    wheelVisibleOuterRadius: dual20.visibleOuterRadius,
                    envelopeVisibleOuterRadius: single8.visibleOuterRadius
                ),
                dual20.visibleOuterRadius
            )
        }
    }

    func test_profileStripCorridorRadius_sanitizesInvalidInputs() {
        let invalid: [CGFloat] = [-100, -0.001, 0, .nan, .infinity, -.infinity]

        for bad in invalid {
            XCTAssertEqual(
                RadialGeometry.profileStripCorridorRadius(
                    wheelVisibleOuterRadius: bad,
                    envelopeVisibleOuterRadius: 210
                ),
                210,
                "invalid wheel=\(bad) should fall back to valid envelope"
            )
            XCTAssertEqual(
                RadialGeometry.profileStripCorridorRadius(
                    wheelVisibleOuterRadius: 160,
                    envelopeVisibleOuterRadius: bad
                ),
                160,
                "invalid envelope=\(bad) should fall back to valid wheel"
            )
            for otherBad in invalid {
                XCTAssertEqual(
                    RadialGeometry.profileStripCorridorRadius(
                        wheelVisibleOuterRadius: bad,
                        envelopeVisibleOuterRadius: otherBad
                    ),
                    0,
                    "both invalid wheel=\(bad) envelope=\(otherBad) must return 0"
                )
            }
        }
    }

    // MARK: - isInProfileStripCorridor with multi-ring envelopes

    func test_isInProfileStripCorridor_8SlotInMultiRingEnvelope_preservesBufferAndReleasesPastEnvelope() {
        withDefaultLiveGeometry {
            let single8 = RadialGeometry.liveRingLayout(slotCount: 8)
            for envelopeSlots in [20, 30] {
                let envelopeLayout = RadialGeometry.liveRingLayout(slotCount: envelopeSlots)
                let corridorRadius = RadialGeometry.profileStripCorridorRadius(
                    wheelVisibleOuterRadius: single8.visibleOuterRadius,
                    envelopeVisibleOuterRadius: envelopeLayout.visibleOuterRadius
                )
                XCTAssertEqual(corridorRadius, envelopeLayout.visibleOuterRadius, "envelope=\(envelopeSlots)")

                let gap = envelopeLayout.visibleOuterRadius - single8.visibleOuterRadius
                if envelopeSlots >= 30 {
                    XCTAssertGreaterThan(gap, 60, "expected >60pt gap between 8-slot and \(envelopeSlots)-slot rims")
                } else {
                    XCTAssertGreaterThan(gap, 35, "expected >35pt gap between 8-slot and \(envelopeSlots)-slot rims")
                }

                // Points beyond the single-ring rim up to just inside the envelope rim
                // (3–40pt for 20-slot 2-ring, 3–60pt for 30-slot 3-ring) must NOT be
                // classified as profile-strip corridor on either 12 o'clock or 6 o'clock.
                let offsets: [CGFloat] = ([3, 12, 24, 40, 60] as [CGFloat]).filter { $0 < gap - 0.5 } + [gap - 1]
                for offset in offsets {
                    let y = single8.visibleOuterRadius + offset
                    XCTAssertLessThan(y, corridorRadius)

                    for topStripAnchor in [SummonEdgeAnchor.none, .bottom] {
                        XCTAssertFalse(
                            RadialGeometry.isInProfileStripCorridor(
                                centeredPoint: CGPoint(x: 0, y: y),
                                edgeAnchor: topStripAnchor,
                                visibleOuterRadius: corridorRadius,
                                profileCount: 3
                            ),
                            "envelope=\(envelopeSlots) anchor=\(topStripAnchor) 12 o'clock +\(offset)pt must stay hoverable"
                        )
                    }

                    XCTAssertFalse(
                        RadialGeometry.isInProfileStripCorridor(
                            centeredPoint: CGPoint(x: 0, y: -y),
                            edgeAnchor: .top,
                            visibleOuterRadius: corridorRadius,
                            profileCount: 3
                        ),
                        "envelope=\(envelopeSlots) anchor=.top 6 o'clock +\(offset)pt must stay hoverable"
                    )
                }

                // Just past the envelope outer radius toward ProfileTabBar IS corridor.
                for pastOffset: CGFloat in [0.5, 4, 24] {
                    let pastY = envelopeLayout.visibleOuterRadius + pastOffset
                    for topStripAnchor in [SummonEdgeAnchor.none, .bottom] {
                        XCTAssertTrue(
                            RadialGeometry.isInProfileStripCorridor(
                                centeredPoint: CGPoint(x: 0, y: pastY),
                                edgeAnchor: topStripAnchor,
                                visibleOuterRadius: corridorRadius,
                                profileCount: 3
                            ),
                            "envelope=\(envelopeSlots) anchor=\(topStripAnchor) past envelope +\(pastOffset)pt must be corridor"
                        )
                        // Opposite side never triggers corridor.
                        XCTAssertFalse(
                            RadialGeometry.isInProfileStripCorridor(
                                centeredPoint: CGPoint(x: 0, y: -pastY),
                                edgeAnchor: topStripAnchor,
                                visibleOuterRadius: corridorRadius,
                                profileCount: 3
                            )
                        )
                    }

                    XCTAssertTrue(
                        RadialGeometry.isInProfileStripCorridor(
                            centeredPoint: CGPoint(x: 0, y: -pastY),
                            edgeAnchor: .top,
                            visibleOuterRadius: corridorRadius,
                            profileCount: 3
                        ),
                        "envelope=\(envelopeSlots) anchor=.top past envelope -\(pastOffset)pt must be corridor"
                    )
                    XCTAssertFalse(
                        RadialGeometry.isInProfileStripCorridor(
                            centeredPoint: CGPoint(x: 0, y: pastY),
                            edgeAnchor: .top,
                            visibleOuterRadius: corridorRadius,
                            profileCount: 3
                        )
                    )
                }

                // Single profile hides the tab bar, so corridor is ALWAYS false everywhere.
                let probeYs: [CGFloat] = [
                    single8.visibleOuterRadius + 10,
                    envelopeLayout.visibleOuterRadius,
                    envelopeLayout.visibleOuterRadius + 1,
                    envelopeLayout.visibleOuterRadius + 40,
                ]
                for anchor in [SummonEdgeAnchor.none, .top, .bottom] {
                    for probeY in probeYs {
                        XCTAssertFalse(
                            RadialGeometry.isInProfileStripCorridor(
                                centeredPoint: CGPoint(x: 0, y: probeY),
                                edgeAnchor: anchor,
                                visibleOuterRadius: corridorRadius,
                                profileCount: 1
                            )
                        )
                        XCTAssertFalse(
                            RadialGeometry.isInProfileStripCorridor(
                                centeredPoint: CGPoint(x: 0, y: -probeY),
                                edgeAnchor: anchor,
                                visibleOuterRadius: corridorRadius,
                                profileCount: 1
                            )
                        )
                    }
                }
            }
        }
    }

    // MARK: - End-to-end HaloWindow.updateHoverFromCursor

    func test_haloWindow_updateHoverFromCursor_8SlotIn24SlotEnvelope() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")

        withDefaultLiveGeometry {
            _ = NSApplication.shared
            NSApp.setActivationPolicy(.accessory)

            let state = HaloState()
            state.profilePills = [
                ProfilePill(id: GridProfile.id, name: "ALL", tint: nil),
                ProfilePill(id: UUID(), name: "Default", tint: nil),
                ProfilePill(id: UUID(), name: "Open Apps", tint: nil),
            ]
            state.activeProfileID = state.profilePills[1].id
            state.slotCount = 8
            state.layoutEnvelopeSlotCount = 24
            state.phase = .idle
            state.edgeAnchor = .none

            let singleLayout = RadialGeometry.liveRingLayout(slotCount: 8)
            let envelopeLayout = RadialGeometry.liveRingLayout(slotCount: 24)
            XCTAssertGreaterThan(envelopeLayout.visibleOuterRadius, singleLayout.visibleOuterRadius)
            XCTAssertLessThan(envelopeLayout.visibleOuterRadius, singleLayout.reachRadius)

            let window = HaloWindow(state: state)
            let side = envelopeLayout.totalDiameter * state.wheelScale
            let frame = NSRect(x: 320, y: 180, width: side, height: side)
            window.panel.setFrame(frame, display: false)
            window.panel.orderFrontRegardless()
            addTeardownBlock { window.panel.orderOut(nil) }

            let center = CGPoint(x: frame.midX, y: frame.midY)

            // 1. Inside the 12 o'clock buffer zone outside the 8-slot visible rim
            //    but still inside the 24-slot envelope outer radius -> slot 0 stays hovered.
            let bufferY1 = singleLayout.visibleOuterRadius + 10
            let bufferY2 = envelopeLayout.visibleOuterRadius - 2
            XCTAssertLessThan(bufferY1, bufferY2)

            window.updateHover(forScreenCursor: CGPoint(x: center.x, y: center.y + bufferY1))
            XCTAssertEqual(state.phase, .hovering(0))

            window.updateHover(forScreenCursor: CGPoint(x: center.x, y: center.y + bufferY2))
            XCTAssertEqual(state.phase, .hovering(0))

            // 2. Once past the envelope outer radius toward the top profile strip
            //    (even while still inside singleLayout.reachRadius) -> transitions to .idle.
            let corridorY = envelopeLayout.visibleOuterRadius + 4
            XCTAssertLessThan(corridorY, singleLayout.reachRadius)
            window.updateHover(forScreenCursor: CGPoint(x: center.x, y: center.y + corridorY))
            XCTAssertEqual(state.phase, .idle)

            // 3. Top-anchored panel flips the strip to 6 o'clock (slot 4).
            state.edgeAnchor = .top
            window.updateHover(forScreenCursor: CGPoint(x: center.x, y: center.y - bufferY2))
            XCTAssertEqual(state.phase, .hovering(4))

            window.updateHover(forScreenCursor: CGPoint(x: center.x, y: center.y - corridorY))
            XCTAssertEqual(state.phase, .idle)

            // 4. Single profile hides the strip completely -> corridor never drops hover.
            state.edgeAnchor = .none
            state.profilePills = [ProfilePill(id: UUID(), name: "Only", tint: nil)]
            window.updateHover(forScreenCursor: CGPoint(x: center.x, y: center.y + corridorY))
            XCTAssertEqual(state.phase, .hovering(0))
        }
    }
}
