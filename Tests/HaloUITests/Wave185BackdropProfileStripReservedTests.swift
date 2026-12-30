import XCTest
import CoreGraphics
import HaloCore
@testable import HaloUI

final class Wave185BackdropProfileStripReservedTests: XCTestCase {
    private let accuracy: CGFloat = 0.001

    private func makeWideProfilePills() -> [ProfilePill] {
        [
            ProfilePill(id: UUID(), name: "Workspace Alpha", tint: nil),
            ProfilePill(id: UUID(), name: "Engineering", tint: nil),
            ProfilePill(id: UUID(), name: "Design Studio", tint: nil),
            ProfilePill(id: UUID(), name: "Research Notes", tint: nil),
            ProfilePill(id: UUID(), name: "Communications", tint: nil),
            ProfilePill(id: GridProfile.id, name: "ALL", tint: nil),
        ]
    }

    // MARK: - StudioBackdropGeometry.profileStripReservedFrame guards

    func test_profileStripReservedFrame_returnsNilForSingleOrEmptyPillsAndInvalidGeometry() {
        let validPanel = CGRect(x: 400, y: 120, width: 580, height: 580)
        let twoPills = [
            ProfilePill(id: UUID(), name: "Default", tint: nil),
            ProfilePill(id: UUID(), name: "Work", tint: nil),
        ]

        XCTAssertNil(StudioBackdropGeometry.profileStripReservedFrame(
            forPanelFrame: validPanel,
            canvasDiameter: 580,
            wheelScale: 1.0,
            profilePills: [],
            edgeAnchor: .none,
            visibleBounds: nil
        ))
        XCTAssertNil(StudioBackdropGeometry.profileStripReservedFrame(
            forPanelFrame: validPanel,
            canvasDiameter: 580,
            wheelScale: 1.0,
            profilePills: [twoPills[0]],
            edgeAnchor: .none,
            visibleBounds: nil
        ))

        let badPanels: [CGRect] = [
            .null,
            .infinite,
            .zero,
            CGRect(x: CGFloat.nan, y: 100, width: 580, height: 580),
            CGRect(x: 100, y: 100, width: -580, height: 580),
        ]
        for bad in badPanels {
            XCTAssertNil(StudioBackdropGeometry.profileStripReservedFrame(
                forPanelFrame: bad,
                canvasDiameter: 580,
                wheelScale: 1.0,
                profilePills: twoPills,
                edgeAnchor: .none,
                visibleBounds: nil
            ))
        }

        for badScalar: CGFloat in [0, -1, .nan, .infinity, -.infinity] {
            XCTAssertNil(StudioBackdropGeometry.profileStripReservedFrame(
                forPanelFrame: validPanel,
                canvasDiameter: badScalar,
                wheelScale: 1.0,
                profilePills: twoPills,
                edgeAnchor: .none,
                visibleBounds: nil
            ))
            XCTAssertNil(StudioBackdropGeometry.profileStripReservedFrame(
                forPanelFrame: validPanel,
                canvasDiameter: 580,
                wheelScale: badScalar,
                profilePills: twoPills,
                edgeAnchor: .none,
                visibleBounds: nil
            ))
        }
    }

    // MARK: - Exact Cocoa screen-space placement (wide strip, scales, edge anchors, clamped viewports)

    func test_profileStripReservedFrame_wideStripExceedsDiscWidthAndMatchesVerticalBandAcrossAnchors() throws {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 820)
        let discDiameter: CGFloat = 380
        let canvasDiameter: CGFloat = 580
        let pills = makeWideProfilePills()

