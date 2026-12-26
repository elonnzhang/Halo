import Foundation
import Carbon.HIToolbox
import AppKit

/// Global hotkey monitor that emits an engaged/released pair.
///
/// Uses Carbon `RegisterEventHotKey` (no Accessibility permission needed).
/// Halo is summoned immediately on press (`.holdEngaged`) and committed on
/// release (`.holdReleased`) — the earlier 200ms long-press / short-tap split
/// has been removed in favour of instant-summon.
@MainActor
public final class HaloHotkey {
    public enum Event {
        case holdEngaged
        case holdReleased
    }

    private nonisolated static let signature: OSType = 0x48414C4F // 'HALO'

    private var hotKeyRef: EventHotKeyRef?
    /// Internal access so HaloUITests can drive the state machine without
    /// registering a global OS hotkey.
    internal var listener: ((Event) -> Void)?
    internal private(set) var holdEngaged = false
    private static var registry: [UInt32: HaloHotkey] = [:]
    private static var nextID: UInt32 = 1
    private var assignedID: UInt32?
    private static var handlerInstalled = false

    /// When this returns true, the hotkey's `.holdEngaged` / `.holdReleased`
    /// events are silently dropped. Used by AppDelegate to honour the
    /// whitelist: the Carbon registration stays in place so we never give
    /// the chord back to other apps mid-session.
    public var suppressionGate: (() -> Bool)?

    public init() {}

    // Note: callers must explicitly unregister(); deinit cannot touch MainActor state.

    /// Register a hotkey chord. Returns `false` if registration fails (typically: the
    /// chord is already claimed by another app).
    @discardableResult
    public func register(keyCode: UInt32, carbonModifiers: UInt32,
                         listener: @escaping (Event) -> Void) -> Bool
    {
        // If a previous registration exists, drop it before claiming a new chord.
        if hotKeyRef != nil || assignedID != nil { unregister() }

        self.listener = listener
        self.holdEngaged = false
        Self.installHandlerIfNeeded()

        let id = Self.nextID
        Self.nextID = Self.nextID == .max ? 1 : Self.nextID + 1
        assignedID = id
        Self.registry[id] = self

        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: id)

        let status = RegisterEventHotKey(
            keyCode, carbonModifiers, hotKeyID,
            GetApplicationEventTarget(), 0, &ref
        )
        if status != noErr {
            Self.registry.removeValue(forKey: id)
            self.listener = nil
            self.assignedID = nil
            self.holdEngaged = false
            return false
        }
        hotKeyRef = ref
        return true
    }

    /// Convenience: register ⌘⌥Space.
    @discardableResult
    public func registerDefault(listener: @escaping (Event) -> Void) -> Bool {
        register(keyCode: UInt32(kVK_Space),
                 carbonModifiers: UInt32(cmdKey | optionKey),
                 listener: listener)
    }

    public func unregister() {
        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
            hotKeyRef = nil
        }
        if let id = assignedID {
            Self.registry.removeValue(forKey: id)
            assignedID = nil
        }
        holdEngaged = false
        listener = nil
    }

    /// Clear any pending held-key state without unregistering the Carbon hotkey.
    /// Called on cancel, sleep/wake, and lock-screen transitions so a stale
    /// release event cannot fire `.holdReleased`.
    public func resetHoldState() {
        holdEngaged = false
    }

    // MARK: - Internal callbacks

    internal func handlePress() {
        // Whitelist gate: drop the trigger if frontmost is in the
        // suppression set. Carbon registration stays — we never want to
        // give the chord back to other apps for the rest of the session.
        if suppressionGate?() == true { return }
        // Instant summon: fire engaged synchronously on press. No threshold,
        // no short-tap quick-swap branch.
        holdEngaged = true
        listener?(.holdEngaged)
    }

    internal func handleRelease() {
        guard holdEngaged else { return }
        holdEngaged = false
        listener?(.holdReleased)
    }

    // MARK: - Carbon glue

    private static func installHandlerIfNeeded() {
        guard !handlerInstalled else { return }
        handlerInstalled = true

        var specs = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                          eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                          eventKind: UInt32(kEventHotKeyReleased)),
        ]

        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, eventRef, _ -> OSStatus in
                guard let eventRef = eventRef else { return OSStatus(eventNotHandledErr) }
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    eventRef,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard status == noErr, hotKeyID.signature == HaloHotkey.signature else {
                    return OSStatus(eventNotHandledErr)
                }

                let capturedHotKeyID = hotKeyID
                let kind = GetEventKind(eventRef)
                Task { @MainActor in
                    HaloHotkey.dispatch(hotKeyID: capturedHotKeyID, kind: kind)
                }
                return noErr
            },
            specs.count,
            &specs,
            nil,
            nil
        )
    }

    /// Internal dispatch seam so `HaloHotkeyTests` can verify signature and
    /// registry filtering without registering a global OS hotkey.
    internal static func dispatch(hotKeyID: EventHotKeyID, kind: UInt32) {
        guard hotKeyID.signature == HaloHotkey.signature,
              let hotkey = HaloHotkey.registry[hotKeyID.id]
        else { return }

        if kind == UInt32(kEventHotKeyPressed) {
            hotkey.handlePress()
        } else if kind == UInt32(kEventHotKeyReleased) {
            hotkey.handleRelease()
        }
    }
}
