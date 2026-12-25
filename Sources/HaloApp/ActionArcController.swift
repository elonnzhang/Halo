import AppKit
import HaloCore
import HaloUI

/// Owns the Action Arc (layer 2 — tap-toggle, not hold): building the
/// 4–6 chip snapshot for a slot, the ⇧ / right-click toggle and re-anchor
/// logic, and executing a committed chip.
///
/// This is the only launcher path that touches Accessibility: the
/// Fullscreen chip (and keyboard-shortcut custom chips) need AX, and an
/// untrusted process is routed to `AccessibilityGuide` instead.
@MainActor
final class ActionArcController {
    private let state: HaloState
    private let prefs: AppPreferences
    private let wheel: HaloWindow
    private let arcExecutor: ArcExecutor
    private let accessibilityGuide: AccessibilityGuide
    /// Opens Settings → Actions focused on the given bundleID. Supplied by
    /// `AppDelegate`, which owns the Settings window.
    private let openActionEditor: @MainActor (String) -> Void

    init(
        state: HaloState,
        prefs: AppPreferences,
        wheel: HaloWindow,
        arcExecutor: ArcExecutor,
        accessibilityGuide: AccessibilityGuide,
        openActionEditor: @escaping @MainActor (String) -> Void
    ) {
        self.state = state
        self.prefs = prefs
        self.wheel = wheel
        self.arcExecutor = arcExecutor
        self.accessibilityGuide = accessibilityGuide
        self.openActionEditor = openActionEditor
    }

    // MARK: - Toggle

    /// One-shot tap-trigger handler (⇧ press edge or right-click). Three
    /// branches:
    ///   - Arc not up → show for the hovered/origin slot.
    ///   - Arc up, cursor on a DIFFERENT app slot → re-anchor in one tap
    ///     (user pointed at another app, they want its arc).
    ///   - Arc up, cursor on same slot / empty slot / deadzone → toggle off.
    func toggle() {
        guard let currentArc = state.activeArc else {
            tryShow()
            return
        }
        if let newSlotIdx = state.currentHoverSlot,
           newSlotIdx != currentArc.slotIndex,
           let slot = state.slots.first(where: { $0.id == newSlotIdx }),
           slot.app != nil,
           let newArc = buildArc(forSlot: newSlotIdx, slot: slot) {
            state.showArc(newArc)
            HaloLog.summon.debug("toggle arc → re-anchor slot=\(newSlotIdx) app=\(newArc.bundleID)")
            return
        }
        state.hideArc()
        HaloLog.summon.debug("toggle arc → hidden")
    }

    /// Try to show the Action Arc. Picks the anchor slot in this order:
    ///   1. The slot the cursor is currently hovering (if it has an app)
    ///   2. The slot whose app matches the pre-summon frontmost app
    ///      (so triggering ⇧/right-click from the deadzone surfaces the
    ///      current app's actions)
    /// Snapshots the target's fullscreen + AX state so render doesn't
    /// re-query during a redraw.
    private func tryShow() {
        guard state.activeArc == nil else { return }
        guard let target = anchorSlot() else { return }
        guard let arc = buildArc(forSlot: target.0, slot: target.1) else { return }
        state.showArc(arc)
        HaloLog.summon.debug("show arc app=\(arc.bundleID) fs=\(arc.appIsFullscreen) ax=\(arc.axGranted) slot=\(arc.slotIndex)")
    }

