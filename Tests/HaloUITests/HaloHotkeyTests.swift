import Carbon.HIToolbox
import HaloCore
import XCTest
@testable import HaloUI

/// Drives `HaloHotkey`'s press/release state machine directly via its internal
/// callbacks (with a single live Carbon registration/unregistration guard test
/// that always unregisters in `defer`).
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

    func test_duplicateHandlePressWhileHeld_emitsHoldEngagedOnceAndAllowsFreshCycleAfterRelease() {
        let hotkey = HaloHotkey()
        var events: [HaloHotkey.Event] = []
        hotkey.listener = { events.append($0) }

        hotkey.handlePress()
        hotkey.handlePress()
        hotkey.handlePress()
        XCTAssertEqual(events, [.holdEngaged])
        XCTAssertTrue(hotkey.holdEngaged)

        hotkey.handleRelease()
        hotkey.handleRelease()
        XCTAssertEqual(events, [.holdEngaged, .holdReleased])
        XCTAssertFalse(hotkey.holdEngaged)

        // After release, a fresh press/release cycle works normally.
        hotkey.handlePress()
        hotkey.handlePress()
        XCTAssertEqual(events, [.holdEngaged, .holdReleased, .holdEngaged])
        XCTAssertTrue(hotkey.holdEngaged)

        hotkey.handleRelease()
        XCTAssertEqual(events, [.holdEngaged, .holdReleased, .holdEngaged, .holdReleased])
        XCTAssertFalse(hotkey.holdEngaged)
    }

    func test_reentrantHandlePressInsideListener_doesNotDuplicateHoldEngaged() {
        let hotkey = HaloHotkey()
        var events: [HaloHotkey.Event] = []
        hotkey.listener = { event in
            events.append(event)
            if event == .holdEngaged {
                hotkey.handlePress()
            }
        }

        hotkey.handlePress()
        XCTAssertEqual(events, [.holdEngaged])
        XCTAssertTrue(hotkey.holdEngaged)

        hotkey.handleRelease()
        XCTAssertEqual(events, [.holdEngaged, .holdReleased])
        XCTAssertFalse(hotkey.holdEngaged)
    }

    func test_duplicateHandlePressWhileHeld_skipsSuppressionGate() {
        let hotkey = HaloHotkey()
        var events: [HaloHotkey.Event] = []
        var suppressionChecks = 0
        hotkey.listener = { events.append($0) }
        hotkey.suppressionGate = {
            suppressionChecks += 1
            return false
        }

        hotkey.handlePress()
        XCTAssertEqual(suppressionChecks, 1)
        XCTAssertEqual(events, [.holdEngaged])

        // Duplicate presses while already held must return before consulting suppressionGate.
        hotkey.handlePress()
        hotkey.handlePress()
        XCTAssertEqual(suppressionChecks, 1)
        XCTAssertEqual(events, [.holdEngaged])

        hotkey.handleRelease()
        XCTAssertEqual(events, [.holdEngaged, .holdReleased])

        // Next fresh press consults suppressionGate again.
        hotkey.handlePress()
        XCTAssertEqual(suppressionChecks, 2)
        XCTAssertEqual(events, [.holdEngaged, .holdReleased, .holdEngaged])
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

    func test_dispatchFromCarbonCallback_synchronousPressResetRelease_emitsOnlyPress() {
        let hotkey = HaloHotkey()
        var events: [HaloHotkey.Event] = []
        hotkey.listener = { events.append($0) }
        let assignedID = hotkey.installInRegistryForTesting()
        defer { hotkey.unregister() }

        XCTAssertTrue(Thread.isMainThread)

        // Press delivers synchronously on the main thread (no async Task hop),
        // so an immediate `resetHoldState()` clears the active hold and the
        // following release must NOT emit a stale `.holdReleased`.
        HaloHotkey.dispatchFromCarbonCallback(
            hotKeyID: assignedID,
            kind: UInt32(kEventHotKeyPressed)
        )
        XCTAssertEqual(events, [.holdEngaged])
        XCTAssertTrue(hotkey.holdEngaged)

        hotkey.resetHoldState()
        XCTAssertFalse(hotkey.holdEngaged)

        HaloHotkey.dispatchFromCarbonCallback(
            hotKeyID: assignedID,
            kind: UInt32(kEventHotKeyReleased)
        )
        XCTAssertEqual(events, [.holdEngaged])
        XCTAssertFalse(hotkey.holdEngaged)
    }

    func test_dispatchFromCarbonCallback_rapidPressRelease_deliversStrictlyInOrderSynchronously() {
        let hotkey = HaloHotkey()
        var events: [HaloHotkey.Event] = []
        hotkey.listener = { events.append($0) }
        let assignedID = hotkey.installInRegistryForTesting()
        defer { hotkey.unregister() }

        XCTAssertTrue(Thread.isMainThread)

        // Rapid back-to-back press/release cycles must complete synchronously
        // in strict order with zero async Task flushing.
        for cycle in 1...4 {
            HaloHotkey.dispatchFromCarbonCallback(
                hotKeyID: assignedID,
                kind: UInt32(kEventHotKeyPressed)
            )
            XCTAssertEqual(events.count, cycle * 2 - 1)
            XCTAssertEqual(events.last, .holdEngaged)

            HaloHotkey.dispatchFromCarbonCallback(
                hotKeyID: assignedID,
                kind: UInt32(kEventHotKeyReleased)
            )
            XCTAssertEqual(events.count, cycle * 2)
            XCTAssertEqual(events.last, .holdReleased)
        }

        XCTAssertEqual(
            events,
            [
                .holdEngaged, .holdReleased,
                .holdEngaged, .holdReleased,
                .holdEngaged, .holdReleased,
                .holdEngaged, .holdReleased,
            ]
        )
        XCTAssertFalse(hotkey.holdEngaged)
    }

    func test_installHandlerIfNeeded_failureDoesNotLatchAndAllowsCleanRetry() {
        let previousInstalled = HaloHotkey.isHandlerInstalledForTesting
        let previousOverride = HaloHotkey.installEventHandlerOverride
        defer {
            HaloHotkey.installEventHandlerOverride = previousOverride
            HaloHotkey.isHandlerInstalledForTesting = previousInstalled
        }

        HaloHotkey.isHandlerInstalledForTesting = false
        var installAttempts = 0
        HaloHotkey.installEventHandlerOverride = {
            installAttempts += 1
            return OSStatus(eventInternalErr)
        }

        let hotkey = HaloHotkey()
        let registered = hotkey.register(
            keyCode: UInt32(kVK_Space),
            carbonModifiers: UInt32(cmdKey | optionKey),
            listener: { _ in }
        )

        XCTAssertFalse(registered)
        XCTAssertEqual(installAttempts, 1)
        XCTAssertFalse(HaloHotkey.isHandlerInstalledForTesting)
        XCTAssertNil(hotkey.listener)
        XCTAssertFalse(hotkey.holdEngaged)

        // Retry after transient failure must attempt InstallEventHandler again
        // and latch `handlerInstalled = true` only once it returns `noErr`.
        HaloHotkey.installEventHandlerOverride = {
            installAttempts += 1
            return noErr
        }
        XCTAssertTrue(HaloHotkey.installHandlerIfNeeded())
        XCTAssertEqual(installAttempts, 2)
        XCTAssertTrue(HaloHotkey.isHandlerInstalledForTesting)

        // Subsequent calls short-circuit once installed.
        XCTAssertTrue(HaloHotkey.installHandlerIfNeeded())
        XCTAssertEqual(installAttempts, 2)
    }

    // MARK: - Registration safety guard

    func test_isAcceptableRegistration_truthTable() {
        let cmd = UInt32(cmdKey)
        let opt = UInt32(optionKey)
        let ctrl = UInt32(controlKey)
        let shift = UInt32(shiftKey)

        // Lock HaloCore's HotkeyModifiers.carbonMask parity against Carbon HIToolbox constants.
        XCTAssertEqual(HotkeyModifiers.allValid.carbonMask, cmd | opt | ctrl | shift)

        // Accepted chords.
        XCTAssertTrue(HaloHotkey.isAcceptableRegistration(keyCode: 49, carbonModifiers: cmd | opt))      // ⌘⌥Space
        XCTAssertTrue(HaloHotkey.isAcceptableRegistration(keyCode: 49, carbonModifiers: ctrl))           // ⌃Space
        XCTAssertTrue(HaloHotkey.isAcceptableRegistration(keyCode: 122, carbonModifiers: shift))         // ⇧F1
        XCTAssertTrue(HaloHotkey.isAcceptableRegistration(keyCode: 0, carbonModifiers: cmd | shift))     // ⌘⇧A

        // Bare keys (carbonModifiers == 0).
        XCTAssertFalse(HaloHotkey.isAcceptableRegistration(keyCode: 0, carbonModifiers: 0))
        XCTAssertFalse(HaloHotkey.isAcceptableRegistration(keyCode: 49, carbonModifiers: 0))
        XCTAssertFalse(HaloHotkey.isAcceptableRegistration(keyCode: 122, carbonModifiers: 0))

        // Unsafe Shift-only non-function keys (would hijack uppercase typing / Shift+Space).
        XCTAssertFalse(HaloHotkey.isAcceptableRegistration(keyCode: 0, carbonModifiers: shift))          // ⇧A
        XCTAssertFalse(HaloHotkey.isAcceptableRegistration(keyCode: 49, carbonModifiers: shift))         // ⇧Space

        // Modifier virtual keycodes 54...63.
        for modifierKeyCode: UInt32 in 54...63 {
            XCTAssertFalse(
                HaloHotkey.isAcceptableRegistration(keyCode: modifierKeyCode, carbonModifiers: cmd | opt),
                "Modifier virtual keyCode \(modifierKeyCode) must be rejected"
            )
        }

        // Out-of-range keycodes (> 127 and > UInt16.max).
        for outOfRange: UInt32 in [128, 200, UInt32(UInt16.max), UInt32(UInt16.max) + 1, UInt32.max] {
            XCTAssertFalse(
                HaloHotkey.isAcceptableRegistration(keyCode: outOfRange, carbonModifiers: cmd | opt),
                "Out-of-range keyCode \(outOfRange) must be rejected"
            )
        }

        // Unknown / unsupported Carbon modifier bits (e.g. Caps Lock alphaLock or high bits).
        let capsLock = UInt32(alphaLock)
        let highBit: UInt32 = 1 << 20
        XCTAssertFalse(HaloHotkey.isAcceptableRegistration(keyCode: 49, carbonModifiers: capsLock))
        XCTAssertFalse(HaloHotkey.isAcceptableRegistration(keyCode: 49, carbonModifiers: cmd | capsLock))
        XCTAssertFalse(HaloHotkey.isAcceptableRegistration(keyCode: 49, carbonModifiers: highBit))
        XCTAssertFalse(HaloHotkey.isAcceptableRegistration(keyCode: 49, carbonModifiers: cmd | opt | highBit))
    }

    func test_register_rejectsUnsafeCombosAndUnregistersPriorValidRegistration() {
        let hotkey = HaloHotkey()
        defer { hotkey.unregister() }

        let unsafeCombos: [(String, UInt32, UInt32)] = [
            ("Shift+A", 0, UInt32(shiftKey)),
            ("Shift+Space", 49, UInt32(shiftKey)),
            ("Bare Space", 49, 0),
            ("Modifier keyCode 55", 55, UInt32(cmdKey | optionKey)),
            ("Out-of-range keyCode 128", 128, UInt32(cmdKey | optionKey)),
            ("Unknown Carbon modifier bit", 49, UInt32(cmdKey) | (1 << 20)),
        ]

        for (label, keyCode, mods) in unsafeCombos {
            let ok = hotkey.register(keyCode: keyCode, carbonModifiers: mods) { _ in }
            XCTAssertFalse(ok, "register() must reject \(label)")
            XCTAssertFalse(hotkey.hasHotKeyRefForTesting, "\(label) must not hold a Carbon handle")
            XCTAssertNil(hotkey.assignedIDForTesting, "\(label) must not leave an assigned ID")
            XCTAssertNil(hotkey.listener, "\(label) must leave listener nil")
            XCTAssertFalse(hotkey.holdEngaged, "\(label) must leave holdEngaged false")
        }

        // Seed an active registry entry + engaged hold state (simulating an active
        // hotkey), then re-register with an unsafe combo and verify clean teardown.
        var priorEvents: [HaloHotkey.Event] = []
        hotkey.listener = { priorEvents.append($0) }
        let seededID = hotkey.installInRegistryForTesting()
        hotkey.handlePress()
        XCTAssertTrue(HaloHotkey.hasRegistryEntry(for: seededID))
        XCTAssertTrue(hotkey.holdEngaged)
        XCTAssertEqual(priorEvents, [.holdEngaged])

        let rejectedAfterSeeded = hotkey.register(
            keyCode: 0,
            carbonModifiers: UInt32(shiftKey)
        ) { _ in }
        XCTAssertFalse(rejectedAfterSeeded)
        XCTAssertFalse(HaloHotkey.hasRegistryEntry(for: seededID))
        XCTAssertFalse(hotkey.hasHotKeyRefForTesting)
        XCTAssertNil(hotkey.assignedIDForTesting)
        XCTAssertNil(hotkey.listener)
        XCTAssertFalse(hotkey.holdEngaged)

        // Also exercise a real Carbon RegisterEventHotKey -> invalid re-registration
        // path using an obscure unused chord (⌘⌥⌃⇧F19, keyCode 80).
        let liveRegistered = hotkey.register(
            keyCode: 80,
            carbonModifiers: UInt32(cmdKey | optionKey | controlKey | shiftKey)
        ) { _ in }
        XCTAssertTrue(liveRegistered)
        let liveID = hotkey.assignedIDForTesting
        XCTAssertNotNil(liveID)
        XCTAssertTrue(hotkey.hasHotKeyRefForTesting)
        if let liveID {
            XCTAssertTrue(HaloHotkey.hasRegistryEntry(for: liveID))
        }

        let rejectedAfterLive = hotkey.register(
            keyCode: 49,
            carbonModifiers: UInt32(shiftKey)
        ) { _ in }
        XCTAssertFalse(rejectedAfterLive)
        if let liveID {
            XCTAssertFalse(HaloHotkey.hasRegistryEntry(for: liveID))
        }
        XCTAssertFalse(hotkey.hasHotKeyRefForTesting)
        XCTAssertNil(hotkey.assignedIDForTesting)
        XCTAssertNil(hotkey.listener)
        XCTAssertFalse(hotkey.holdEngaged)
    }
}
