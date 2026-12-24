import AppKit
import HaloCore
import HaloUI

/// Owns the built-in "ALL" virtual profile: the full-screen honeycomb grid
/// that replaces the wheel while `state.isGridMode` is on. Handles entry /
/// exit cross-fades, commit and cancel teardown, and the keyboard / scroll
/// routing the input monitors forward while the grid is up.
///
/// `state.isGridMode` stays the single source of truth; this controller
/// adds no global state and no Accessibility dependency.
@MainActor
final class GridModeController {
    /// What the key monitor should do with a keystroke the grid looked at.
    /// Commit is reported back instead of performed here so it runs through
    /// `AppDelegate.commitSelection`, which also tears down onboarding and
    /// per-summon scroll state.
    enum KeyOutcome {
        case handled
        case commitRequested
    }

    private let state: HaloState
    private let prefs: AppPreferences
    private let wheel: HaloWindow
    private let gridWindow: HaloGridWindow
    private let switcher: Switcher

    init(
        state: HaloState,
        prefs: AppPreferences,
        wheel: HaloWindow,
        gridWindow: HaloGridWindow,
        switcher: Switcher
    ) {
        self.state = state
        self.prefs = prefs
        self.wheel = wheel
        self.gridWindow = gridWindow
        self.switcher = switcher
    }

    // MARK: - Lifecycle