    /// Builds an `ActiveArc` snapshot — chip list, fullscreen state, AX
    /// trust — for a given slot. The arc is a one-shot snapshot frozen at
    /// trigger time; it only re-anchors through `toggle()`.
    private func buildArc(forSlot slotIdx: Int, slot: HaloSlot) -> ActiveArc? {
        guard let app = slot.app else { return nil }
        let customActions = prefs.actions(forBundleID: app.bundleID)
            .prefix(HaloAction.maxCustomChipsPerApp)
        var chips: [ArcChip] = [
            .builtin(.quit),
            .builtin(.fullscreenToggle),
            .builtin(.hide),
        ]
        if customActions.isEmpty {
            chips.append(.emptyCustom)
        } else {
            chips.append(contentsOf: customActions.map { ArcChip.custom($0) })
        }
        let runningApp = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).first
        let isFs: Bool = {
            guard let runningApp = runningApp else { return false }
            return FullScreenToggler.isFullscreen(forPID: runningApp.processIdentifier)
        }()
        return ActiveArc(
            slotIndex: slotIdx,
            bundleID: app.bundleID,
            appName: app.name,
            chips: chips,
            appIsFullscreen: isFs,
            axGranted: AXPermissionGate.isTrusted
        )
    }

    /// Resolves which slot the arc should anchor to. The hover takes
    /// priority; when the cursor is in the deadzone we look up the
    /// summon-origin app so a "summon + ⇧" sequence surfaces the actions
    /// for the app the user came from without having to move the mouse.
    private func anchorSlot() -> (Int, HaloSlot)? {
        // 1. Cursor on an app slot → that's the anchor.
        if let i = state.currentHoverSlot,
           let slot = state.slots.first(where: { $0.id == i }),
           slot.app != nil {
            return (i, slot)
        }
        // 2. Cursor in deadzone → use the pre-summon frontmost app.
        guard let originID = state.summonOriginBundleID else { return nil }
        if let slot = state.slots.first(where: { $0.app?.bundleID == originID }) {
            return (slot.id, slot)
        }
        return nil
    }

    // MARK: - Commit

    /// Execute the chip at `chipIdx`. Callers must have verified the index
    /// is in-bounds. Empty custom chip routes to Settings → Actions;
    /// AX-gated chips (Fullscreen, keyboard-shortcut customs) without
    /// permission start the Accessibility authorization guide instead of
    /// executing. Every other custom kind runs without AX.
    func commitChip(_ chipIdx: Int, arc: ActiveArc) {
        let chip = arc.chips[chipIdx]

        // AX gate: if the chip needs AX and we don't have it, guide the user
        // to grant it. Restore the previous frontmost app first; the guide
        // opens System Settings once that focus change has settled, so its
        // close button can hand focus back to that app instead of to Halo.
        if Self.requiresAX(chip), !AXPermissionGate.isTrusted {
            state.hideArc()
            wheel.dismiss(animated: true, restorePreviousFront: true)
            accessibilityGuide.present(languageOverride: prefs.appLanguageOverride)
            return
        }

        // Empty custom chip → open Settings, pre-target this bundleID.
        if case .emptyCustom = chip {
            wheel.dismiss(animated: true)
            openActionEditor(arc.bundleID)
            state.hideArc()
            return
        }

        SoundEffectPlayer.shared.play(.commit)
        state.phase = .committing(arc.slotIndex)

        // Match layer-1's running-app commit order: fire fade first so the
        // ripple plays, then dispatch the action (synchronous / fire-and-forget).
        wheel.fireRipple(color: rippleColor(forChip: chip, arc: arc))
        wheel.dismiss()

        let outcome = arcExecutor.execute(chip: chip, forBundleID: arc.bundleID)
        if outcome == .failed {
            HaloLog.switcher.info("arc commit failed bundleID=\(arc.bundleID) chip=\(chipIdx)")
        }
        state.hideArc()
    }

    private static func requiresAX(_ chip: ArcChip) -> Bool {
        switch chip {
        case .builtin(let kind): return kind.requiresAX
        case .custom(let action): return action.kind.requiresAX
        case .emptyCustom: return false
        }
    }

    /// Chip's accent for the ripple. Built-ins have fixed colours so
    /// quit always ripples red, fullscreen yellow, hide blue. Custom
    /// falls back to the slot's identity color.
    private func rippleColor(forChip chip: ArcChip, arc: ActiveArc) -> IdentityColor {
        switch chip {
        case .builtin(.quit):
            return IdentityColor(lightness: 0.62, chroma: 0.22, hue: 24)   // red
        case .builtin(.fullscreenToggle):
            return IdentityColor(lightness: 0.78, chroma: 0.18, hue: 75)   // yellow
        case .builtin(.hide):
            return IdentityColor(lightness: 0.62, chroma: 0.20, hue: 240)  // blue
        case .custom, .emptyCustom:
            // Use the slot's color; lookup by slotIndex.
            return state.slots
                .first(where: { $0.id == arc.slotIndex })?.identityColor
                ?? IdentityColor(lightness: 0.6, chroma: 0.18, hue: 140)
        }
    }
}
