import HaloCore
import XCTest
@testable import HaloUI

final class LauncherActionArcAnchorPolicyTests: XCTestCase {
    private func makeSlot(id: Int, bundleID: String?) -> HaloSlot {
        let color = IdentityColor(lightness: 0.6, chroma: 0.15, hue: 180)
        if let bundleID {
            return HaloSlot(
                id: id,
                app: AppRef(bundleID: bundleID, name: bundleID),
                identityColor: color,
                runState: .running,
                isPinned: true
            )
        }
        return HaloSlot.emptySlot(id: id, fallback: color)
    }

    // MARK: - resolveAnchorSlot

    func test_resolveAnchorSlot_hoveringPopulatedSlotReturnsThatSlot() {
        let slots = [
            makeSlot(id: 0, bundleID: "com.apple.Safari"),
            makeSlot(id: 1, bundleID: nil),
            makeSlot(id: 2, bundleID: "com.apple.Terminal"),
        ]

        let resolved = LauncherActionArcAnchorPolicy.resolveAnchorSlot(
            hoveredSlotID: 2,
            slots: slots,
            slotCount: 6,
            summonOriginBundleID: "com.apple.Safari"
        )

        XCTAssertEqual(resolved?.id, 2)
        XCTAssertEqual(resolved?.app?.bundleID, "com.apple.Terminal")
    }

    func test_resolveAnchorSlot_hoveringEmptySlotReturnsNilWithoutFallingThroughToOrigin() {
        let slots = [
            makeSlot(id: 0, bundleID: "com.apple.Safari"),
            makeSlot(id: 1, bundleID: nil),
            makeSlot(id: 2, bundleID: "com.apple.Terminal"),
        ]

        // Cursor is over empty `+` slot 1 while summonOriginBundleID matches slot 0.
        // Must return nil immediately rather than popping slot 0's Action Arc across the wheel.
        let resolved = LauncherActionArcAnchorPolicy.resolveAnchorSlot(
            hoveredSlotID: 1,
            slots: slots,
            slotCount: 6,
            summonOriginBundleID: "com.apple.Safari"
        )

        XCTAssertNil(resolved)
    }

    func test_resolveAnchorSlot_deadzoneFallsBackToTrimmedSummonOriginBundleID() {
        let slots = [
            makeSlot(id: 0, bundleID: "com.apple.finder"),
            makeSlot(id: 1, bundleID: nil),
            makeSlot(id: 3, bundleID: "com.apple.Safari"),
        ]

        for padded in [
            "com.apple.Safari",
            "  com.apple.Safari  ",
            "\tcom.apple.Safari\n",
        ] {
            let resolved = LauncherActionArcAnchorPolicy.resolveAnchorSlot(
                hoveredSlotID: nil,
                slots: slots,
                slotCount: 6,
                summonOriginBundleID: padded
            )
            XCTAssertEqual(resolved?.id, 3, "Expected deadzone fallback for \(padded.debugDescription)")
            XCTAssertEqual(resolved?.app?.bundleID, "com.apple.Safari")
        }

        // Nil or blank origin in deadzone returns nil.
        for blank: String? in [nil, "", "   ", "\t\n"] {
            XCTAssertNil(
                LauncherActionArcAnchorPolicy.resolveAnchorSlot(
                    hoveredSlotID: nil,
                    slots: slots,
                    slotCount: 6,
                    summonOriginBundleID: blank
                )
            )
        }
    }

