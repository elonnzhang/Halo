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

    private struct WeakHotkey {
        weak var value: HaloHotkey?
    }

    private struct HotKeyRefBox: @unchecked Sendable {
        let ref: EventHotKeyRef
    }

    nonisolated(unsafe) private var hotKeyRef: EventHotKeyRef?
    /// Internal access so HaloUITests can drive the state machine without
    /// registering a global OS hotkey.
    internal var listener: ((Event) -> Void)?
    internal private(set) var holdEngaged = false
    private static var registry: [UInt32: WeakHotkey] = [:]
    private static var nextID: UInt32 = 1
    nonisolated(unsafe) private var assignedID: UInt32?
    private static var handlerInstalled = false

    /// When this returns true, the hotkey's `.holdEngaged` / `.holdReleased`
    /// events are silently dropped. Used by AppDelegate to honour the
    /// whitelist: the Carbon registration stays in place so we never give
    /// the chord back to other apps mid-session.
    public var suppressionGate: (() -> Bool)?

    public init() {}

    deinit {
        let refBox = hotKeyRef.map(HotKeyRefBox.init)
        let id = assignedID
        guard refBox != nil || id != nil else { return }
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                Self.cleanupRegistration(refBox: refBox, id: id)
            }
        } else {
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    Self.cleanupRegistration(refBox: refBox, id: id)
                }
            }
        }
    }

    private static func allocateID() -> UInt32 {
        var attempts = 0
        while attempts < registry.count + 1 {
            let id = nextID
            nextID = nextID == .max ? 1 : nextID + 1
            if registry[id]?.value == nil {
                return id
            }
            attempts += 1
        }
        let id = nextID
        nextID = nextID == .max ? 1 : nextID + 1
        return id
    }

    private static func pruneRegistry() {
        registry = registry.filter { $0.value.value != nil }
    }

    private static func cleanupRegistration(refBox: HotKeyRefBox?, id: UInt32?) {
        if let ref = refBox?.ref {
            UnregisterEventHotKey(ref)
        }
        if let id, registry[id]?.value == nil {
            registry.removeValue(forKey: id)
        }
        pruneRegistry()
    }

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
        Self.pruneRegistry()

        let id = Self.allocateID()
        assignedID = id
        Self.registry[id] = WeakHotkey(value: self)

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
            if Self.registry[id]?.value === self {
                Self.registry.removeValue(forKey: id)
            }
            assignedID = nil
        }
        Self.pruneRegistry()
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

    /// Internal test seam: registers this instance in `registry` without calling
    /// Carbon `RegisterEventHotKey`, returning the assigned ID.
    internal func installInRegistryForTesting() -> UInt32 {
        if hotKeyRef != nil || assignedID != nil { unregister() }
        Self.pruneRegistry()
        let id = Self.allocateID()
        assignedID = id
        Self.registry[id] = WeakHotkey(value: self)
        return id
    }

    internal static func hasRegistryEntry(for id: UInt32) -> Bool {
        registry[id] != nil
    }

    /// Internal dispatch seam so `HaloHotkeyTests` can verify signature and
    /// registry filtering without registering a global OS hotkey.
    internal static func dispatch(hotKeyID: EventHotKeyID, kind: UInt32) {
        guard hotKeyID.signature == HaloHotkey.signature else { return }
        guard let entry = HaloHotkey.registry[hotKeyID.id] else { return }
        guard let hotkey = entry.value else {
            HaloHotkey.registry.removeValue(forKey: hotKeyID.id)
            return
        }

        if kind == UInt32(kEventHotKeyPressed) {
            hotkey.handlePress()
        } else if kind == UInt32(kEventHotKeyReleased) {
            hotkey.handleRelease()
        }
    }
}
