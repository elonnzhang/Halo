import AppKit
import SwiftUI
import HaloCore
import HaloUI

/// Practice Arena: a regular titled window where the user drills the
/// active profile's wheel (direction + identity colour) without switching
/// apps. Everything stays in-process: no Accessibility, no global hotkey,
/// no networking. Input is mouse hover/click plus local key events that only
/// fire while this window is key.
@MainActor
final class PracticeWindowController: NSObject, NSWindowDelegate {
    static let shared = PracticeWindowController()

    private var window: NSWindow?
    private var model: PracticeArenaModel?
    private var keyMonitor: Any?

    func show(prefs: AppPreferences) {
        if let window {
            NSApp.setActivationPolicy(.regular)
            window.makeKeyAndOrderFront(nil)
            activateApp()
            return
        }

        let model = PracticeArenaModel(prefs: prefs)
        let host = NSHostingController(rootView: PracticeArenaView(model: model))
        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 720),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        w.title = NSLocalizedString("Practice Arena — Halo", comment: "Practice window title")
        w.contentViewController = host
        w.isReleasedWhenClosed = false
        w.isRestorable = false
        w.delegate = self

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        if let visible = screen?.visibleFrame {
            let size = w.frame.size
            w.setFrameOrigin(NSPoint(
                x: visible.midX - size.width / 2,
                y: visible.midY - size.height / 2
            ))
        }

        self.window = w
        self.model = model
        installKeyMonitor()

        NSApp.setActivationPolicy(.regular)
        w.makeKeyAndOrderFront(nil)
        activateApp()
    }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow, closing === window else { return }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        model?.stop()
        model = nil
        window = nil
        // Settings may still be open (Practice is launched from there);
        // only drop back to a menu-bar-only app when nothing else is up.
        let otherWindowVisible = NSApp.windows.contains {
            $0 !== closing && $0.isVisible && $0.styleMask.contains(.titled)
        }
        if !otherWindowVisible {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // Only this window's key events; Settings and other windows
            // keep their arrow / digit keys.
            guard let self, let window = self.window, event.window === window else { return event }
            if Int(event.keyCode) == 53 { // Esc
                window.performClose(nil)
                return nil
            }
            // Leave ⌘-shortcuts (⌘W, ⌘Q, ⌘M) to the menu system.
            if event.modifierFlags.contains(.command) { return event }
            return self.model?.handleKey(keyCode: Int(event.keyCode)) == true ? nil : event
        }
    }

    private func activateApp() {
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}

// MARK: - Model

/// Short-lived result shown after each submission before the next round.
struct PracticeFeedback: Equatable {
    let attempt: PracticeAttempt
}

/// One wheel slot plus its resolved icon, snapshotted when a run starts.
struct PracticeSlotVisual {
    let target: PracticeTarget
    let icon: NSImage?
    /// N / NE / … for slots on a compass point, else the 1-based number.
    let directionLabel: String
}

@MainActor
final class PracticeArenaModel: ObservableObject {
    @Published private(set) var mode: PracticeMode = .guided
    @Published private(set) var session: PracticeSession
    @Published private(set) var visuals: [PracticeSlotVisual] = []
    @Published var hoverSlot: Int?
    @Published private(set) var feedback: PracticeFeedback?
    @Published private(set) var lastReactionMs: Int?
    /// Bumped on every miss; drives the wheel's shake animation.
    @Published private(set) var missCount = 0

    private let prefs: AppPreferences
    private let extractor = DominantColorExtractor()
    private var roundStartedAt = ProcessInfo.processInfo.systemUptime
    private var feedbackTask: Task<Void, Never>?

    init(prefs: AppPreferences) {
        self.prefs = prefs
        self.session = PracticeSession(mode: .guided, slots: [], seed: 0)
        start(mode: .guided)
    }

    var slotCount: Int { session.slotCount }

    /// Slot the UI should point at: the just-answered target while feedback
    /// is on screen, otherwise the live round's target.
    var displayedTarget: PracticeTarget? {
        if let feedback, session.slots.indices.contains(feedback.attempt.targetSlot) {
            return session.slots[feedback.attempt.targetSlot]
        }
        return session.currentTarget
    }

    var showsSummary: Bool { session.isCompleted && feedback == nil }

    var summary: PracticeSummary? {
        if case .completed(let summary) = session.state { return summary }
        return nil
    }

