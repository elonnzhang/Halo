import AppKit
import SwiftUI
import HaloCore

/// Full-screen ALL launcher view hosting `HoneycombLensView` and its chrome.
///
/// Composition
/// -----------
/// 1. Subtle Liquid Glass backdrop (real `NSVisualEffectView` so blend
///    modes work in the non-activating panel) + soft centre glow.
/// 2. `HoneycombLensView` (onevra-style lens honeycomb).
/// 3. App Center header (top-left).
/// 4. Optional search chip (top-centre, only when query non-empty).
/// 5. Optional selected-app name (bottom-centre).
/// 6. ProfileTabBar — locked to the wheel's pre-grid screen position
///    so toggling between wheel and grid leaves it visually still.
public struct HoneycombGridView: View {
    @ObservedObject var state: HaloState
    @ObservedObject var gridState: GridState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Drives the entry bloom animation. 0 = pre-summon, 1 = settled.
    @State private var appearProgress: Double = 0
    @State private var entryTask: Task<Void, Never>?

    public static let baseIconSize = HoneycombLensGeometry.baseIconSize
    public static let baseSpacing = HoneycombLensGeometry.baseSpacing

    public init(state: HaloState) {
        self.state = state
        self.gridState = state.gridState
    }

    public var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .top) {
                backdrop
                gridAtmosphere(in: proxy.size)
                if gridState.isLoading && gridState.apps.isEmpty {
                    loadingHint
                } else {
                    HoneycombLensView(
                        gridState: gridState, active: state.isGridMode, appear: appearProgress,
                        strip: stripExclusionRect(viewSize: proxy.size),
                        onCommit: { state.onCommit?() })
                }
                appCenterHeader
                searchChip(in: proxy.size)
                selectionBadge(in: proxy.size)
                profileStripOverlay(viewSize: proxy.size)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .contentShape(Rectangle())
            .onAppear {
                if state.isGridMode { animateEntry() }
            }
            .onChange(of: state.isGridMode) { visible in
                if visible { animateEntry() }
                else { stopEntryAnimation() }
            }
            .onChange(of: gridState.apps.isEmpty) { empty in
                if !empty, state.isGridMode { animateEntry() }
            }
            .onChange(of: reduceMotion) { enabled in
                if enabled {
                    stopEntryAnimation()
                    appearProgress = 1
                }
            }
            .onDisappear { stopEntryAnimation() }
        }
    }

    // MARK: - Backdrop

    /// Light Liquid Glass — `NSVisualEffectView` blurs the wallpaper
    /// behind so the cluster reads with focus, but the mask is gentle
    /// (≈18 % black) so the wheel ↔ grid cross-fade still feels
    /// continuous rather than "open a new layer". A radial vignette
    /// pulls focus toward the centre without darkening foreground
    /// icons (rendered above this layer).
    @ViewBuilder
    private var backdrop: some View {
        ZStack {
            VisualEffectBackground(
                material: .hudWindow,
                blendingMode: .behindWindow,
                state: .active,
                emphasized: true
            )
            .opacity(0.78)
            Color.black.opacity(0.28)
            LinearGradient(
                colors: [
                    Color.white.opacity(0.035),
                    Color.black.opacity(0.04),
                    Color.black.opacity(0.18),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .blendMode(.softLight)
            RadialGradient(
                colors: [Color.black.opacity(0.0), Color.black.opacity(0.34)],
                center: .center,
                startRadius: 260,
                endRadius: 1040
            )
            .blendMode(.multiply)
        }
        .ignoresSafeArea()
    }

    @ViewBuilder
    private var loadingHint: some View {
        VStack(spacing: 12) {
            ProgressView()
                .progressViewStyle(.circular)
                .controlSize(.large)
            Text("Indexing applications...")
                .font(.system(size: 13))
                .foregroundStyle(Color.white.opacity(0.7))
        }
    }

    @ViewBuilder
    private var appCenterHeader: some View {
        HStack(spacing: 8) {
            Image(systemName: "square.grid.3x3.fill")
                .font(.system(size: 13, weight: .semibold))
            VStack(alignment: .leading, spacing: 0) {
                Text("App Center")
                    .font(.system(size: 12, weight: .semibold))
                if !gridState.apps.isEmpty {
                    Text(String.localizedStringWithFormat(
                        NSLocalizedString("%d apps", comment: "App Center catalogue count"),
                        gridState.apps.count
                    ))
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .foregroundStyle(Color.white.opacity(0.55))
                }
            }
        }
        .foregroundStyle(Color.white.opacity(0.88))
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .background(Capsule(style: .continuous).fill(.ultraThinMaterial))
        .overlay(Capsule(style: .continuous).strokeBorder(Color.white.opacity(0.10), lineWidth: 0.6))
        .padding(.top, 24)
        .padding(.leading, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func gridAtmosphere(in viewSize: CGSize) -> some View {
        let active = gridState.selectedBundleID != nil || !gridState.searchQuery.isEmpty
        // The wheel pairs its specular arc with a halo rim so the
        // highlight reads as glass reflecting off a known edge. The
        // grid panel is full-screen with no rim, so dropping the same
        // arc in floats it as a free-standing curve in mid-air. Keep
        // just the soft centre glow.
        Circle()
            .fill(
                RadialGradient(
                    colors: [Color.white.opacity(active ? 0.10 : 0.055), Color.clear],
                    center: .center,
                    startRadius: 0,
                    endRadius: min(viewSize.width, viewSize.height) * 0.38
                )
            )
            .frame(width: min(viewSize.width, viewSize.height) * 0.82)
            .blendMode(.plusLighter)
            .opacity(0.48)
            .position(x: viewSize.width / 2, y: viewSize.height / 2)
            .allowsHitTesting(false)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: active)
    }

    /// Bounding rect (in grid local coords) that the ProfileTabBar
    /// occupies, expanded by a small margin so the lens keeps a visible
    /// gap. `nil` when the strip isn't visible (single pill → ProfileTabBar
    /// renders nothing) so the lens uses the whole viewport.
    private func stripExclusionRect(viewSize: CGSize) -> CGRect? {
        guard state.profilePills.count > 1 else { return nil }
        let centre = stripScreenPosition(in: viewSize)
        // Width estimate matches the rendered pill row closely. Each
        // text pill is about 56pt wide (12pt SemiBold name + 24pt h-pad
        // + 4pt gap), and the ALL icon-only pill is ~32pt. Slightly
        // overshoot per pill so long profile names still fit, but
        // don't pad heavily — that just leaves dead space around the
        // strip in grid mode.
        let pillCount = max(state.profilePills.count, 2)
        let estimatedWidth = CGFloat(pillCount) * 58 + 8
        let estimatedHeight: CGFloat = 32
        let pad: CGFloat = 4
        return CGRect(
            x: centre.x - estimatedWidth / 2 - pad,
            y: centre.y - estimatedHeight / 2 - pad,
            width: estimatedWidth + 2 * pad,
            height: estimatedHeight + 2 * pad
        )
    }

    // MARK: - Search chip

    /// Floating glass capsule that surfaces when the user types. The
    /// search query lives in `gridState.searchQuery`; AppDelegate's
    /// keyMonitor pipes alphanumeric / backspace keystrokes into it
    /// while in grid mode.
    @ViewBuilder
    private func searchChip(in viewSize: CGSize) -> some View {
        if !gridState.searchQuery.isEmpty {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13, weight: .medium))
                Text(gridState.searchQuery)
                    .font(.system(size: 14, weight: .medium))
                    .lineLimit(1)
                Text("\(gridState.filteredApps.count)")
                    .font(.system(size: 11, weight: .regular).monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.55))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color.white.opacity(0.10))
                    )
            }
            .foregroundStyle(Color.white.opacity(0.95))
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(
                Capsule(style: .continuous)
                    .fill(.ultraThinMaterial)
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.6)
            )
            .shadow(color: .black.opacity(0.45), radius: 10, y: 3)
            .padding(.top, 24)
            .frame(maxWidth: .infinity, alignment: .top)
            .frame(height: 80, alignment: .top)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .transition(.move(edge: .top).combined(with: .opacity))
            .animation(.easeOut(duration: 0.16), value: gridState.searchQuery)
            .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private func selectionBadge(in viewSize: CGSize) -> some View {
        if let selectedID = gridState.selectedBundleID,
           let selected = gridState.apps.first(where: { $0.bundleID == selectedID }) {
            let badge = HStack(spacing: 8) {
                if let icon = AppIconResolver.icon(for: selected.bundleID) {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 22, height: 22)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(selected.name)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Text("Press Return to open")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.55))
                }
            }
            .foregroundStyle(Color.white.opacity(0.95))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Capsule(style: .continuous).fill(.ultraThinMaterial))
            .overlay(Capsule(style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 0.6))
            .shadow(color: .black.opacity(0.36), radius: 8, y: 2)
            .fixedSize()
            .allowsHitTesting(false)

            // Fixed bottom-centre position (spec: "应用名称在下面固定
            // 显示"). The *content* follows selection, so the badge stays
            // put while its name/icon update as the pointer moves.
            badge
                .padding(.bottom, 28)
                .frame(maxWidth: .infinity, alignment: .top)
                .frame(maxHeight: .infinity, alignment: .bottom)
                // Cross-fade the content on selection change instead of the
                // slide-up, so a moving cursor doesn't make the pill jump.
                .animation(.easeOut(duration: 0.10), value: selectedID)
        }
    }

    // MARK: - Profile strip overlay (locked to wheel position)

    @ViewBuilder
    private func profileStripOverlay(viewSize: CGSize) -> some View {
        let stripPos = stripScreenPosition(in: viewSize)
        // Wheel side scales the entire RadialView (incl. its own
        // ProfileTabBar) via `.scaleEffect(panelScale)` on the root.
        // Grid is full-screen so we can't scale the whole panel —
        // scale just the TabBar so it matches the wheel's strip
        // size when the user has a non-1.0 panelScale.
        ProfileTabBar(
            pills: state.profilePills,
            activeID: state.activeProfileID,
            onSwitch: { id in state.onSwitchProfile?(id) }
        )
        .scaleEffect(HaloUI.Geometry.panelScale)
        .position(stripPos)
        .allowsHitTesting(state.profilePills.count > 1)
    }

    private func stripScreenPosition(in viewSize: CGSize) -> CGPoint {
        let stripHalfHeight: CGFloat = 16
        let panelScale = HaloUI.Geometry.panelScale
        let stripOffsetCocoa = panelScale
            * (HaloUI.Geometry.totalDiameter / 2 - 18 - stripHalfHeight)

        let cocoaCentre = state.center
        guard cocoaCentre != .zero,
              let screen = NSScreen.screens.first(where: { $0.frame.contains(cocoaCentre) })
                ?? NSScreen.main
        else {
            return CGPoint(x: viewSize.width / 2, y: 30)
        }
        let vf = screen.visibleFrame
        let localX = cocoaCentre.x - vf.minX
        let localY = vf.maxY - cocoaCentre.y
        let placeBelow = state.edgeAnchor == .top
        let stripY = placeBelow
            ? localY + stripOffsetCocoa
            : localY - stripOffsetCocoa
        return CGPoint(x: localX, y: stripY)
    }

    // MARK: - Entry animation

    private func animateEntry() {
        entryTask?.cancel()
        gridState.pointerSelectionSuppressed = true
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) { appearProgress = 0 }
        entryTask = Task { @MainActor in
            // Ensure the collapsed state is rendered before opening. The
            // hosting view survives orderOut, so onAppear alone isn't enough.
            await Task.yield()
            guard !Task.isCancelled, state.isGridMode else { return }
            withAnimation(.Halo.gridEnter(reduceMotion: reduceMotion)) { appearProgress = 1 }
            do { try await Task.sleep(nanoseconds: reduceMotion ? 60_000_000 : 520_000_000) }
            catch { return }
            gridState.pointerSelectionSuppressed = false
        }
    }

    private func stopEntryAnimation() {
        entryTask?.cancel()
        gridState.pointerSelectionSuppressed = false
    }
}
