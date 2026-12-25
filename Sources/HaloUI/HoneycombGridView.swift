import AppKit
import SwiftUI
import HaloCore

/// Full-screen ALL launcher view hosting `HoneycombLensView` and streamlined
/// Liquid Glass chrome.
///
/// Performance isolation:
/// - Does NOT observe `HoneycombLensModel` directly, so 120 Hz panning and
///   zooming never re-evaluate `backdrop`, `topChrome`, `ProfileTabBar`,
///   `searchPill`, or `selectionBadge`.
/// - Only the tiny `ZoomBadgeOverlay` subview observes `lens.zoomBadgePercent`.
public struct HoneycombGridView: View {
    @ObservedObject var state: HaloState
    @ObservedObject var gridState: GridState
    @ObservedObject private var prefs = AppPreferences.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var entryTask: Task<Void, Never>?

    public static let baseIconSize = HoneycombLensGeometry.baseIconSize
    public static let baseSpacing = HoneycombLensGeometry.baseSpacing

    private static let runningDotGreen = Color(red: 0.19, green: 0.84, blue: 0.36)

    public init(state: HaloState) {
        self.state = state
        self.gridState = state.gridState
    }

    private var topSafeInset: CGFloat {
        GridState.viewportTopSafeInset(
            profilePillCount: state.profilePills.count,
            menuBarInset: gridState.menuBarInset
        )
    }

    public var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .top) {
                backdrop
                gridAtmosphere(in: proxy.size)

                if gridState.isLoading && gridState.apps.isEmpty {
                    loadingHint
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    HoneycombLensView(
                        gridState: gridState,
                        active: state.isGridMode,
                        topSafeInset: topSafeInset,
                        onCommit: { state.onCommit?() }
                    )
                }

                topChrome
                bottomChrome
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .contentShape(Rectangle())
            .onAppear {
                if state.isGridMode { suppressHoverBriefly() }
            }
            .onChange(of: state.isGridMode) { visible in
                if visible { suppressHoverBriefly() }
                else { stopEntrySuppression() }
            }
            .onDisappear { stopEntrySuppression() }
        }
    }

    // MARK: - Backdrop & content-aware atmosphere

    @ViewBuilder
    private var backdrop: some View {
        let opacity = prefs.backdropOpacity
        ZStack {
            VisualEffectBackground(
                material: .hudWindow,
                blendingMode: .behindWindow,
                state: .active,
                emphasized: true,
                alpha: CGFloat(opacity)
            )
            RadialGradient(
                colors: [
                    Color.black.opacity(0.28 * opacity),
                    Color.black.opacity(0.42 * opacity),
                    Color.black.opacity(0.58 * opacity),
                ],
                center: .center,
                startRadius: 180,
                endRadius: 1080
            )
        }
        .ignoresSafeArea()
    }

    @ViewBuilder
    private func gridAtmosphere(in viewSize: CGSize) -> some View {
        let _ = gridState.identityColorRevision
        let activeID = gridState.hoveredBundleID ?? gridState.selectedBundleID
        let accent = activeID.flatMap { gridState.identityColor(for: $0) }
        let tintColor = accent?.swiftUIColor ?? Color.white
        let hasActiveTint = accent != nil
        let diameter = min(viewSize.width, viewSize.height) * 0.88

        Circle()
            .fill(
                RadialGradient(
                    colors: [
                        tintColor.opacity(hasActiveTint ? 0.15 : 0.055),
                        tintColor.opacity(hasActiveTint ? 0.045 : 0.015),
                        Color.clear,
                    ],
                    center: .center,
                    startRadius: 0,
                    endRadius: diameter * 0.5
                )
            )
            .frame(width: diameter, height: diameter)
            .blendMode(.plusLighter)
            .position(x: viewSize.width / 2, y: topSafeInset + (viewSize.height - topSafeInset) / 2)
            .allowsHitTesting(false)
            .animation(reduceMotion ? nil : .Halo.surface(reduceMotion: false), value: activeID)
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

    // MARK: - Unified top chrome (ProfileTabBar + subtle search pill)

    @ViewBuilder
    private var topChrome: some View {
        VStack(spacing: 10) {
            if state.profilePills.count > 1 {
                ProfileTabBar(
                    pills: state.profilePills,
                    activeID: state.activeProfileID,
                    onSwitch: { id in state.onSwitchProfile?(id) }
                )
                .scaleEffect(min(HaloUI.Geometry.panelScale, 1.15))
            }
            searchPill
        }
        .padding(.top, max(18, gridState.menuBarInset + 10))
        .frame(maxWidth: .infinity, alignment: .top)
    }

    @ViewBuilder
    private var searchPill: some View {
        let hasQuery = !gridState.searchQuery.isEmpty
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: hasQuery ? 13 : 11, weight: .medium))
                .foregroundStyle(Color.white.opacity(hasQuery ? 0.88 : 0.45))

            if hasQuery {
                Text(gridState.searchQuery)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.96))
                    .lineLimit(1)

                if let summary = gridState.searchMatchSummary {
                    let noMatch = summary.matched == 0
                    Text(verbatim: "\(summary.matched) / \(summary.total)")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(noMatch ? Color.orange.opacity(0.85) : Color.white.opacity(0.62))
                        .fixedSize()
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(
                            Capsule(style: .continuous)
                                .fill(noMatch ? Color.orange.opacity(0.14) : Color.white.opacity(0.10))
                        )
                        .accessibilityLabel(Text(String(format: NSLocalizedString("%1$d of %2$d apps match", bundle: .main, comment: "ALL search pill: matched over total app count"), summary.matched, summary.total)))
                }

                Button {
                    gridState.clearSearch()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.55))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Clear search"))
            } else {
                Text("Type to search")
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(Color.white.opacity(0.45))
            }
        }
        .padding(.horizontal, hasQuery ? 14 : 12)
        .padding(.vertical, hasQuery ? 7 : 5)
        .background(GlassCapsuleSurface(emphasized: hasQuery))
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(Color.white.opacity(hasQuery ? 0.16 : 0.08), lineWidth: 0.6)
        )
        .shadow(color: .black.opacity(hasQuery ? 0.36 : 0.16), radius: hasQuery ? 10 : 5, y: 2)
        .opacity(hasQuery ? 1.0 : 0.72)
        .allowsHitTesting(hasQuery)
        .animation(reduceMotion ? nil : .Halo.echo(reduceMotion: false), value: hasQuery)
    }

    // MARK: - Bottom chrome (isolated zoom pill + selection capsule)

    @ViewBuilder
    private var bottomChrome: some View {
        VStack(spacing: 8) {
            ZoomBadgeOverlay(lens: gridState.lens)
            selectionBadge
        }
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private var selectionBadge: some View {
        if let selectedID = gridState.selectedBundleID,
           let selected = gridState.apps.first(where: { $0.bundleID == selectedID }) {
            let isRunning = gridState.runningBundleIDs.contains(selected.bundleID)
            HStack(spacing: 8) {
                if let icon = AppIconResolver.icon(for: selected.bundleID) {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.medium)
                        .frame(width: 20, height: 20)
                }
                Text(selected.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.95))
                    .lineLimit(1)

                if isRunning {
                    Circle()
                        .fill(Self.runningDotGreen)
                        .frame(width: 5.5, height: 5.5)
                        .shadow(color: Self.runningDotGreen.opacity(0.75), radius: 2.5)
                }

                Text("↵")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.55))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Color.white.opacity(0.10))
                    )
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 7)
            .background(GlassCapsuleSurface(emphasized: true))
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.6)
            )
            .shadow(color: .black.opacity(0.36), radius: 10, y: 3)
            .fixedSize()
            .animation(Animation.Halo.snap(reduceMotion: reduceMotion), value: selectedID)
        }
    }

    // MARK: - Brief hover suppression during entry bloom

    private func suppressHoverBriefly() {
        entryTask?.cancel()
        gridState.pointerSelectionSuppressed = true
        entryTask = Task { @MainActor in
            do { try await Task.sleep(nanoseconds: reduceMotion ? 40_000_000 : 260_000_000) }
            catch { return }
            gridState.pointerSelectionSuppressed = false
        }
    }

    private func stopEntrySuppression() {
        entryTask?.cancel()
        gridState.pointerSelectionSuppressed = false
    }
}

