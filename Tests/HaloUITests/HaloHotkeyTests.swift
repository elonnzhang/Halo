import Carbon.HIToolbox
import XCTest
@testable import HaloUI

/// Drives `HaloHotkey`'s press/release state machine directly via its internal
/// callbacks without registering a global OS hotkey.
@MainActor
final class HaloHotkeyTests: XCTestCase {

    func test_normalPressAndRelease_emitsHoldEngagedThenHoldReleased() {
        let hotkey = HaloHotkey()
        var events: [HaloHotkey.Event] = []
        hotkey.listener = { events.append($0) }

        hotkey.handlePress()
        XCTAssertEqual(events, [.holdEngaged])
        XCTAssertTrue(hotkey.holdEngaged)

        hotkey.handleRelease()
        XCTAssertEqual(events, [.holdEngaged, .holdReleased])
        XCTAssertFalse(hotkey.holdEngaged)
    }

    func test_orphanRelease_withoutPriorPress_emitsNothing() {
        let hotkey = HaloHotkey()
        var events: [HaloHotkey.Event] = []
        hotkey.listener = { events.append($0) }

        hotkey.handleRelease()

        XCTAssertTrue(events.isEmpty)
        XCTAssertFalse(hotkey.holdEngaged)
    }

    func test_suppressionGate_dropsHoldEngagedAndSubsequentRelease() {
        let hotkey = HaloHotkey()
        var events: [HaloHotkey.Event] = []
        var suppressed = true
        hotkey.listener = { events.append($0) }
        hotkey.suppressionGate = { suppressed }

        hotkey.handlePress()
        XCTAssertTrue(events.isEmpty)
        XCTAssertFalse(hotkey.holdEngaged)

        // Even if suppression clears before release, no hold was engaged so
        // the release must not emit `.holdReleased`.
        suppressed = false
        hotkey.handleRelease()
        XCTAssertTrue(events.isEmpty)
        XCTAssertFalse(hotkey.holdEngaged)

        // Once unsuppressed, a fresh press/release pair works normally.
        hotkey.handlePress()
        hotkey.handleRelease()
        XCTAssertEqual(events, [.holdEngaged, .holdReleased])
    }

    func test_unregisterMidHold_clearsHoldEngagedAndListener_soLaterReleaseEmitsNothing() {
        let hotkey = HaloHotkey()
        var events: [HaloHotkey.Event] = []
        hotkey.listener = { events.append($0) }

        hotkey.handlePress()
        XCTAssertEqual(events, [.holdEngaged])
        XCTAssertTrue(hotkey.holdEngaged)

        hotkey.unregister()
        XCTAssertFalse(hotkey.holdEngaged)
        XCTAssertNil(hotkey.listener)

        hotkey.handleRelease()
        XCTAssertEqual(events, [.holdEngaged])

        // Re-attaching a listener after unregister() must still not receive a
        // stale `.holdReleased` because `holdEngaged` was reset.
        var laterEvents: [HaloHotkey.Event] = []
        hotkey.listener = { laterEvents.append($0) }
        hotkey.handleRelease()
        XCTAssertTrue(laterEvents.isEmpty)

        // Repeated unregister() is safely idempotent.
        hotkey.unregister()
        hotkey.unregister()
        XCTAssertFalse(hotkey.holdEngaged)
        XCTAssertNil(hotkey.listener)
    }

    func test_suppressionTurningOnMidHold_stillEmitsHoldReleased() {
        let hotkey = HaloHotkey()
        var events: [HaloHotkey.Event] = []
        var suppressed = false
        hotkey.listener = { events.append($0) }
        hotkey.suppressionGate = { suppressed }

        hotkey.handlePress()
        XCTAssertEqual(events, [.holdEngaged])

        // If suppression becomes true while the chord is already held, releasing
        // must still deliver `.holdReleased` so the wheel never stays stuck.
        suppressed = true
        hotkey.handleRelease()
        XCTAssertEqual(events, [.holdEngaged, .holdReleased])
        XCTAssertFalse(hotkey.holdEngaged)
    }