    /// 1-based round shown in the HUD. While feedback is on screen it stays
    /// on the round just answered.
    var displayedRound: Int {
        let total = session.targets.count
        let round = feedback != nil ? session.attempts.count : session.attempts.count + 1
        return max(1, min(round, total))
    }

    var hasPinnedApps: Bool { session.slots.contains { $0.bundleID != nil } }
    var hasColoredApps: Bool { session.slots.filter { $0.color != nil }.count >= 2 }

    func start(mode: PracticeMode) {
        cancelFeedback()
        self.mode = mode
        let snapshot = Self.snapshot(prefs: prefs, extractor: extractor)
        visuals = snapshot
        session = PracticeSession(mode: mode, slots: snapshot.map(\.target), seed: Self.randomSeed())
        resetRoundState()
    }

    /// Same mode, fresh shuffle (guided keeps its fixed order).
    func playAgain() {
        cancelFeedback()
        session.restart(seed: Self.randomSeed())
        resetRoundState()
    }

    func stop() {
        cancelFeedback()
    }

    func choose(slot: Int) {
        guard feedback == nil, !session.isCompleted, (0..<slotCount).contains(slot) else { return }
        let elapsed = Int(((ProcessInfo.processInfo.systemUptime - roundStartedAt) * 1000).rounded())
        let attempt = session.submit(slotIndex: slot, elapsedMs: elapsed)
        guard attempt.targetSlot >= 0 else { return }
        lastReactionMs = attempt.reactionTimeMs
        if attempt.isCorrect {
            SoundEffectPlayer.shared.play(.commit)
        } else {
            withAnimation(.linear(duration: 0.42)) { missCount += 1 }
        }
        withAnimation(.easeOut(duration: 0.18)) { feedback = PracticeFeedback(attempt: attempt) }

        let delay: UInt64 = attempt.isCorrect ? 380_000_000 : 850_000_000
        feedbackTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            guard let self, !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.2)) { self.feedback = nil }
            self.roundStartedAt = ProcessInfo.processInfo.systemUptime
        }
    }

    /// Returns true when the key was consumed.
    func handleKey(keyCode: Int) -> Bool {
        if showsSummary {
            if keyCode == 36 || keyCode == 76 { playAgain(); return true }
            return false
        }
        switch keyCode {
        case 123, 126: // ← ↑, same direction mapping as the live wheel
            moveSelection(by: -1); return true
        case 124, 125: // → ↓
            moveSelection(by: 1); return true
        case 36, 76, 49: // Return, keypad Enter, Space
            if let hoverSlot { choose(slot: hoverSlot) }
            return true
        default:
            if let slot = Self.digitSlot(forKeyCode: keyCode) {
                if slot < slotCount {
                    hoverSlot = slot
                    choose(slot: slot)
                }
                return true
            }
            return false
        }
    }

    private func moveSelection(by delta: Int) {
        guard slotCount > 0, feedback == nil else { return }
        hoverSlot = SlotCycle.nextIndex(
            delta: delta,
            slotCount: slotCount,
            currentHover: hoverSlot,
            scrollAnchor: nil
        )
        SoundEffectPlayer.shared.play(.slide)
    }

    private func resetRoundState() {
        hoverSlot = nil
        lastReactionMs = nil
        missCount = 0
        roundStartedAt = ProcessInfo.processInfo.systemUptime
    }

    private func cancelFeedback() {
        feedbackTask?.cancel()
        feedbackTask = nil
        feedback = nil
    }

    // MARK: Helpers

    /// Same keyCode table as `InputMonitorCoordinator.handleKeyDown`:
    /// 1–9, 0, -, = map to slots 0…11.
    static func digitSlot(forKeyCode keyCode: Int) -> Int? {
        switch keyCode {
        case 18: return 0   // 1
        case 19: return 1   // 2
        case 20: return 2   // 3
        case 21: return 3   // 4
        case 23: return 4   // 5
        case 22: return 5   // 6
        case 26: return 6   // 7
        case 28: return 7   // 8
        case 25: return 8   // 9
        case 29: return 9   // 0
        case 27: return 10  // -
        case 24: return 11  // =
        default: return nil
        }
    }

    static func keyGlyph(forSlot index: Int) -> String? {
        let table = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0", "−", "="]
        return table.indices.contains(index) ? table[index] : nil
    }

    private static func randomSeed() -> UInt64 {
        UInt64.random(in: .min ... .max)
    }

    /// Reads the active profile's slot count, pins and conflict-resolved
    /// identity colours (override first, then the icon-derived colour,
    /// resolved via `IdentityConflictResolver` just like the live wheel).
    private static func snapshot(prefs: AppPreferences, extractor: DominantColorExtractor) -> [PracticeSlotVisual] {
        let n = prefs.slotCount
        let pins = prefs.pinnedBundleIDs
        let icons: [NSImage?] = (0..<n).map { i in
            guard pins.indices.contains(i), let bundleID = pins[i] else { return nil }
            return AppIconResolver.icon(for: bundleID)
        }
        let candidates: [IdentityColor?] = (0..<n).map { i in
            guard pins.indices.contains(i), let bundleID = pins[i] else { return nil }
            return prefs.identityOverride(for: bundleID) ?? icons[i].flatMap { extractor.extract(from: $0) }
        }
        let resolved = IdentityConflictResolver().resolve(
            candidates: candidates,
            usageOrder: Array(0..<n),
            n: n
        )
        return (0..<n).map { i in
            let direction = PracticeSession.compassLabel(slot: i, slotCount: n) ?? "\(i + 1)"
            guard pins.indices.contains(i), let bundleID = pins[i] else {
                let name = String(format: NSLocalizedString("Slot %d", comment: ""), i + 1)
                return PracticeSlotVisual(
                    target: PracticeTarget(slotIndex: i, appName: name),
                    icon: nil,
                    directionLabel: direction
                )
            }
            let resolvedColor: IdentityColor? = candidates[i] != nil ? resolved[i] : nil
            return PracticeSlotVisual(
                target: PracticeTarget(
                    slotIndex: i,
                    appName: appName(for: bundleID),
                    bundleID: bundleID,
                    color: resolvedColor
                ),
                icon: icons[i],
                directionLabel: direction
            )
        }
    }

    private static func appName(for bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return bundleID
        }
        return (url.lastPathComponent as NSString).deletingPathExtension
    }
}