/// Isolated subview for the fleeting Digital Crown zoom percentage pill so
/// zoom updates never invalidate `HoneycombGridView`'s backdrop or top chrome.
private struct ZoomBadgeOverlay: View {
    @ObservedObject var lens: HoneycombLensModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let pct = lens.zoomBadgePercent {
            HStack(spacing: 5) {
                Image(systemName: pct < 100 ? "minus.magnifyingglass" : "plus.magnifyingglass")
                    .font(.system(size: 10, weight: .semibold))
                Text("\(pct)%")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
            }
            .foregroundStyle(Color.white.opacity(0.88))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(GlassCapsuleSurface(emphasized: false))
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.6)
            )
            .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.92)))
        }
    }
}

/// Shared Liquid Glass capsule surface (macOS 26 `.glassEffect` + macOS 13–25
/// `NSVisualEffectView` fallback).
private struct GlassCapsuleSurface: View {
    let emphasized: Bool

    var body: some View {
        if #available(macOS 26.0, *) {
            Capsule(style: .continuous)
                .fill(.clear)
                .glassEffect(.regular, in: Capsule(style: .continuous))
        } else {
            Capsule(style: .continuous)
                .fill(Color.black.opacity(emphasized ? 0.36 : 0.24))
                .background(
                    VisualEffectBackground(
                        material: .hudWindow,
                        blendingMode: .behindWindow,
                        state: .active
                    )
                    .clipShape(Capsule(style: .continuous))
                )
        }
    }
}