    /// Hide the wheel and surface the full-screen honeycomb grid.
    /// Idempotent: a no-op when grid mode is already on.
    ///
    /// Cross-fade rather than swap: the wheel panel fades out
    /// concurrently with the grid panel fading in so the user sees a
    /// single continuous transition, not a flash-cut. Both fades use
    /// matched easeOut/easeIn timings (0.16s) so they meet at ~50 %
    /// alpha at the midpoint.
    func enter(usageRecords: [UsageRecord], runningBundleIDs: Set<String>) {
        guard !state.isGridMode else { return }
        // Each visit starts centred on the top app with no search. Reset
        // here rather than on the way out, so the panel fades out showing
        // what was on screen.
        state.gridState.resetViewport()
        PerfSignpost.measure("grid.order") {
            state.gridState.loadApps(usageRecords: usageRecords, runningBundleIDs: runningBundleIDs)
        }
        state.isGridMode = true
        state.activeProfileID = GridProfile.id
        wheel.pauseCursorTracking()
        // Bring up the grid panel first so its alpha animation can run
        // alongside the wheel's fade-out.
        PerfSignpost.measure("grid.panel") { gridWindow.summon() }
        // Fade the wheel panel out in parallel. After the fade we
        // orderOut so it doesn't intercept clicks under the grid.
        let wheelPanel = wheel.panel
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            wheelPanel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                // A quick Tab back to a wheel profile brings the wheel up
                // again before this fade ends; ordering it out then would
                // leave that profile with nothing on screen.
                if let self, !self.state.isGridMode, self.state.phase != .hidden { return }
                wheelPanel.orderOut(nil)
                // Restore alpha so a future re-entry (leave → wheel)
                // doesn't have to reset it before fading in.
                wheelPanel.alphaValue = 1
            }
        })
    }

    /// Restore the wheel panel and dismiss the grid.
    /// Idempotent: a no-op when grid mode is already off.
    ///
    /// We deliberately do NOT call `HaloWindow.summon()` here — that
    /// would recapture `previousFrontApp` (now Halo itself, since the
    /// grid is frontmost), warp the cursor, and replay the explode
    /// curve. We just want the wheel back where it was, with its
    /// pre-grid context intact, so the user can ESC and land back on
    /// the app they originally summoned from.
    func leave() {
        guard state.isGridMode else { return }
        state.isGridMode = false
        state.activeProfileID = prefs.activeProfileID
        // Cross-fade: bring the wheel panel back at alpha 0, animate
        // up while the grid animates down. orderOut preserved the
        // wheel's frame, so it returns to exactly where it was.
        let wheelPanel = wheel.panel
        wheelPanel.alphaValue = 0
        wheelPanel.orderFrontRegardless()
        wheelPanel.makeKey()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            wheelPanel.animator().alphaValue = 1
        }
        gridWindow.dismiss(animated: true)
        state.gridState.endVisit()
        wheel.resumeCursorTracking()
    }

    /// Launch the icon under the cursor / keyboard selection, then dismiss
    /// the grid panel. No slot, no arc — these don't apply to the
    /// honeycomb view. `onNoSelection` runs when nothing is selected
    /// (the caller's full cancel path).
    ///
    /// The selected icon plays its press burst (driven by
    /// `committingBundleID`) while the panel fades and the target app
    /// comes forward. The switch does not wait for the burst: as on the
    /// wheel, the app opens the moment the user commits.
    func commitSelection(onNoSelection: () -> Void) {
        HaloLog.summon.debug("commit grid bundleID=\(self.state.gridState.selectedBundleID ?? "nil")")
        // A second Return or click during the fade must not launch twice;
        // `committingBundleID` stays set until the next entry resets it.
        guard state.gridState.committingBundleID == nil else { return }
        guard let bundleID = state.gridState.selectedBundleID else {
            onNoSelection()
            return
        }
        SoundEffectPlayer.shared.play(.commit)
        state.gridState.committingBundleID = bundleID
        // The grid keeps its layout and the launch highlight while it
        // fades; the next entry resets it. Also clear the wheel's
        // previousFrontApp / hiddenForSummon state without restoring focus.
        wheel.dismiss(animated: false, restorePreviousFront: false)
        gridWindow.dismiss(animated: true)
        state.isGridMode = false
        state.activeProfileID = prefs.activeProfileID
        state.phase = .hidden
        let outcome = switcher.switchTo(bundleID: bundleID)
        if outcome == .failed {
            HaloLog.switcher.info("grid commit failed bundleID=\(bundleID)")
        }
    }

    /// Grid half of a full cancel: dismiss the full-screen panel, stop
    /// transient grid motion, and don't re-summon the wheel (cancel = full
    /// dismiss, the wheel is already orderOut-ed under the grid). The wheel
    /// still holds the app Halo was summoned from, so dismissing it hands
    /// focus back there, as ESC on the wheel does.
    func cancel() {
        state.isGridMode = false
        state.activeProfileID = prefs.activeProfileID
        state.phase = .hidden
        state.gridState.endVisit()
        gridWindow.dismiss(animated: true)
        wheel.dismiss(animated: false, restorePreviousFront: true)
    }

    // MARK: - Input

    /// Keystrokes while the grid is up (ESC and Tab are handled by the
    /// caller first). Return commits the icon under the cursor / keyboard
    /// focus; Space does too until a search is under way, after which it
    /// types (app names have spaces). Every key is consumed.
    func handleKeyDown(_ event: NSEvent) -> KeyOutcome {
        let keyCode = Int(event.keyCode)
        if keyCode == 36 || keyCode == 76
            || (keyCode == 49 && state.gridState.searchQuery.isEmpty) {
            return .commitRequested
        }
        // Backspace → trim the search query; ⌘⌫ clears it completely.
        if keyCode == 51 {
            if event.modifierFlags.contains(.command) {
                state.gridState.clearSearch()
            } else {
                state.gridState.backspaceSearch()
            }
            return .handled
        }
        // Digital Crown keyboard zoom shortcuts: ⌘+ / ⌘- / ⌘0.
        if event.modifierFlags.contains(.command) {
            switch keyCode {
            case 24, 69: // = / + (main & keypad)
                state.gridState.lens.zoomBy(factor: 1.18)
                return .handled
            case 27, 78: // - (main & keypad)
                state.gridState.lens.zoomBy(factor: 1 / 1.18)
                return .handled
            case 29, 82: // 0 (main & keypad)
                state.gridState.lens.resetZoom()
                return .handled
            default:
                return .handled
            }
        }
        // Arrow keys → step the keyboard selection. Delta
        // ±1 for ←→, ±columns for ↑↓ so the user can walk
        // the cluster row-by-row in addition to mousing.
        if [123, 124, 125, 126].contains(keyCode) {
            let cols = columnsEstimate()
            let delta: Int
            switch keyCode {
            case 123: delta = -1                   // ←
            case 124: delta =  1                   // →
            case 126: delta = -cols                // ↑
            case 125: delta =  cols                // ↓
            default: delta = 0
            }
            stepSelection(by: delta, columns: cols)
            return .handled
        }
        // Cmd-anything stays a shortcut; don't capture as
        // search input. Live-key character routing for the
        // remaining keystrokes goes through `characters`
        // (NOT charactersIgnoringModifiers) so ⇧ produces
        // capital letters. Filter to printable ASCII so we
        // don't pollute the query with control glyphs.
        if !event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
            return .handled
        }
        if let chars = event.characters, !chars.isEmpty {
            for ch in chars where ch.isLetter || ch.isNumber
                || ch == " " || ch == "-" || ch == "."
                || ch == "_" {
                state.gridState.appendSearch(ch)
            }
        }
        return .handled
    }

    /// Route a scroll through to the grid's fluid pan or Digital Crown zoom.
    /// - Trackpad two-finger movement (`hasPreciseScrollingDeltas` or active
    ///   gesture `phase` / `momentumPhase`): ALWAYS 1:1 free 2D pan with
    ///   native macOS momentum and rubber-band edge bounce — even while
    ///   holding `⌥` / `⌘` from the summon hotkey.
    /// - Classic discrete mouse scroll wheel: continuous Digital Crown zoom
    ///   anchored at the cursor (horizontal tilt still pans).
    func handleScroll(_ event: NSEvent) {
        let gs = state.gridState
        let anchor = cursorOffsetFromViewportCenter()
        let isTrackpadGesture = event.hasPreciseScrollingDeltas
            || !event.phase.isEmpty
            || !event.momentumPhase.isEmpty

        if isTrackpadGesture {
            let scale: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 12
            gs.lens.scroll(
                by: CGSize(
                    width: event.scrollingDeltaX * scale,
                    height: event.scrollingDeltaY * scale
                ),
                phase: event.phase,
                momentumPhase: event.momentumPhase
            )
            return
        }

        // Classic mouse wheel acts as Apple Watch's Digital Crown: smooth
        // critically-damped zoom anchored under the pointer.
        let dy = event.scrollingDeltaY
        let dx = event.scrollingDeltaX
        if abs(dy) >= abs(dx), dy != 0 {
            let clamped = min(max(dy, -5), 5)
            let factor = exp(clamped * 0.11)
            gs.lens.zoomBy(factor: factor, anchorOffset: anchor)
        } else if dx != 0 {
            gs.lens.scroll(by: CGSize(width: dx * 28, height: 0), phase: .ended)
        }
    }

    /// Route trackpad pinch magnification into continuous cursor-anchored zoom.
    func handleMagnify(_ event: NSEvent) {
        let anchor = cursorOffsetFromViewportCenter()
        state.gridState.lens.magnify(
            by: event.magnification,
            phase: event.phase,
            anchorOffset: anchor
        )
    }

    /// Cursor offset relative to the honeycomb viewport center in SwiftUI view
    /// coordinates (y-down). Returns `.zero` if the cursor is outside the panel.
    private func cursorOffsetFromViewportCenter() -> CGSize {
        let mouse = NSEvent.mouseLocation
        let frame = gridWindow.panel.frame
        guard frame.contains(mouse) else { return .zero }
        let topSafeInset: CGFloat = state.profilePills.count > 1 ? 86 : 52
        let localX = mouse.x - frame.minX
        let localY = frame.maxY - mouse.y
        let centreX = frame.width / 2
        let centreY = topSafeInset + max(1, frame.height - topSafeInset) / 2
        return CGSize(width: localX - centreX, height: localY - centreY)
    }

    /// Mirror of the column formula in `HoneycombGridView`: 7-9 columns most
    /// of the time, clamped to 5..13. Lives here so the key monitor can step
    /// the keyboard selection by full rows without re-rendering.
    private func columnsEstimate() -> Int {
        let count = max(state.gridState.filteredApps.count, 1)
        let raw = Int(ceil(Double(count).squareRoot() * 1.35))
        return min(13, max(5, raw))
    }

    /// Move the grid selection to the visual neighbour: ±1 horizontally,
    /// ±columns vertically. Stepping glides the lens smoothly to the app.
    private func stepSelection(by delta: Int, columns: Int) {
        let gs = state.gridState
        gs.hoveredBundleID = nil
        let next = gs.neighbourBundleID(of: gs.selectedBundleID, delta: delta, columns: columns)
        gs.selectedBundleID = next
        if let next {
            gs.lens.centre(on: next)
        }
    }
}