    func test_resetHoldState_clearsPendingHoldWithoutDroppingListener() {
        let hotkey = HaloHotkey()
        var events: [HaloHotkey.Event] = []
        hotkey.listener = { events.append($0) }

        // Idempotent when no hold is active.
        hotkey.resetHoldState()
        XCTAssertFalse(hotkey.holdEngaged)

        // Engage hold, then reset (e.g. Esc cancel, sleep, or lock screen).
        hotkey.handlePress()
        XCTAssertEqual(events, [.holdEngaged])
        XCTAssertTrue(hotkey.holdEngaged)

        hotkey.resetHoldState()
        XCTAssertFalse(hotkey.holdEngaged)
        XCTAssertNotNil(hotkey.listener)

        // A delayed release after reset must not emit a stale `.holdReleased`.
        hotkey.handleRelease()
        XCTAssertEqual(events, [.holdEngaged])

        // The hotkey stays armed: a subsequent press/release works normally.
        hotkey.handlePress()
        hotkey.handleRelease()
        XCTAssertEqual(events, [.holdEngaged, .holdEngaged, .holdReleased])
        XCTAssertFalse(hotkey.holdEngaged)
    }

    func test_dispatch_ignoresForeignSignatureAndUnregisteredIDs() {
        // Unregistered ID with Halo signature and foreign signature both no-op safely.
        HaloHotkey.dispatch(
            hotKeyID: EventHotKeyID(signature: 0x48414C4F, id: 999_999),
            kind: UInt32(kEventHotKeyPressed)
        )
        HaloHotkey.dispatch(
            hotKeyID: EventHotKeyID(signature: 0xDEADBEEF, id: 1),
            kind: UInt32(kEventHotKeyPressed)
        )
    }

    func test_registryHoldsWeakReference_andDeinitCleansUpWithoutExplicitUnregister() {
        weak var weakHotkey: HaloHotkey?
        var assignedID: UInt32 = 0
        var events: [HaloHotkey.Event] = []

        do {
            let hotkey = HaloHotkey()
            weakHotkey = hotkey
            hotkey.listener = { events.append($0) }
            assignedID = hotkey.installInRegistryForTesting()

            XCTAssertTrue(HaloHotkey.hasRegistryEntry(for: assignedID))
            HaloHotkey.dispatch(
                hotKeyID: EventHotKeyID(signature: 0x48414C4F, id: assignedID),
                kind: UInt32(kEventHotKeyPressed)
            )
            HaloHotkey.dispatch(
                hotKeyID: EventHotKeyID(signature: 0x48414C4F, id: assignedID),
                kind: UInt32(kEventHotKeyReleased)
            )
            XCTAssertEqual(events, [.holdEngaged, .holdReleased])
        }

        // Dropping the last strong reference must deallocate HaloHotkey immediately
        // (proving `registry` does not retain it) and clean up its registry entry.
        XCTAssertNil(weakHotkey)
        XCTAssertFalse(HaloHotkey.hasRegistryEntry(for: assignedID))

        // Dispatching the stale ID afterwards is a safe no-op.
        HaloHotkey.dispatch(
            hotKeyID: EventHotKeyID(signature: 0x48414C4F, id: assignedID),
            kind: UInt32(kEventHotKeyPressed)
        )
        XCTAssertEqual(events, [.holdEngaged, .holdReleased])
    }

    func test_explicitUnregister_isIdempotentAndLeavesDeinitSafe() {
        weak var weakHotkey: HaloHotkey?
        var assignedID: UInt32 = 0

        do {
            let hotkey = HaloHotkey()
            weakHotkey = hotkey
            assignedID = hotkey.installInRegistryForTesting()
            XCTAssertTrue(HaloHotkey.hasRegistryEntry(for: assignedID))

            hotkey.unregister()
            XCTAssertFalse(HaloHotkey.hasRegistryEntry(for: assignedID))
            hotkey.unregister()
            XCTAssertFalse(HaloHotkey.hasRegistryEntry(for: assignedID))
        }

        XCTAssertNil(weakHotkey)
        XCTAssertFalse(HaloHotkey.hasRegistryEntry(for: assignedID))
    }
}