    func test_resolveAnchorSlot_rejectsOutOfRangeHoverAndStaleSlotIDsAndZeroSlotCount() {
        let slots = [
            makeSlot(id: 0, bundleID: "com.apple.finder"),
            makeSlot(id: 4, bundleID: "com.apple.Safari"),
            makeSlot(id: 6, bundleID: "com.apple.Terminal"),
            makeSlot(id: -1, bundleID: "com.apple.Notes"),
        ]

        // Out-of-range hoveredSlotID (>= slotCount or negative) returns nil without falling through.
        XCTAssertNil(
            LauncherActionArcAnchorPolicy.resolveAnchorSlot(
                hoveredSlotID: 4,
                slots: slots,
                slotCount: 4,
                summonOriginBundleID: "com.apple.finder"
            )
        )
        XCTAssertNil(
            LauncherActionArcAnchorPolicy.resolveAnchorSlot(
                hoveredSlotID: 6,
                slots: slots,
                slotCount: 4,
                summonOriginBundleID: "com.apple.finder"
            )
        )
        XCTAssertNil(
            LauncherActionArcAnchorPolicy.resolveAnchorSlot(
                hoveredSlotID: -1,
                slots: slots,
                slotCount: 4,
                summonOriginBundleID: "com.apple.finder"
            )
        )

        // Deadzone origin matching only stale slot IDs (>= slotCount or < 0) returns nil.
        XCTAssertNil(
            LauncherActionArcAnchorPolicy.resolveAnchorSlot(
                hoveredSlotID: nil,
                slots: slots,
                slotCount: 4,
                summonOriginBundleID: "com.apple.Safari"
            )
        )
        XCTAssertNil(
            LauncherActionArcAnchorPolicy.resolveAnchorSlot(
                hoveredSlotID: nil,
                slots: slots,
                slotCount: 4,
                summonOriginBundleID: "com.apple.Terminal"
            )
        )
        XCTAssertNil(
            LauncherActionArcAnchorPolicy.resolveAnchorSlot(
                hoveredSlotID: nil,
                slots: slots,
                slotCount: 4,
                summonOriginBundleID: "com.apple.Notes"
            )
        )

        // Non-positive slotCount always returns nil.
        XCTAssertNil(
            LauncherActionArcAnchorPolicy.resolveAnchorSlot(
                hoveredSlotID: 0,
                slots: slots,
                slotCount: 0,
                summonOriginBundleID: "com.apple.finder"
            )
        )
        XCTAssertNil(
            LauncherActionArcAnchorPolicy.resolveAnchorSlot(
                hoveredSlotID: nil,
                slots: slots,
                slotCount: -2,
                summonOriginBundleID: "com.apple.finder"
            )
        )
    }

    func test_resolveAnchorSlot_missingHoveredIDReturnsNilWithoutFallingThrough() {
        let sparseSlots = [
            makeSlot(id: 0, bundleID: "com.apple.Safari"),
            makeSlot(id: 3, bundleID: "com.apple.Terminal"),
        ]

        // Hovered slot ID 2 is in 0..<slotCount but absent from sparseSlots; must not fall through.
        XCTAssertNil(
            LauncherActionArcAnchorPolicy.resolveAnchorSlot(
                hoveredSlotID: 2,
                slots: sparseSlots,
                slotCount: 6,
                summonOriginBundleID: "com.apple.Safari"
            )
        )
    }

    // MARK: - resolveReanchorSlot

    func test_resolveReanchorSlot_returnsTargetForDifferentPopulatedSlot() {
        let slots = [
            makeSlot(id: 0, bundleID: "com.apple.Safari"),
            makeSlot(id: 1, bundleID: nil),
            makeSlot(id: 3, bundleID: "com.apple.Terminal"),
        ]

        let target = LauncherActionArcAnchorPolicy.resolveReanchorSlot(
            hoveredSlotID: 3,
            currentArcSlotIndex: 0,
            slots: slots,
            slotCount: 6
        )

        XCTAssertEqual(target?.id, 3)
        XCTAssertEqual(target?.app?.bundleID, "com.apple.Terminal")
    }

    func test_resolveReanchorSlot_returnsNilForSameEmptyOutOfRangeOrDeadzone() {
        let slots = [
            makeSlot(id: 0, bundleID: "com.apple.Safari"),
            makeSlot(id: 1, bundleID: nil),
            makeSlot(id: 4, bundleID: "com.apple.Terminal"),
        ]

        // Same slot -> toggle off (nil).
        XCTAssertNil(
            LauncherActionArcAnchorPolicy.resolveReanchorSlot(
                hoveredSlotID: 0,
                currentArcSlotIndex: 0,
                slots: slots,
                slotCount: 4
            )
        )
        // Empty slot -> toggle off (nil).
        XCTAssertNil(
            LauncherActionArcAnchorPolicy.resolveReanchorSlot(
                hoveredSlotID: 1,
                currentArcSlotIndex: 0,
                slots: slots,
                slotCount: 4
            )
        )
        // Deadzone -> toggle off (nil).
        XCTAssertNil(
            LauncherActionArcAnchorPolicy.resolveReanchorSlot(
                hoveredSlotID: nil,
                currentArcSlotIndex: 0,
                slots: slots,
                slotCount: 4
            )
        )
        // Out-of-range (>= slotCount or negative) -> toggle off (nil).
        XCTAssertNil(
            LauncherActionArcAnchorPolicy.resolveReanchorSlot(
                hoveredSlotID: 4,
                currentArcSlotIndex: 0,
                slots: slots,
                slotCount: 4
            )
        )
        XCTAssertNil(
            LauncherActionArcAnchorPolicy.resolveReanchorSlot(
                hoveredSlotID: -1,
                currentArcSlotIndex: 0,
                slots: slots,
                slotCount: 4
            )
        )
        // Non-positive slotCount -> nil.
        XCTAssertNil(
            LauncherActionArcAnchorPolicy.resolveReanchorSlot(
                hoveredSlotID: 4,
                currentArcSlotIndex: 0,
                slots: slots,
                slotCount: 0
            )
        )
    }
}