// MARK: - Root view

private struct PracticeArenaView: View {
    @ObservedObject var model: PracticeArenaModel

    var body: some View {
        VStack(spacing: 16) {
            modePicker
            if model.showsSummary, let summary = model.summary {
                Spacer(minLength: 0)
                PracticeSummaryView(summary: summary, model: model)
                Spacer(minLength: 0)
            } else {
                hud
                PracticeTargetCard(model: model)
                PracticeWheel(model: model)
                    .frame(maxHeight: .infinity)
                footer
            }
        }
        .padding(24)
        .frame(width: 600, height: 720)
    }

    private var modePicker: some View {
        VStack(spacing: 6) {
            Picker("Mode", selection: Binding(
                get: { model.mode },
                set: { model.start(mode: $0) }
            )) {
                ForEach(PracticeMode.allCases, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Text(model.mode.blurb)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private var hud: some View {
        HStack(spacing: 16) {
            ProgressView(value: model.session.progress)
                .progressViewStyle(.linear)
                .animation(.easeOut(duration: 0.25), value: model.session.progress)
            hudChip(
                systemImage: "number",
                text: String(format: NSLocalizedString("Round %d/%d", comment: "Practice HUD progress"),
                             model.displayedRound,
                             model.session.targets.count)
            )
            hudChip(
                systemImage: "flame",
                text: String(format: NSLocalizedString("Streak %d", comment: "Practice HUD streak"),
                             model.session.currentStreak)
            )
            hudChip(
                systemImage: "timer",
                text: model.lastReactionMs.map {
                    String(format: NSLocalizedString("%d ms", comment: "Reaction time in milliseconds"), $0)
                } ?? "— ms"
            )
        }
    }

    private func hudChip(systemImage: String, text: String) -> some View {
        Label {
            Text(verbatim: text).monospacedDigit()
        } icon: {
            Image(systemName: systemImage)
        }
        .font(.system(size: 12, weight: .medium, design: .rounded))
        .foregroundStyle(.secondary)
        .fixedSize()
    }

    private var footer: some View {
        VStack(spacing: 4) {
            Text("Hover and click, or use ← → and Return. Number keys 1–9 0 - = pick a slot directly. Esc closes.")
            if !model.hasPinnedApps {
                Text("Pin apps under Settings → Apps to practise with your own wheel.")
            } else if model.mode == .colorMemory && !model.hasColoredApps {
                Text("Color Memory works best with two or more apps that have an identity colour.")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
    }
}

private extension PracticeMode {
    var title: LocalizedStringKey {
        switch self {
        case .guided: return "Guided"
        case .speedDrill: return "Speed Drill"
        case .colorMemory: return "Color Memory"
        }
    }

    var blurb: LocalizedStringKey {
        switch self {
        case .guided: return "Point at the four main directions, one at a time."
        case .speedDrill: return "Random pinned apps. Hit each one as fast as you can."
        case .colorMemory: return "Icons and names hidden. Find the app by colour and direction."
        }
    }
}

// MARK: - Target card

private struct PracticeTargetCard: View {
    @ObservedObject var model: PracticeArenaModel

    var body: some View {
        HStack(spacing: 14) {
            badge
                .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: headline)
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                Text(verbatim: subline)
                    .font(.system(size: 12))
                    .foregroundStyle(feedbackColor ?? .secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder((feedbackColor ?? Color.primary).opacity(feedbackColor == nil ? 0.08 : 0.55),
                              lineWidth: 1)
        )
    }

    private var target: PracticeTarget? { model.displayedTarget }

    private var visual: PracticeSlotVisual? {
        guard let target, model.visuals.indices.contains(target.slotIndex) else { return nil }
        return model.visuals[target.slotIndex]
    }

    @ViewBuilder
    private var badge: some View {
        switch model.mode {
        case .guided:
            ZStack {
                Circle().fill(Color.accentColor.opacity(0.16))
                Image(systemName: "location.north.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .rotationEffect(.degrees(targetAngle))
            }
        case .speedDrill:
            if let icon = visual?.icon {
                Image(nsImage: icon).resizable().interpolation(.high).scaledToFit()
            } else {
                ZStack {
                    Circle().fill(Color.primary.opacity(0.08))
                    Text(verbatim: visual?.directionLabel ?? "")
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                }
            }
        case .colorMemory:
            Circle()
                .fill(target?.color?.swiftUIColor ?? Color.primary.opacity(0.15))
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.8))
                .shadow(color: (target?.color?.swiftUIColor ?? .clear).opacity(0.6), radius: 8)
        }
    }

    private var targetAngle: Double {
        guard let target, model.slotCount > 0 else { return 0 }
        return Double(target.slotIndex) * 360 / Double(model.slotCount)
    }

    private var headline: String {
        guard let target else { return "" }
        switch model.mode {
        case .guided:
            let direction = visual?.directionLabel ?? "\(target.slotIndex + 1)"
            return String(format: NSLocalizedString("Point to %@", comment: "Guided practice prompt"), direction)
        case .speedDrill, .colorMemory:
            return String(format: NSLocalizedString("Hit %@", comment: "Practice target prompt"), target.appName)
        }
    }

    private var subline: String {
        if let feedback = model.feedback {
            return feedback.attempt.isCorrect
                ? String(format: NSLocalizedString("Hit · %d ms", comment: "Practice hit feedback"),
                         feedback.attempt.reactionTimeMs)
                : NSLocalizedString("Missed. The glowing slot was the target.", comment: "Practice miss feedback")
        }
        switch model.mode {
        case .guided:
            return target?.bundleID != nil ? (target?.appName ?? "") : NSLocalizedString("Follow the pulsing slot.", comment: "")
        case .speedDrill:
            return NSLocalizedString("Find it on the wheel.", comment: "")
        case .colorMemory:
            return NSLocalizedString("Match the colour to its direction.", comment: "")
        }
    }

    private var feedbackColor: Color? {
        guard let feedback = model.feedback else { return nil }
        return feedback.attempt.isCorrect ? PracticePalette.hit : PracticePalette.miss
    }
}

private enum PracticePalette {
    static let hit = Color(red: 0.20, green: 0.80, blue: 0.45)
    static let miss = Color(red: 0.95, green: 0.38, blue: 0.32)
}

// MARK: - Wheel

private struct PracticeWheel: View {
    @ObservedObject var model: PracticeArenaModel

    private let diameter: CGFloat = 340
    private let hubDiameter: CGFloat = 92
    private let iconSize: CGFloat = 40

    private var iconRadius: CGFloat {
        let visibleOuter = diameter / 2 * 0.84
        return (visibleOuter + hubDiameter / 2) / 2
    }

    private var n: Int { model.slotCount }

    var body: some View {
        ZStack {
            background
            ForEach(0..<n, id: \.self) { slot in
                sector(slot)
            }
            if model.mode == .guided, model.feedback == nil, let target = model.displayedTarget {
                PulsingSector(index: target.slotIndex, sectorCount: n)
                    .frame(width: diameter, height: diameter)
                    .allowsHitTesting(false)
            }
            ForEach(0..<n, id: \.self) { slot in
                slotContent(slot)
                    .offset(offset(slot: slot, radius: iconRadius))
            }
            ForEach(0..<n, id: \.self) { slot in
                if let glyph = PracticeArenaModel.keyGlyph(forSlot: slot) {
                    Text(verbatim: glyph)
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(.tertiary)
                        .offset(offset(slot: slot, radius: diameter / 2 + 12))
                }
            }
            hub
            hitArea
        }
        .frame(width: diameter + 40, height: diameter + 40)
        .modifier(ShakeEffect(shakes: CGFloat(model.missCount)))
    }

    private var background: some View {
        ZStack {
            Circle().fill(.ultraThinMaterial)
            Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8)
        }
        .frame(width: diameter, height: diameter)
        .shadow(color: .black.opacity(0.18), radius: 14, x: 0, y: 6)
    }

    private func sector(_ slot: Int) -> some View {
        let shape = SectorShape(index: slot, sectorCount: n, gapDegrees: 1.0)
        return shape
            .fill(fill(for: slot))
            .overlay(shape.stroke(stroke(for: slot), lineWidth: strokeWidth(for: slot)))
            .frame(width: diameter, height: diameter)
            .shadow(color: glow(for: slot), radius: 12)
            .allowsHitTesting(false)
            .animation(.easeOut(duration: 0.14), value: model.hoverSlot)
    }

    private func color(of slot: Int) -> IdentityColor? {
        model.session.slots.indices.contains(slot) ? model.session.slots[slot].color : nil
    }

    private func fill(for slot: Int) -> Color {
        let hovered = model.hoverSlot == slot
        if let feedback = model.feedback {
            if slot == feedback.attempt.targetSlot {
                // Hit or miss, the target lights up so a miss shows the
                // correct direction.
                return PracticePalette.hit.opacity(0.38)
            }
            if slot == feedback.attempt.chosenSlot, !feedback.attempt.isCorrect {
                return PracticePalette.miss.opacity(0.30)
            }
        }
        let base: Double = model.mode == .colorMemory ? 0.42 : 0.12
        if let c = color(of: slot) {
            return c.swiftUIColor(opacity: hovered ? min(base + 0.25, 0.8) : base)
        }
        return Color.primary.opacity(hovered ? 0.14 : 0.04)
    }

    private func stroke(for slot: Int) -> Color {
        if model.hoverSlot == slot { return Color.accentColor.opacity(0.8) }
        return Color.primary.opacity(0.06)
    }

    private func strokeWidth(for slot: Int) -> CGFloat {
        model.hoverSlot == slot ? 2 : 0.5
    }

    private func glow(for slot: Int) -> Color {
        guard let feedback = model.feedback, slot == feedback.attempt.targetSlot else { return .clear }
        return PracticePalette.hit.opacity(0.7)
    }

    @ViewBuilder
    private func slotContent(_ slot: Int) -> some View {
        let visual = model.visuals.indices.contains(slot) ? model.visuals[slot] : nil
        // Color Memory hides icons until the round is answered, so hovering
        // cannot peek before committing.
        let revealed = model.mode != .colorMemory
            || model.feedback?.attempt.targetSlot == slot
            || model.feedback?.attempt.chosenSlot == slot
        Group {
            if revealed, let icon = visual?.icon {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: iconSize, height: iconSize)
            } else {
                Text(verbatim: visual?.directionLabel ?? "\(slot + 1)")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .frame(width: iconSize, height: iconSize)
            }
        }
        .scaleEffect(model.hoverSlot == slot ? 1.12 : 1)
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: model.hoverSlot)
        .animation(.easeOut(duration: 0.15), value: revealed)
        .allowsHitTesting(false)
    }

    private var hub: some View {
        ZStack {
            Circle()
                .fill(Color.primary.opacity(0.06))
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
            VStack(spacing: 2) {
                if let slot = model.hoverSlot,
                   model.visuals.indices.contains(slot),
                   model.mode != .colorMemory || model.feedback != nil {
                    Text(verbatim: model.visuals[slot].target.appName)
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                } else {
                    Text("Halo")
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .foregroundStyle(.tint)
                }
            }
            .padding(8)
        }
        .frame(width: hubDiameter, height: hubDiameter)
        .allowsHitTesting(false)
    }

    /// Transparent disc that owns hover + click hit-testing via
    /// `RadialGeometry.sectorIndex`, so the arena uses exactly the live
    /// wheel's angular math.
    private var hitArea: some View {
        Color.clear
            .frame(width: diameter, height: diameter)
            .contentShape(Circle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let location):
                    let slot = sectorIndex(at: location)
                    if slot != model.hoverSlot { model.hoverSlot = slot }
                case .ended:
                    model.hoverSlot = nil
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onEnded { value in
                        if let slot = sectorIndex(at: value.location) {
                            model.choose(slot: slot)
                        }
                    }
            )
    }

    private func sectorIndex(at location: CGPoint) -> Int? {
        RadialGeometry.sectorIndex(
            forGestureLocation: location,
            panelScale: 1,
            totalDiameter: diameter,
            sectorCount: n,
            innerRadius: hubDiameter / 2,
            outerRadius: diameter / 2
        )
    }

    private func offset(slot: Int, radius: CGFloat) -> CGSize {
        let p = RadialGeometry.center(of: slot, sectorCount: n, radius: radius)
        return CGSize(width: p.x, height: -p.y)
    }
}

/// Soft breathing ring on the guided target sector.
private struct PulsingSector: View {
    let index: Int
    let sectorCount: Int
    @State private var pulse = false

