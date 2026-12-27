import AppKit
import XCTest
@testable import HaloCore
@testable import HaloUI

@MainActor
final class HaloWindowRefitTests: XCTestCase {
    func test_refitAnchor_unpluggedExternalDisplayAboveMainScreen_centersOntoMainVisibleFrame() {
        let mainVisible = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let unpluggedTopAnchor = CGPoint(x: 720, y: 1500)

        let refitted = HaloWindow.refitAnchor(
            currentAnchor: unpluggedTopAnchor,
            containingScreenExists: false,
            targetVisibleFrame: mainVisible
        )

        XCTAssertEqual(refitted.x, mainVisible.midX, accuracy: 0.001)
        XCTAssertEqual(refitted.y, mainVisible.midY, accuracy: 0.001)
    }

    func test_refitAnchor_unpluggedExternalDisplayBesideMainScreen_centersOntoMainVisibleFrame() {
        let mainVisible = CGRect(x: 0, y: 40, width: 1440, height: 835)

        let fromRight = HaloWindow.refitAnchor(
            currentAnchor: CGPoint(x: 2200, y: 420),
            containingScreenExists: false,
            targetVisibleFrame: mainVisible
        )
        XCTAssertEqual(fromRight.x, mainVisible.midX, accuracy: 0.001)
        XCTAssertEqual(fromRight.y, mainVisible.midY, accuracy: 0.001)

        let fromLeft = HaloWindow.refitAnchor(
            currentAnchor: CGPoint(x: -900, y: 420),
            containingScreenExists: false,
            targetVisibleFrame: mainVisible
        )
        XCTAssertEqual(fromLeft.x, mainVisible.midX, accuracy: 0.001)
        XCTAssertEqual(fromLeft.y, mainVisible.midY, accuracy: 0.001)
    }

    func test_refitAnchor_resizedSameDisplay_clampsInsideNewVisibleFrame() {
        let newVisible = CGRect(x: 0, y: 48, width: 1280, height: 720)

        let topRightClamped = HaloWindow.refitAnchor(
            currentAnchor: CGPoint(x: 1500, y: 820),
            containingScreenExists: true,
            targetVisibleFrame: newVisible
        )
        XCTAssertEqual(topRightClamped, CGPoint(x: newVisible.maxX, y: newVisible.maxY))

        let bottomLeftClamped = HaloWindow.refitAnchor(
            currentAnchor: CGPoint(x: -40, y: 12),
            containingScreenExists: true,
            targetVisibleFrame: newVisible
        )
        XCTAssertEqual(bottomLeftClamped, CGPoint(x: newVisible.minX, y: newVisible.minY))
    }

    func test_refitAnchor_interiorAnchorOnExistingScreen_remainsExact() {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let interior = CGPoint(x: 612.5, y: 340.25)

        let refitted = HaloWindow.refitAnchor(
            currentAnchor: interior,
            containingScreenExists: true,
            targetVisibleFrame: visible
        )

        XCTAssertEqual(refitted, interior)
    }

    func test_refitAnchor_nonFiniteAnchor_centersOntoValidVisibleFrame() {
        let visible = CGRect(x: 100, y: 50, width: 1200, height: 800)
        let expectedCenter = CGPoint(x: visible.midX, y: visible.midY)

        let nonFiniteAnchors: [CGPoint] = [
            CGPoint(x: CGFloat.nan, y: 200),
            CGPoint(x: 200, y: CGFloat.nan),
            CGPoint(x: CGFloat.infinity, y: 200),
            CGPoint(x: 200, y: -CGFloat.infinity),
            CGPoint(x: CGFloat.nan, y: CGFloat.infinity)
        ]

        for anchor in nonFiniteAnchors {
            let refittedWhilePresent = HaloWindow.refitAnchor(
                currentAnchor: anchor,
                containingScreenExists: true,
                targetVisibleFrame: visible
            )
            XCTAssertEqual(refittedWhilePresent, expectedCenter)

            let refittedWhileAbsent = HaloWindow.refitAnchor(
                currentAnchor: anchor,
                containingScreenExists: false,
                targetVisibleFrame: visible
            )
            XCTAssertEqual(refittedWhileAbsent, expectedCenter)
        }
    }