        for scale: CGFloat in [1.0, 1.25] {
            let panelSide = canvasDiameter * scale
            let panelFrame = CGRect(
                x: visible.midX - panelSide / 2,
                y: visible.midY - panelSide / 2,
                width: panelSide,
                height: panelSide
            )
            let expectedHRange = try XCTUnwrap(
                RadialGeometry.profileStripHorizontalBounds(
                    pills: pills,
                    canvasDiameter: canvasDiameter,
                    visibleBounds: nil,
                    edgeMargin: 8,
                    approachPadding: 0
                )
            )
            XCTAssertGreaterThan(
                expectedHRange.upperBound - expectedHRange.lowerBound,
                discDiameter,
                "wide profile strip must extend beyond the wheel disc diameter"
            )

            for anchor: SummonEdgeAnchor in [.none, .bottom, .top] {
                let discReserved = StudioBackdropGeometry.visibleReservedFrame(
                    forPanelFrame: panelFrame,
                    discDiameter: discDiameter,
                    wheelScale: scale,
                    hasProfileStrip: true,
                    edgeAnchor: anchor,
                    canvasDiameter: canvasDiameter,
                    visibleBounds: nil
                )
                let stripFrame = try XCTUnwrap(
                    StudioBackdropGeometry.profileStripReservedFrame(
                        forPanelFrame: panelFrame,
                        canvasDiameter: canvasDiameter,
                        wheelScale: scale,
                        profilePills: pills,
                        edgeAnchor: anchor,
                        visibleBounds: nil
                    )
                )

                XCTAssertEqual(stripFrame.minX, panelFrame.midX + expectedHRange.lowerBound * scale, accuracy: accuracy)
                XCTAssertEqual(stripFrame.maxX, panelFrame.midX + expectedHRange.upperBound * scale, accuracy: accuracy)
                XCTAssertGreaterThan(stripFrame.width, discReserved.width, "strip must be wider than disc-only reserved rect")
                XCTAssertEqual(stripFrame.height, 36 * scale, accuracy: accuracy)

                if anchor == .top {
                    // Below wheel in Cocoa y-up: bottom edge aligns with discReserved.minY.
                    XCTAssertEqual(stripFrame.minY, discReserved.minY, accuracy: accuracy)
                    XCTAssertEqual(stripFrame.maxY, discReserved.minY + 36 * scale, accuracy: accuracy)
                } else {
                    // Above wheel in Cocoa y-up: top edge aligns with discReserved.maxY.
                    XCTAssertEqual(stripFrame.maxY, discReserved.maxY, accuracy: accuracy)
                    XCTAssertEqual(stripFrame.minY, discReserved.maxY - 36 * scale, accuracy: accuracy)
                }

                let geo = StudioBackdropGeometry(
                    wheelFrame: panelFrame,
                    reservedFrame: discReserved,
                    profileStripReservedFrame: stripFrame,
                    screenFrame: screen,
                    visibleFrame: visible
                )
                XCTAssertEqual(geo.reservedRects.count, 2)
                XCTAssertEqual(geo.reservedRects[0], geo.reserved)
                XCTAssertEqual(geo.reservedRects[1].minX, stripFrame.minX - visible.minX, accuracy: accuracy)
                XCTAssertEqual(geo.reservedRects[1].minY, visible.maxY - stripFrame.maxY, accuracy: accuracy)
                XCTAssertEqual(geo.reservedRects[1].width, stripFrame.width, accuracy: accuracy)
                XCTAssertEqual(geo.reservedRects[1].height, stripFrame.height, accuracy: accuracy)
            }
        }
    }

    @MainActor
    func test_profileStripReservedFrame_clampedViewport_1280x720At135Percent_matchesRadialViewStrip() throws {
        let visible = CGRect(x: 0, y: 0, width: 1280, height: 720)
        let discDiameter: CGFloat = 380
        let canvasDiameter: CGFloat = 660
        let wheelScale: CGFloat = 1.35
        let panelSide = canvasDiameter * wheelScale
        let panelFrame = CGRect(
            x: visible.midX - panelSide / 2,
            y: visible.midY - panelSide / 2,
            width: panelSide,
            height: panelSide
        )
        let pills = makeWideProfilePills()
        let visibleBounds = try XCTUnwrap(
            HaloWindow.visibleCanvasBounds(
                visibleFrame: visible,
                panelFrame: panelFrame,
                wheelScale: wheelScale,
                canvasDiameter: canvasDiameter
            )
        )

        for anchor: SummonEdgeAnchor in [.none, .top] {
            let discReserved = StudioBackdropGeometry.visibleReservedFrame(
                forPanelFrame: panelFrame,
                discDiameter: discDiameter,
                wheelScale: wheelScale,
                hasProfileStrip: true,
                edgeAnchor: anchor,
                canvasDiameter: canvasDiameter,
                visibleBounds: visibleBounds
            )
            let stripFrame = try XCTUnwrap(
                StudioBackdropGeometry.profileStripReservedFrame(
                    forPanelFrame: panelFrame,
                    canvasDiameter: canvasDiameter,
                    wheelScale: wheelScale,
                    profilePills: pills,
                    edgeAnchor: anchor,
                    visibleBounds: visibleBounds
                )
            )
            XCTAssertEqual(stripFrame.height, 36 * wheelScale, accuracy: accuracy)
            if anchor == .top {
                XCTAssertEqual(stripFrame.minY, discReserved.minY, accuracy: accuracy)
                XCTAssertEqual(stripFrame.minY - visible.minY, 8 * wheelScale, accuracy: accuracy)
            } else {
                XCTAssertEqual(stripFrame.maxY, discReserved.maxY, accuracy: accuracy)
                XCTAssertEqual(visible.maxY - stripFrame.maxY, 8 * wheelScale, accuracy: accuracy)
            }
        }
    }

    // MARK: - DwellWidget avoidance against wide & horizontally edge-clamped ProfileTabBar

    func test_dwellWidgets_avoidWideProfileStripWingOutsideDiscReservedRect() throws {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 820)
        let area = CGRect(origin: .zero, size: visible.size)
        let discDiameter: CGFloat = 380
        let canvasDiameter: CGFloat = 580
        let wheelScale: CGFloat = 1.0
        let panelFrame = CGRect(
            x: visible.midX - canvasDiameter / 2,
            y: visible.midY - canvasDiameter / 2,
            width: canvasDiameter,
            height: canvasDiameter
        )
        let pills = makeWideProfilePills()

        let discReserved = StudioBackdropGeometry.visibleReservedFrame(
            forPanelFrame: panelFrame,
            discDiameter: discDiameter,
            wheelScale: wheelScale,
            hasProfileStrip: true,
            edgeAnchor: .none,
            canvasDiameter: canvasDiameter,
            visibleBounds: nil
        )
        let stripFrame = try XCTUnwrap(
            StudioBackdropGeometry.profileStripReservedFrame(
                forPanelFrame: panelFrame,
                canvasDiameter: canvasDiameter,
                wheelScale: wheelScale,
                profilePills: pills,
                edgeAnchor: .none,
                visibleBounds: nil
            )
        )
        let geo = StudioBackdropGeometry(
            wheelFrame: panelFrame,
            reservedFrame: discReserved,
            profileStripReservedFrame: stripFrame,
            screenFrame: screen,
            visibleFrame: visible
        )
        let stripInVisible = geo.reservedRects[1]

        // Place a clock right on the protruding right wing of the wide ProfileTabBar
        // (outside the 380pt disc's 8pt safety margin, directly overlapping the strip wing).
        let clockSize = CGSize(width: 166, height: 72)
        let desiredOrigin = CGPoint(
            x: geo.reserved.maxX + 14,
            y: stripInVisible.midY - clockSize.height / 2
        )
        let preferredFrame = CGRect(origin: desiredOrigin, size: clockSize)
        XCTAssertFalse(
            geo.reserved.insetBy(dx: -8, dy: -8).intersects(preferredFrame),
            "test precondition: preferred clock frame must sit outside disc-only reserved rect"
        )
        XCTAssertTrue(
            stripInVisible.intersects(preferredFrame),
            "test precondition: preferred clock frame must overlap the wide ProfileTabBar wing"
        )

        let clockWidget = StudioGeometry.normalizedWidget(
            StudioTheme.Widget(x: 0.5, y: 0.5),
            forFrame: preferredFrame,
            in: area
        )

        // Old single-rect avoidance lets the clock overlap the protruding ProfileTabBar wing.
        let legacyFrame = try XCTUnwrap(
            StudioGeometry.widget(clockWidget, size: clockSize, in: area, avoiding: [geo.reserved])
        )
        XCTAssertTrue(
            legacyFrame.intersects(stripInVisible),
            "legacy disc-only obstacle would leave the clock overlapping the wide ProfileTabBar"
        )

        // New multi-obstacle avoidance relocates the clock clear of BOTH the disc AND the strip.
        let fixedClockFrame = try XCTUnwrap(
            StudioGeometry.widget(clockWidget, size: clockSize, in: area, avoiding: geo.reservedRects)
        )
        for obstacle in geo.reservedRects {
            XCTAssertFalse(
                obstacle.insetBy(dx: -8, dy: -8).intersects(fixedClockFrame),
                "clock must clear every reserved rect including wide ProfileTabBar"
            )
        }

        // Agent pill also avoids both reserved rects AND the relocated clock.
        let agentSize = CGSize(width: 214, height: 54)
        let agentWidget = StudioGeometry.normalizedWidget(
            StudioTheme.Widget(x: 0.5, y: 0.5),
            forFrame: CGRect(origin: desiredOrigin, size: agentSize),
            in: area
        )
        let fixedAgentFrame = try XCTUnwrap(
            StudioGeometry.widget(
                agentWidget,
                size: agentSize,
                in: area,
                avoiding: geo.reservedRects + [fixedClockFrame]
            )
        )
        for obstacle in geo.reservedRects + [fixedClockFrame] {
            XCTAssertFalse(
                obstacle.insetBy(dx: -8, dy: -8).intersects(fixedAgentFrame),
                "agent pill must clear disc, wide ProfileTabBar, and clock"
            )
        }
    }

    @MainActor
    func test_dwellWidgets_avoidHorizontallyEdgeClampedProfileStripNearLeftAndRightScreenEdges() throws {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 820)
        let area = CGRect(origin: .zero, size: visible.size)
        let discDiameter: CGFloat = 380
        let canvasDiameter: CGFloat = 580
        let wheelScale: CGFloat = 1.0
        let pills = makeWideProfilePills()

        let edgeCases: [(name: String, anchor: CGPoint, expectShiftedRight: Bool)] = [
            ("left-edge", CGPoint(x: visible.minX + 10, y: visible.midY), true),
            ("right-edge", CGPoint(x: visible.maxX - 10, y: visible.midY), false),
        ]

        for edgeCase in edgeCases {
            let placement = RadialPanelFrame.placement(
                forAnchor: edgeCase.anchor,
                in: visible,
                panelSize: canvasDiameter * wheelScale,
                discSize: discDiameter * wheelScale
            )
            let visibleBounds = try XCTUnwrap(
                HaloWindow.visibleCanvasBounds(
                    visibleFrame: visible,
                    panelFrame: placement.frame,
                    wheelScale: wheelScale,
                    canvasDiameter: canvasDiameter
                ),
                "\(edgeCase.name) placement must clip panel overhang"
            )
            let discReserved = StudioBackdropGeometry.visibleReservedFrame(
                forPanelFrame: placement.frame,
                discDiameter: discDiameter,
                wheelScale: wheelScale,
                hasProfileStrip: true,
                edgeAnchor: placement.edgeAnchor,
                canvasDiameter: canvasDiameter,
                visibleBounds: visibleBounds
            )
            let stripFrame = try XCTUnwrap(
                StudioBackdropGeometry.profileStripReservedFrame(
                    forPanelFrame: placement.frame,
                    canvasDiameter: canvasDiameter,
                    wheelScale: wheelScale,
                    profilePills: pills,
                    edgeAnchor: placement.edgeAnchor,
                    visibleBounds: visibleBounds
                )
            )

            if edgeCase.expectShiftedRight {
                XCTAssertGreaterThan(
                    stripFrame.maxX,
                    discReserved.maxX + 40,
                    "left-edge clamped strip must protrude rightward past the disc"
                )
            } else {
                XCTAssertLessThan(
                    stripFrame.minX,
                    discReserved.minX - 40,
                    "right-edge clamped strip must protrude leftward past the disc"
                )
            }

            let geo = StudioBackdropGeometry(
                wheelFrame: placement.frame,
                reservedFrame: discReserved,
                profileStripReservedFrame: stripFrame,
                screenFrame: screen,
                visibleFrame: visible
            )
            let stripInVisible = geo.reservedRects[1]

            let clockSize = CGSize(width: 166, height: 72)
            let targetX: CGFloat = edgeCase.expectShiftedRight
                ? (geo.reserved.maxX + 12)
                : (geo.reserved.minX - 12 - clockSize.width)
            let preferredFrame = CGRect(
                x: targetX,
                y: stripInVisible.midY - clockSize.height / 2,
                width: clockSize.width,
                height: clockSize.height
            )
            XCTAssertFalse(geo.reserved.insetBy(dx: -8, dy: -8).intersects(preferredFrame))
            XCTAssertTrue(stripInVisible.intersects(preferredFrame))

            let widget = StudioGeometry.normalizedWidget(
                StudioTheme.Widget(x: 0.5, y: 0.5),
                forFrame: preferredFrame,
                in: area
            )
            let resolved = try XCTUnwrap(
                StudioGeometry.widget(widget, size: clockSize, in: area, avoiding: geo.reservedRects)
            )
            for obstacle in geo.reservedRects {
                XCTAssertFalse(
                    obstacle.insetBy(dx: -8, dy: -8).intersects(resolved),
                    "\(edgeCase.name): resolved clock must avoid edge-clamped ProfileTabBar"
                )
            }
        }
    }

    // MARK: - StudioWidgets initializer backward compatibility & multi-obstacle storage

    @MainActor
    func test_studioWidgets_avoidingAndAvoidingObstaclesInitializersPopulateBlockedList() {
        let activity = StudioActivity()
        let theme = StudioTheme()
        let rectA = CGRect(x: 100, y: 100, width: 380, height: 380)
        let rectB = CGRect(x: 40, y: 60, width: 500, height: 36)

        let single = StudioWidgets(theme: theme, activity: activity, avoiding: rectA)
        XCTAssertEqual(single.blocked, [rectA])

        let multi = StudioWidgets(theme: theme, activity: activity, avoidingObstacles: [rectA, rectB])
        XCTAssertEqual(multi.blocked, [rectA, rectB])
    }

    // MARK: - HaloWindow profile strip signature & live rename/add/remove sync policy

    func test_haloWindow_profileStripSignature_tracksAdditionsRemovalsAndRenamesWhenVisible() {
        let id1 = UUID()
        let id2 = UUID()
        let id3 = UUID()

        let one = [ProfilePill(id: id1, name: "Default", tint: nil)]
        let oneRenamed = [ProfilePill(id: id1, name: "Personal", tint: nil)]
        XCTAssertEqual(HaloWindow.profileStripSignature(for: one), [])
        XCTAssertEqual(
            HaloWindow.profileStripSignature(for: one),
            HaloWindow.profileStripSignature(for: oneRenamed),
            "renaming the sole profile does not change the hidden profile strip"
        )

        let two = [
            ProfilePill(id: id1, name: "Default", tint: nil),
            ProfilePill(id: id2, name: "Work", tint: nil),
        ]
        let twoRenamed = [
            ProfilePill(id: id1, name: "Default", tint: nil),
            ProfilePill(id: id2, name: "Engineering Workspace", tint: nil),
        ]
        let twoTintOnly = [
            ProfilePill(id: id1, name: "Default", tint: IdentityColor(lightness: 0.65, chroma: 0.14, hue: 240)),
            ProfilePill(id: id2, name: "Work", tint: nil),
        ]
        let three = two + [ProfilePill(id: id3, name: "Design", tint: nil)]

        let sigTwo = HaloWindow.profileStripSignature(for: two)
        let sigTwoRenamed = HaloWindow.profileStripSignature(for: twoRenamed)
        let sigTwoTintOnly = HaloWindow.profileStripSignature(for: twoTintOnly)
        let sigThree = HaloWindow.profileStripSignature(for: three)

        XCTAssertEqual(sigTwo, sigTwoTintOnly, "tint-only change does not alter strip width")
        XCTAssertNotEqual(sigTwo, sigTwoRenamed, "renaming a pill while 2+ pills exist must refresh backdrop strip rect")
        XCTAssertNotEqual(sigTwo, sigThree, "adding a 3rd pill while visible must refresh backdrop strip rect")

        XCTAssertEqual(
            HaloWindow.slotEnvelopeSyncAction(
                previousSlotCount: 8,
                previousEnvelope: 8,
                previousHasProfileStrip: true,
                nextSlotCount: 8,
                nextEnvelope: 8,
                nextHasProfileStrip: true,
                profileStripLayoutChanged: true,
                isBackdropPresented: true
            ),
            .syncBackdropOnly
        )
        XCTAssertEqual(
            HaloWindow.slotEnvelopeSyncAction(
                previousSlotCount: 8,
                previousEnvelope: 8,
                previousHasProfileStrip: true,
                nextSlotCount: 8,
                nextEnvelope: 8,
                nextHasProfileStrip: true,
                profileStripLayoutChanged: true,
                isBackdropPresented: false
            ),
            .none
        )
    }
}