    var body: some View {
        SectorShape(index: index, sectorCount: sectorCount, gapDegrees: 1.0)
            .stroke(Color.accentColor, lineWidth: 3)
            .shadow(color: Color.accentColor.opacity(0.8), radius: pulse ? 14 : 4)
            .opacity(pulse ? 0.95 : 0.35)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                    pulse = true
                }
            }
            .id(index)
    }
}

/// Horizontal shake; each increment of `shakes` plays one wobble.
private struct ShakeEffect: GeometryEffect {
    var shakes: CGFloat

    var animatableData: CGFloat {
        get { shakes }
        set { shakes = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 7 * sin(shakes * .pi * 4), y: 0))
    }
}

// MARK: - Summary

private struct PracticeSummaryView: View {
    let summary: PracticeSummary
    @ObservedObject var model: PracticeArenaModel

    var body: some View {
        VStack(spacing: 22) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 44))
                .foregroundStyle(PracticePalette.hit)
            Text("Practice complete")
                .font(.system(size: 24, weight: .bold, design: .rounded))
            Text(summary.mode.title)
                .foregroundStyle(.secondary)

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
                stat("Accuracy", value: "\(Int((summary.accuracy * 100).rounded()))%",
                     detail: "\(summary.correctCount)/\(summary.totalRounds)")
                stat("Median reaction", value: msText(summary.medianReactionMs), detail: nil)
                stat("Fastest", value: msText(summary.bestReactionMs), detail: nil)
                stat("Longest streak", value: "\(summary.longestStreak)", detail: nil)
            }
            .frame(maxWidth: 420)

            HStack(spacing: 12) {
                Button {
                    model.playAgain()
                } label: {
                    Label("Play Again", systemImage: "arrow.counterclockwise")
                        .frame(minWidth: 120)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Menu {
                    ForEach(PracticeMode.allCases.filter { $0 != summary.mode }, id: \.self) { mode in
                        Button { model.start(mode: mode) } label: { Text(mode.title) }
                    }
                } label: {
                    Text("Switch Mode")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .controlSize(.large)
            }
        }
    }

    private func msText(_ ms: Int) -> String {
        ms > 0 ? String(format: NSLocalizedString("%d ms", comment: "Reaction time in milliseconds"), ms) : "—"
    }

    private func stat(_ title: LocalizedStringKey, value: String, detail: String?) -> some View {
        VStack(spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(verbatim: value)
                .font(.system(size: 26, weight: .semibold, design: .rounded))
                .monospacedDigit()
            // Keep every tile the same height whether or not it has a detail.
            Text(verbatim: detail ?? " ")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
    }
}