    func test_refitAnchor_degenerateTargetVisibleFrame_staysFinite() {
        let finiteAnchor = CGPoint(x: 420, y: 310)
        let nonFiniteAnchor = CGPoint(x: CGFloat.nan, y: CGFloat.infinity)
        let degenerateFrames: [CGRect] = [
            .null,
            .infinite,
            .zero,
            CGRect(x: 0, y: 0, width: -100, height: 500),
            CGRect(x: 0, y: 0, width: 500, height: 0),
            CGRect(x: CGFloat.nan, y: 0, width: 500, height: 500),
            CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 500)
        ]

        for frame in degenerateFrames {
            let kept = HaloWindow.refitAnchor(
                currentAnchor: finiteAnchor,
                containingScreenExists: false,
                targetVisibleFrame: frame
            )
            XCTAssertTrue(kept.x.isFinite && kept.y.isFinite)
            XCTAssertEqual(kept, finiteAnchor)

            let fallback = HaloWindow.refitAnchor(
                currentAnchor: nonFiniteAnchor,
                containingScreenExists: true,
                targetVisibleFrame: frame
            )
            XCTAssertTrue(fallback.x.isFinite && fallback.y.isFinite)
            XCTAssertEqual(fallback, .zero)
        }
    }

    func test_placementAfterRefit_reEvaluatesEdgeAnchorWithoutInversion() {
        let layout = RadialGeometry.liveRingLayout(slotCount: 8)
        let mainVisible = CGRect(x: 0, y: 0, width: 1440, height: 875)

        // 1. External display above main screen unplugged -> refit centers onto
        // mainVisible, producing a centered `.none` edge anchor rather than
        // pinning to `.top` or keeping a stale `.bottom` lock.
        let unpluggedRefit = HaloWindow.refitAnchor(
            currentAnchor: CGPoint(x: 720, y: 1500),
            containingScreenExists: false,
            targetVisibleFrame: mainVisible
        )
        let centeredPlacement = RadialPanelFrame.placement(
            forAnchor: unpluggedRefit,
            in: mainVisible,
            panelSize: layout.totalDiameter,
            discSize: layout.discDiameter
        )
        XCTAssertEqual(centeredPlacement.edgeAnchor, .none)
        XCTAssertEqual(centeredPlacement.frame.midX, mainVisible.midX, accuracy: 0.5)
        XCTAssertEqual(centeredPlacement.frame.midY, mainVisible.midY, accuracy: 0.5)

        // 2. Anchor on same screen clamped to top edge of visibleFrame ->
        // edgeAnchor must be `.top`, never inverted `.bottom`.
        let topEdgeRefit = HaloWindow.refitAnchor(
            currentAnchor: CGPoint(x: 720, y: 900),
            containingScreenExists: true,
            targetVisibleFrame: mainVisible
        )
        let topPlacement = RadialPanelFrame.placement(
            forAnchor: topEdgeRefit,
            in: mainVisible,
            panelSize: layout.totalDiameter,
            discSize: layout.discDiameter
        )
        XCTAssertEqual(topPlacement.edgeAnchor, .top)
        XCTAssertNotEqual(topPlacement.edgeAnchor, .bottom)
        XCTAssertEqual(
            topPlacement.frame.midY + layout.discDiameter / 2,
            mainVisible.maxY,
            accuracy: 1.0
        )

        // 3. Anchor on same screen clamped to bottom edge of visibleFrame
        // (e.g. Dock appeared/grew) -> edgeAnchor must be `.bottom`.
        let dockVisible = CGRect(x: 0, y: 72, width: 1440, height: 803)
        let bottomEdgeRefit = HaloWindow.refitAnchor(
            currentAnchor: CGPoint(x: 720, y: 20),
            containingScreenExists: true,
            targetVisibleFrame: dockVisible
        )
        let bottomPlacement = RadialPanelFrame.placement(
            forAnchor: bottomEdgeRefit,
            in: dockVisible,
            panelSize: layout.totalDiameter,
            discSize: layout.discDiameter
        )
        XCTAssertEqual(bottomPlacement.edgeAnchor, .bottom)
        XCTAssertEqual(
            bottomPlacement.frame.midY - layout.discDiameter / 2,
            dockVisible.minY,
            accuracy: 1.0
        )
    }
}
