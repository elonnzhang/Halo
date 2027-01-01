import AppKit
import CoreGraphics
import ImageIO
import SwiftUI
import XCTest
@testable import HaloCore
@testable import HaloUI

/// Automated, headless-safe visual regression contact-sheet harness for Halo.
///
/// - Normal `swift test` (when `HALO_VISUAL_SHEET_OUT` / `HALO_COMPACT_ARC_OUT`
///   are unset):
///   Runs a fast in-memory smoke render (Wheel Idle plus a low-resolution
///   App Constellation) plus the compact-wheel (`280pt`) 6-chip Action Arc
///   visual regression check and verifies non-zero dimensions, pixel variance,
///   canvas bounds, and chip-region contrast deltas without writing any files.
/// - Visual self-check (`HALO_VISUAL_SHEET_OUT=/path/to/sheet.png`):
///   Renders 10 critical Halo UI states across Dark and Light appearances
///   (10×2 = 20 tiles in a 5×4 grid: Normal and High-Contrast Action Arc,
///   6-chip Action Arc with window capsules, Presenter Mode + Directional
///   Beam, Spatial Memory partial pins, and App Constellation) over
///   deterministic synthetic backdrops, verifies pixel variance on every tile
///   plus automated Action Arc chip-region contrast deltas against bare-wheel
///   baselines, Presenter/Spatial/window-capsule pixel deltas, and writes a
///   crisp labeled contact-sheet PNG to `HALO_VISUAL_SHEET_OUT`.
/// - Compact Action Arc visual self-check (`HALO_COMPACT_ARC_OUT=/path/to/compact.png`):
///   Writes a side-by-side Dark + Light labeled 2-tile PNG of the `280pt`
///   6-chip 3-o'clock Action Arc without altering the 20-tile contact sheet.
///
/// Requires zero Screen Recording permissions, zero Accessibility permissions,
/// zero network calls, and zero installed `/Applications` apps.
@MainActor
final class VisualContactSheetTests: XCTestCase {
    private static let outputEnvKey = "HALO_VISUAL_SHEET_OUT"
    private static let compactArcOutputEnvKey = "HALO_COMPACT_ARC_OUT"
    private static let wave21OutputEnvKey = "HALO_WAVE21_SHEET_OUT"
    private static let wave33OutputEnvKey = "HALO_WAVE33_SHEET_OUT"
    /// Minimum user-tunable wheel diameter (`AppPreferences.haloDiameter` floor).
    private static let compactWheelDiameter: CGFloat = 280

    /// Rendered tile logical size matches `HaloUI.Geometry.totalDiameter` (660pt).
    private static let tileCanvasPoints: CGFloat = 660
    /// Target pixel size per tile inside the final contact sheet.
    private static let sheetTilePixels: Int = 560
    /// Height of each tile's title bar in the contact sheet.
    private static let tileHeaderPixels: Int = 44
    /// Sheet-level header height.
    private static let sheetHeaderPixels: Int = 64
    /// Outer margin and inter-tile gutter in pixels.
    private static let gridGutterPixels: Int = 18

    // MARK: - Preferences snapshot/restore

    private struct PreferencesSnapshot {
        let haloDiameter: CGFloat
        let iconSize: CGFloat
        let iconRadius: CGFloat
        let panelScale: CGFloat
        let slotCount: Int
        let highContrastWheel: Bool
        let numberKeyCommit: Bool
        let alwaysShowSlotLabels: Bool
        let largeSlotNumbers: Bool
        let presenterModeEnabled: Bool
        let directionalBeamEnabled: Bool
    }

    private func capturePreferences() -> PreferencesSnapshot {
        let p = AppPreferences.shared
        return PreferencesSnapshot(
            haloDiameter: p.haloDiameter,
            iconSize: p.iconSize,
            iconRadius: p.iconRadius,
            panelScale: p.panelScale,
            slotCount: p.slotCount,
            highContrastWheel: p.highContrastWheel,
            numberKeyCommit: p.numberKeyCommit,
            alwaysShowSlotLabels: p.alwaysShowSlotLabels,
            largeSlotNumbers: p.largeSlotNumbers,
            presenterModeEnabled: p.presenterModeEnabled,
            directionalBeamEnabled: p.directionalBeamEnabled
        )
    }

    private func restorePreferences(_ s: PreferencesSnapshot) {
        let p = AppPreferences.shared
        p.haloDiameter = s.haloDiameter
        p.iconSize = s.iconSize
        p.iconRadius = s.iconRadius
        p.panelScale = s.panelScale
        p.slotCount = s.slotCount
        p.highContrastWheel = s.highContrastWheel
        p.numberKeyCommit = s.numberKeyCommit
        p.alwaysShowSlotLabels = s.alwaysShowSlotLabels
        p.largeSlotNumbers = s.largeSlotNumbers
        p.presenterModeEnabled = s.presenterModeEnabled
        p.directionalBeamEnabled = s.directionalBeamEnabled
    }

    private func applyCanonicalLayoutPreferences(highContrast: Bool, presenterMode: Bool = false) {
        let p = AppPreferences.shared
        p.haloDiameter = AppPreferences.defaultHaloDiameter
        p.iconSize = AppPreferences.defaultIconSize
        p.iconRadius = p.defaultIconRadius
        p.panelScale = 1.0
        p.slotCount = 8
        p.numberKeyCommit = true
        p.alwaysShowSlotLabels = false
        p.largeSlotNumbers = false
        p.highContrastWheel = highContrast
        p.directionalBeamEnabled = true
        p.presenterModeEnabled = presenterMode
    }

    private func applyCompactWheelPreferences() {
        let p = AppPreferences.shared
        p.haloDiameter = Self.compactWheelDiameter
        p.iconSize = AppPreferences.defaultIconSize
        p.iconRadius = p.defaultIconRadius
        p.panelScale = 1.0
        p.slotCount = 8
        p.numberKeyCommit = true
        p.alwaysShowSlotLabels = false
        p.largeSlotNumbers = false
        p.highContrastWheel = false
        p.directionalBeamEnabled = true
        p.presenterModeEnabled = false
    }

    private func applyPreferences(for spec: TileSpec) {
        applyCanonicalLayoutPreferences(
            highContrast: spec.highContrast,
            presenterMode: spec.scenario == .presenterBeam
        )
    }

    private func ensureHeadlessAppKit() {
        // Ensure AppKit is initialized without activating or stealing focus.
        let app = NSApplication.shared
        if app.activationPolicy() == .regular {
            app.setActivationPolicy(.accessory)
        }
    }

    // MARK: - Test entry point

    func testRenderVisualContactSheet() throws {
        ensureHeadlessAppKit()

        let snapshot = capturePreferences()
        defer { restorePreferences(snapshot) }

        let envPath = ProcessInfo.processInfo.environment[Self.outputEnvKey]?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard let outputPath = envPath, !outputPath.isEmpty else {
            // Fast lightweight smoke mode for normal `swift test` runs:
            // render 1 tile in memory, verify non-blank output, write zero files.
            applyCanonicalLayoutPreferences(highContrast: false)
            let smokeSpec = TileSpec(
                id: "smoke-idle-dark",
                title: "Wheel Idle",
                subtitle: "Dark · Dark Desktop",
                isDark: true,
                highContrast: false,
                backdrop: .darkDesktop,
                scenario: .idle
            )
            let image = try renderTile(smokeSpec, renderScale: 1.0)
            assertValidImage(image, label: smokeSpec.id)

            let constellationSmoke = TileSpec(
                id: "smoke-constellation-dark",
                title: "App Constellation",
                subtitle: "Dark · Dark Desktop",
                isDark: true,
                highContrast: false,
                backdrop: .darkDesktop,
                scenario: .constellation
            )
            let constellationImage = try renderTile(constellationSmoke, renderScale: 0.5)
            assertValidImage(constellationImage, label: constellationSmoke.id)
            return
        }

        // Full contact-sheet mode: 10 states × 2 appearances = 20 tiles (5 cols × 4 rows).
        let specs = Self.contactSheetSpecs()
        var renderedTiles: [(spec: TileSpec, image: CGImage)] = []
        renderedTiles.reserveCapacity(specs.count)

        for spec in specs {
            applyPreferences(for: spec)
            let tileImage = try renderTile(spec, renderScale: 2.0)
            assertValidImage(tileImage, label: spec.id)
            renderedTiles.append((spec: spec, image: tileImage))
        }

        // Guard specifically against blank/unanimated Action Arc chips by
        // verifying that the Action Arc tile differs meaningfully from the
        // Idle tile (both share the same backdrop in Dark mode).
        if let idleDark = renderedTiles.first(where: { $0.spec.id == "idle-dark" })?.image,
           let arcDark = renderedTiles.first(where: { $0.spec.id == "arc-dark" })?.image {
            let diff = Self.meanAbsoluteDifference(idleDark, arcDark)
            XCTAssertGreaterThan(
                diff,
                1.5,
                "Action Arc tile should visibly differ from Idle tile (mean pixel diff=\(diff))"
            )
        }

        // Automated Light-mode Action Arc pixel-level regression checks:
        // render matching bare-wheel baselines (same backdrop, appearance,
        // highContrastWheel preference, and hovered slot, but activeArc == nil)
        // and verify that every Action Arc chip region (Normal Light and
        // High-Contrast Light) has measurable visual contrast/delta against
        // the bare wheel without an arc.
        let arcLightImage = try XCTUnwrap(
            renderedTiles.first(where: { $0.spec.id == "arc-light" })?.image,
            "Missing rendered arc-light tile"
        )
        let arcHighContrastLightImage = try XCTUnwrap(
            renderedTiles.first(where: { $0.spec.id == "arc-highcontrast-light" })?.image,
            "Missing rendered arc-highcontrast-light tile"
        )

        applyCanonicalLayoutPreferences(highContrast: false)
        let bareLightWheel = try renderTile(
            TileSpec(
                id: "bare-arc-light",
                title: "Bare Wheel Baseline",
                subtitle: "Light · Light Desktop",
                isDark: false,
                highContrast: false,
                backdrop: .lightDesktop,
                scenario: .actionArcBaseline
            ),
            renderScale: 2.0
        )
        assertValidImage(bareLightWheel, label: "bare-arc-light")
        assertActionArcChipRegionContrast(
            arcImage: arcLightImage,
            bareWheelImage: bareLightWheel,
            minOverallMeanDelta: 6.0,
            minPerChipMeanDelta: 3.5,
            minPerChipP95Delta: 20.0,
            label: "Normal Light Action Arc"
        )

        applyCanonicalLayoutPreferences(highContrast: true)
        let bareHighContrastLightWheel = try renderTile(
            TileSpec(
                id: "bare-arc-highcontrast-light",
                title: "Bare Wheel Baseline (HC)",
                subtitle: "Light · Light Desktop",
                isDark: false,
                highContrast: true,
                backdrop: .lightDesktop,
                scenario: .actionArcBaseline
            ),
            renderScale: 2.0
        )
        assertValidImage(bareHighContrastLightWheel, label: "bare-arc-highcontrast-light")
        assertActionArcChipRegionContrast(
            arcImage: arcHighContrastLightImage,
            bareWheelImage: bareHighContrastLightWheel,
            minOverallMeanDelta: 12.0,
            minPerChipMeanDelta: 8.0,
            minPerChipP95Delta: 45.0,
            label: "High-Contrast Light Action Arc"
        )

        // Ensure High Contrast visibly alters the Light Action Arc chips
        // themselves (guards against disconnected `isHighContrast` wiring).
        let hcVsNormalChipMetrics = Self.measureActionArcChipRegionDeltas(
            arcImage: arcHighContrastLightImage,
            bareWheelImage: arcLightImage,
            slotIndex: 2,
            sectorCount: 8,
            chipCount: 4
        )
        let hcVsNormalTotalPx = hcVsNormalChipMetrics.reduce(0) { $0 + $1.pixelCount }
        let hcVsNormalMean = hcVsNormalChipMetrics.reduce(0.0) { $0 + $1.meanRGBDelta * Double($1.pixelCount) }
            / Double(max(hcVsNormalTotalPx, 1))
        XCTAssertGreaterThan(
            hcVsNormalMean,
            5.0,
            "High-Contrast Light Action Arc chips should visibly differ from Normal Light chips (meanDelta=\(String(format: "%.2f", hcVsNormalMean)))"
        )

        applyCanonicalLayoutPreferences(highContrast: false)
        let bareDarkWheel = try renderTile(
            TileSpec(
                id: "bare-arc-dark",
                title: "Bare Wheel Baseline",
                subtitle: "Dark · Dark Desktop",
                isDark: true,
                highContrast: false,
                backdrop: .darkDesktop,
                scenario: .actionArcBaseline
            ),
            renderScale: 2.0
        )
        assertValidImage(bareDarkWheel, label: "bare-arc-dark")

        try assertNewSurfaceRegressions(
            renderedTiles: renderedTiles,
            bareWheels: [true: bareDarkWheel, false: bareLightWheel]
        )

        let sheet = try Self.compositeContactSheet(
            tiles: renderedTiles,
            columns: 5,
            rows: 4
        )
        assertValidImage(sheet, label: "composited-contact-sheet")

        let outputURL = URL(fileURLWithPath: outputPath)
        try FileManager.default.createDirectory(
            at: outputURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Self.writePNG(sheet, to: outputURL)

        // Round-trip verification: decode the PNG from disk and verify integrity.
        let reloaded = try Self.loadPNG(from: outputURL)
        XCTAssertEqual(reloaded.width, sheet.width, "Written PNG width mismatch")
        XCTAssertEqual(reloaded.height, sheet.height, "Written PNG height mismatch")
        assertValidImage(reloaded, label: "reloaded-contact-sheet-png")
    }

    /// Headless visual regression test for a compact (`280pt`) 8-slot wheel
    /// with a 6-chip Action Arc open on the 3 o'clock slot (slot index 2) in
    /// both Dark and Light appearances.
    ///
    /// Runs during normal `swift test` with zero disk writes. When
    /// `HALO_COMPACT_ARC_OUT=/path/to/compact.png` is set, also writes a
    /// side-by-side Dark + Light 2-tile PNG for visual inspection without
    /// altering the 20-tile contact sheet.
    func testCompactWheelSixChipActionArcRendersWithinCanvasWithDistinctChips() throws {
        ensureHeadlessAppKit()

        let snapshot = capturePreferences()
        defer { restorePreferences(snapshot) }

        applyCompactWheelPreferences()

        let prefs = AppPreferences.shared
        XCTAssertEqual(prefs.haloDiameter, Self.compactWheelDiameter, "Expected compact 280pt wheel diameter")
        XCTAssertEqual(prefs.slotCount, 8)
        XCTAssertTrue(prefs.numberKeyCommit)
        XCTAssertFalse(prefs.highContrastWheel)

        let slotIndex = 2 // 3 o'clock on an 8-slot wheel
        let sectorCount = 8
        let chipCount = 6
        let canvasSide = HaloUI.Geometry.totalDiameter
        let halfCanvas = canvasSide / 2
        XCTAssertEqual(canvasSide, Self.compactWheelDiameter + 280, "Compact 280pt wheel canvas should be 560pt")

        // Confirm the compact 280pt 6-chip arc actually widens past the nominal
        // 102° span and keeps every chip footprint (disc + pill label + digit
        // badge) strictly inside the rendered canvas with positive margin.
        let arcRadius = ActionArcGeometry.arcRadius
        XCTAssertGreaterThan(
            ActionArcGeometry.arcSpanDegrees(forChipCount: chipCount, radius: arcRadius),
            ActionArcGeometry.arcSpanDegrees(forChipCount: chipCount),
            "280pt 6-chip arc should widen past the nominal span for vertical/chord clearance"
        )

        let chipD = ActionArcGeometry.chipDiameter
        let labelOffsetFromCenter = chipD / 2 + 11 // matches ActionArcView.chipForegroundItem
        let labelHalfHeight: CGFloat = 10          // conservative 20pt tall pill
        let badgeOffset = chipD * 0.36
        let badgeRadius: CGFloat = 6.5             // 13×13pt digit badge

        let chipCenters = (0..<chipCount).map {
            ActionArcGeometry.chipCenter(
                chipIndex: $0,
                slotIndex: slotIndex,
                sectorCount: sectorCount,
                chipCount: chipCount
            )
        }
        for (idx, center) in chipCenters.enumerated() {
            let footprint = ArcWindowShelfLayout.chipFootprint(center: center)
            let conservativeLabelBottom = center.y - (labelOffsetFromCenter + labelHalfHeight)
            let digitBadgeLeft = center.x - badgeOffset - badgeRadius
            let digitBadgeTop = center.y + badgeOffset + badgeRadius

            XCTAssertGreaterThan(footprint.minX, -halfCanvas, "chip \(idx) left edge must stay inside canvas with positive margin")
            XCTAssertLessThan(footprint.maxX, halfCanvas, "chip \(idx) right edge must stay inside canvas with positive margin")
            XCTAssertGreaterThan(footprint.minY, -halfCanvas, "chip \(idx) bottom edge must stay inside canvas with positive margin")
            XCTAssertGreaterThan(conservativeLabelBottom, -halfCanvas, "chip \(idx) label pill bottom must stay inside canvas with positive margin")
            XCTAssertLessThan(footprint.maxY, halfCanvas, "chip \(idx) top edge must stay inside canvas with positive margin")
            XCTAssertGreaterThan(digitBadgeLeft, -halfCanvas, "chip \(idx) digit badge left must stay inside canvas with positive margin")
            XCTAssertLessThan(digitBadgeTop, halfCanvas, "chip \(idx) digit badge top must stay inside canvas with positive margin")

            if idx > 0 {
                let prev = chipCenters[idx - 1]
                XCTAssertGreaterThanOrEqual(
                    prev.y - center.y,
                    ActionArcGeometry.minVerticalChipSpacing,
                    "280pt 3-o'clock chips \(idx - 1)->\(idx) must keep vertical label/badge clearance"
                )
            }
        }

        let envPath = ProcessInfo.processInfo.environment[Self.compactArcOutputEnvKey]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let shouldWritePNG = (envPath?.isEmpty == false)
        let renderScale: CGFloat = shouldWritePNG ? 2.0 : 1.0

        let modes: [(suffix: String, title: String, isDark: Bool, backdrop: BackdropStyle)] = [
            ("dark", "Compact 280pt · 6-Chip Arc (3 o'clock)", true, .darkDesktop),
            ("light", "Compact 280pt · 6-Chip Arc (3 o'clock)", false, .lightDesktop),
        ]

        var renderedArcTiles: [(spec: TileSpec, image: CGImage)] = []
        renderedArcTiles.reserveCapacity(modes.count)

        for mode in modes {
            let arcSpec = TileSpec(
                id: "compact-arc6-\(mode.suffix)",
                title: mode.title,
                subtitle: "\(mode.isDark ? "Dark" : "Light") · \(mode.backdrop.rawValue) · 280pt / 560pt canvas",
                isDark: mode.isDark,
                highContrast: false,
                backdrop: mode.backdrop,
                scenario: .actionArcSixChips
            )
            let bareSpec = TileSpec(
                id: "compact-bare-\(mode.suffix)",
                title: "Compact 280pt Bare Wheel Baseline",
                subtitle: "\(mode.isDark ? "Dark" : "Light") · \(mode.backdrop.rawValue)",
                isDark: mode.isDark,
                highContrast: false,
                backdrop: mode.backdrop,
                scenario: .actionArcBaseline
            )

            let arcImage = try renderTile(arcSpec, renderScale: renderScale, canvasSide: canvasSide)
            let bareImage = try renderTile(bareSpec, renderScale: renderScale, canvasSide: canvasSide)
            assertValidImage(arcImage, label: arcSpec.id)
            assertValidImage(bareImage, label: bareSpec.id)

            let wholeDiff = Self.meanAbsoluteDifference(arcImage, bareImage)
            XCTAssertGreaterThan(
                wholeDiff,
                1.5,
                "Compact 280pt 6-chip Action Arc (\(mode.suffix)) should visibly differ from bare wheel baseline (mean pixel diff=\(wholeDiff))"
            )

            let chipMetrics = Self.measureActionArcChipRegionDeltas(
                arcImage: arcImage,
                bareWheelImage: bareImage,
                slotIndex: slotIndex,
                sectorCount: sectorCount,
                chipCount: chipCount,
                canvasPoints: canvasSide
            )
            XCTAssertEqual(chipMetrics.count, chipCount, "Compact 280pt (\(mode.suffix)): expected 6 chip regions")

            let summary = chipMetrics.map {
                String(format: "chip%d(mean=%.2f,p95=%.2f)", $0.chipIndex, $0.meanRGBDelta, $0.p95RGBDelta)
            }.joined(separator: ", ")

            for chip in chipMetrics {
                XCTAssertGreaterThan(
                    chip.pixelCount,
                    200,
                    "Compact 280pt (\(mode.suffix)) chip \(chip.chipIndex) region unexpectedly tiny (\(chip.pixelCount) px)"
                )
                XCTAssertGreaterThan(
                    chip.meanRGBDelta,
                    6.0,
                    "Compact 280pt (\(mode.suffix)) chip \(chip.chipIndex) missing or washed out at widened position (meanDelta=\(String(format: "%.2f", chip.meanRGBDelta)); \(summary))"
                )
                XCTAssertGreaterThan(
                    chip.p95RGBDelta,
                    25.0,
                    "Compact 280pt (\(mode.suffix)) chip \(chip.chipIndex) lacks rim/glyph contrast (p95Delta=\(String(format: "%.2f", chip.p95RGBDelta)); \(summary))"
                )

                let chipStdDev = Self.regionLuminanceStdDev(
                    arcImage,
                    centerMath: chipCenters[chip.chipIndex],
                    halfSidePoints: chipD / 2,
                    canvasPoints: canvasSide
                )
                XCTAssertGreaterThan(
                    chipStdDev,
                    4.0,
                    "Compact 280pt (\(mode.suffix)) chip \(chip.chipIndex) lacks non-zero pixel variance (stdDev=\(String(format: "%.2f", chipStdDev)))"
                )
            }

            renderedArcTiles.append((spec: arcSpec, image: arcImage))
        }

        guard let outputPath = envPath, !outputPath.isEmpty else {
            return
        }

        let osVersion = ProcessInfo.processInfo.operatingSystemVersion
        let osLabel = "macOS \(osVersion.majorVersion).\(osVersion.minorVersion)"
        let sheet = try Self.compositeContactSheet(
            tiles: renderedArcTiles,
            columns: 2,
            rows: 1,
            headerTitle: "Halo Compact Wheel (280pt) · 6-Chip Action Arc",
            headerSubtitle: "2 tiles (2×1 · Dark / Light)  ·  \(osLabel)  ·  Slot 2 (3 o'clock) · 560pt Canvas"
        )
        assertValidImage(sheet, label: "composited-compact-arc-sheet")

        let outputURL = URL(fileURLWithPath: outputPath)
        try FileManager.default.createDirectory(
            at: outputURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Self.writePNG(sheet, to: outputURL)

        let reloaded = try Self.loadPNG(from: outputURL)
        XCTAssertEqual(reloaded.width, sheet.width, "Written compact arc PNG width mismatch")
        XCTAssertEqual(reloaded.height, sheet.height, "Written compact arc PNG height mismatch")
        assertValidImage(reloaded, label: "reloaded-compact-arc-png")
    }

    /// Wave-21 headless visual regression suite covering Dark + Light renders
    /// with quantitative pixel assertions for:
    /// 1. 7 long-named profiles `ProfileTabBar` inside a constrained width.
    /// 2. 18-slot concentric multi-ring wheel + High Contrast outer rim band.
    /// 3. Zero-blur `SoftMistGlow` outer halo (idle vs active hovered slot).
    ///
    /// Default `swift test` writes zero files. Set `HALO_WAVE21_SHEET_OUT`
    /// to emit a labeled 4×2 contact-sheet PNG for visual inspection.
    func testWave21RecentVisualSurfacesRenderCleanly() throws {
        ensureHeadlessAppKit()

        let snapshot = capturePreferences()
        defer { restorePreferences(snapshot) }

        let envPath = ProcessInfo.processInfo.environment[Self.wave21OutputEnvKey]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let shouldWritePNG = (envPath?.isEmpty == false)
        let renderScale: CGFloat = shouldWritePNG ? 2.0 : 1.0

        let longProfiles = Self.makeSevenLongProfilePills()
        let activeLongProfileID = longProfiles[2].id
        let constrainedBarMaxWidth: CGFloat = 600
        let standardCanvas: CGFloat = Self.tileCanvasPoints

        // Verify both wheel-panel maxWidth and 1280×800 ALL viewport maxWidth
        // constrain ProfileTabBar's layout width strictly within bounds.
        for cap in [constrainedBarMaxWidth, HoneycombGridView.profileTabBarMaxWidth(viewportWidth: 1280, scale: 1.15)] {
            let host = NSHostingView(
                rootView: ProfileTabBar(
                    pills: longProfiles,
                    activeID: activeLongProfileID,
                    onSwitch: { _ in },
                    maxWidth: cap
                )
            )
            host.layoutSubtreeIfNeeded()
            XCTAssertGreaterThan(host.fittingSize.width, 120)
            XCTAssertLessThanOrEqual(
                host.fittingSize.width,
                cap + 1.0,
                "7 long-named profiles ProfileTabBar overflowed maxWidth=\(cap) (fittingWidth=\(host.fittingSize.width))"
            )
        }

        // Prepare 18-slot concentric multi-ring layout & slots.
        applyCanonicalLayoutPreferences(highContrast: false)
        let multiRingLayout = RadialGeometry.liveRingLayout(slotCount: 18)
        XCTAssertTrue(multiRingLayout.isMultiRing, "18 slots must produce a concentric multi-ring layout")
        XCTAssertEqual(multiRingLayout.rings.count, 2, "18 slots should partition into 2 concentric rings")
        let multiRingCanvas = multiRingLayout.totalDiameter
        let multiRingRimRadius = RadialView.highContrastRimDiameter(for: multiRingLayout) / 2
        let eighteenSlots = Self.makeMultiRingMockSlots(count: 18)

        let modes: [(suffix: String, isDark: Bool, backdrop: BackdropStyle)] = [
            ("dark", true, .darkDesktop),
            ("light", false, .lightDesktop),
        ]

        var sheetTiles: [(spec: TileSpec, image: CGImage)] = []
        sheetTiles.reserveCapacity(8)

        for mode in modes {
            // 1. 7 long-named profiles ProfileTabBar inside constrained width.
            let barView = ZStack {
                SyntheticBackdropView(style: mode.backdrop)
                ProfileTabBar(
                    pills: longProfiles,
                    activeID: activeLongProfileID,
                    onSwitch: { _ in },
                    maxWidth: constrainedBarMaxWidth
                )
            }
            .frame(width: standardCanvas, height: standardCanvas)
            .clipped()
            .preferredColorScheme(mode.isDark ? .dark : .light)
            .environment(\.colorScheme, mode.isDark ? .dark : .light)

            let bareBackdropView = SyntheticBackdropView(style: mode.backdrop)
                .frame(width: standardCanvas, height: standardCanvas)
                .clipped()
                .preferredColorScheme(mode.isDark ? .dark : .light)
                .environment(\.colorScheme, mode.isDark ? .dark : .light)

            let barImage = try renderOffscreenView(
                barView,
                size: CGSize(width: standardCanvas, height: standardCanvas),
                isDark: mode.isDark,
                renderScale: renderScale,
                settleInterval: 0.08,
                id: "wave21-profilebar-\(mode.suffix)"
            )
            let bareBackdropImage = try renderOffscreenView(
                bareBackdropView,
                size: CGSize(width: standardCanvas, height: standardCanvas),
                isDark: mode.isDark,
                renderScale: renderScale,
                settleInterval: 0.04,
                id: "wave21-backdrop-\(mode.suffix)"
            )
            assertValidImage(barImage, label: "wave21-profilebar-\(mode.suffix)")

            // Center horizontal strip must show crisp rendered pills.
            let centerBand = CGRect(
                x: (standardCanvas - constrainedBarMaxWidth) / 2,
                y: standardCanvas / 2 - 24,
                width: constrainedBarMaxWidth,
                height: 48
            )
            let barCenterDelta = Self.rectRegionDelta(
                barImage,
                bareBackdropImage,
                rectPoints: centerBand,
                canvasPoints: CGSize(width: standardCanvas, height: standardCanvas)
            )
            XCTAssertGreaterThan(
                barCenterDelta.meanRGBDelta,
                5.0,
                "7-profile ProfileTabBar (\(mode.suffix)) center strip appears blank (meanDelta=\(String(format: "%.2f", barCenterDelta.meanRGBDelta)))"
            )

            // Outer 14pt left & right gutters (well outside the 30pt margins)
            // must remain untouched — zero overflow or clipping past bounds.
            let leftGutter = CGRect(x: 0, y: standardCanvas / 2 - 40, width: 14, height: 80)
            let rightGutter = CGRect(x: standardCanvas - 14, y: standardCanvas / 2 - 40, width: 14, height: 80)
            let leftDelta = Self.rectRegionDelta(
                barImage,
                bareBackdropImage,
                rectPoints: leftGutter,
                canvasPoints: CGSize(width: standardCanvas, height: standardCanvas)
            )
            let rightDelta = Self.rectRegionDelta(
                barImage,
                bareBackdropImage,
                rectPoints: rightGutter,
                canvasPoints: CGSize(width: standardCanvas, height: standardCanvas)
            )
            XCTAssertLessThan(
                leftDelta.meanRGBDelta,
                0.5,
                "7-profile ProfileTabBar (\(mode.suffix)) overflowed into left outer gutter (meanDelta=\(String(format: "%.2f", leftDelta.meanRGBDelta)))"
            )
            XCTAssertLessThan(
                rightDelta.meanRGBDelta,
                0.5,
                "7-profile ProfileTabBar (\(mode.suffix)) overflowed into right outer gutter (meanDelta=\(String(format: "%.2f", rightDelta.meanRGBDelta)))"
            )

            sheetTiles.append((
                spec: TileSpec(
                    id: "wave21-profilebar-\(mode.suffix)",
                    title: "1. 7 Long Profiles TabBar",
                    subtitle: "\(mode.isDark ? "Dark" : "Light") · maxWidth=600pt",
                    isDark: mode.isDark,
                    highContrast: false,
                    backdrop: mode.backdrop,
                    scenario: .multiProfile
                ),
                image: barImage
            ))

            // 2. 18-slot concentric multi-ring wheel + High Contrast outer rim.
            let makeEighteenSlotState = { () -> HaloState in
                let s = HaloState()
                s.slotCount = 18
                s.slots = eighteenSlots
                s.summonProgress = 1.0
                s.dismissProgress = 0.0
                s.edgeAnchor = .none
                s.phase = .idle
                return s
            }

            applyCanonicalLayoutPreferences(highContrast: false)
            let standard18View = TileSceneView(
                state: makeEighteenSlotState(),
                scenario: .idle,
                backdrop: mode.backdrop,
                isDark: mode.isDark,
                canvasSide: multiRingCanvas
            )
            let standard18Image = try renderOffscreenView(
                standard18View,
                size: CGSize(width: multiRingCanvas, height: multiRingCanvas),
                isDark: mode.isDark,
                renderScale: renderScale,
                settleInterval: 0.08,
                id: "wave21-18slot-std-\(mode.suffix)"
            )
            assertValidImage(standard18Image, label: "wave21-18slot-std-\(mode.suffix)")

            applyCanonicalLayoutPreferences(highContrast: true)
            let hc18View = TileSceneView(
                state: makeEighteenSlotState(),
                scenario: .idle,
                backdrop: mode.backdrop,
                isDark: mode.isDark,
                canvasSide: multiRingCanvas
            )
            let hc18Image = try renderOffscreenView(
                hc18View,
                size: CGSize(width: multiRingCanvas, height: multiRingCanvas),
                isDark: mode.isDark,
                renderScale: renderScale,
                settleInterval: 0.08,
                id: "wave21-18slot-hc-\(mode.suffix)"
            )
            assertValidImage(hc18Image, label: "wave21-18slot-hc-\(mode.suffix)")

            let rimDelta = Self.annularBandDelta(
                hc18Image,
                standard18Image,
                innerRadiusPoints: multiRingRimRadius - 3.0,
                outerRadiusPoints: multiRingRimRadius + 3.0,
                canvasPoints: multiRingCanvas
            )
            XCTAssertGreaterThan(
                rimDelta.pixelCount,
                400,
                "18-slot outer rim band (\(mode.suffix)) pixel count unexpectedly small (\(rimDelta.pixelCount))"
            )
            XCTAssertGreaterThan(
                rimDelta.meanRGBDelta,
                8.0,
                "18-slot High Contrast rim (\(mode.suffix)) did not visibly alter outer rim band (meanDelta=\(String(format: "%.2f", rimDelta.meanRGBDelta)), p95=\(String(format: "%.2f", rimDelta.p95RGBDelta)))"
            )
            XCTAssertGreaterThan(
                rimDelta.p95RGBDelta,
                25.0,
                "18-slot High Contrast rim (\(mode.suffix)) lacks crisp stroke contrast (p95=\(String(format: "%.2f", rimDelta.p95RGBDelta)))"
            )

            sheetTiles.append((
                spec: TileSpec(
                    id: "wave21-18slot-std-\(mode.suffix)",
                    title: "2. 18-Slot Multi-Ring (Standard)",
                    subtitle: "\(mode.isDark ? "Dark" : "Light") · 2 Rings (8 + 10)",
                    isDark: mode.isDark,
                    highContrast: false,
                    backdrop: mode.backdrop,
                    scenario: .idle
                ),
                image: standard18Image
            ))
            sheetTiles.append((
                spec: TileSpec(
                    id: "wave21-18slot-hc-\(mode.suffix)",
                    title: "3. 18-Slot Multi-Ring + HC Rim",
                    subtitle: "\(mode.isDark ? "Dark" : "Light") · rimD=\(Int(multiRingRimRadius * 2))pt",
                    isDark: mode.isDark,
                    highContrast: true,
                    backdrop: mode.backdrop,
                    scenario: .highContrastHovered
                ),
                image: hc18Image
            ))

            // 3. Zero-blur SoftMistGlow outer halo (idle vs active hovered slot).
            applyCanonicalLayoutPreferences(highContrast: false)
            let layout8 = RadialGeometry.liveRingLayout(slotCount: 8)
            let haloAccent = IdentityColor.fromSRGB(r: 0.96, g: 0.24, b: 0.44)
            let idleState = makeState(for: .idle)
            let hoveredState = makeState(for: .actionArcBaseline)
            // Use a vivid crimson-coral slot at 3 o'clock (slot 2) so the outer
            // halo contrasts clearly against both cool dark and pale light backdrops,
            // while keeping the hover label chip strictly on the right (dx > 0).
            hoveredState.slots[2] = HaloSlot(
                id: 2,
                app: AppRef(bundleID: "com.halo.visual.mock.audio", name: "Audio Studio"),
                identityColor: haloAccent,
                runState: .running
            )

            let idleMistView = TileSceneView(
                state: idleState,
                scenario: .idle,
                backdrop: mode.backdrop,
                isDark: mode.isDark,
                canvasSide: standardCanvas
            )
            .environment(\.softMistPhaseTimeOverride, 1.5)
            let activeMistView = TileSceneView(
                state: hoveredState,
                scenario: .actionArcBaseline,
                backdrop: mode.backdrop,
                isDark: mode.isDark,
                canvasSide: standardCanvas
            )
            .environment(\.softMistPhaseTimeOverride, 1.5)

            let idleMistImage = try renderOffscreenView(
                idleMistView,
                size: CGSize(width: standardCanvas, height: standardCanvas),
                isDark: mode.isDark,
                renderScale: renderScale,
                settleInterval: 0.12,
                id: "wave21-softmist-idle-\(mode.suffix)"
            )
            let activeMistImage = try renderOffscreenView(
                activeMistView,
                size: CGSize(width: standardCanvas, height: standardCanvas),
                isDark: mode.isDark,
                renderScale: renderScale,
                settleInterval: 0.18,
                id: "wave21-softmist-active-\(mode.suffix)"
            )
            assertValidImage(idleMistImage, label: "wave21-softmist-idle-\(mode.suffix)")
            assertValidImage(activeMistImage, label: "wave21-softmist-active-\(mode.suffix)")

            // Measure the zero-blur 6-stop SoftMistHaloView outer halo on the
            // left semicircle (dx < -20pt, opposite the 3-o'clock hover label):
            // 1) Halo crown outside the visible disc rim (visibleOuterRadius+8 .. discRadius+24)
            // 2) Phase-safe outer feather strictly beyond the 380pt disc edge (discRadius+2 .. discRadius+22)
            let discRadius = layout8.discDiameter / 2
            let haloCrownDelta = Self.annularBandDelta(
                activeMistImage,
                idleMistImage,
                innerRadiusPoints: layout8.visibleOuterRadius + 8,
                outerRadiusPoints: discRadius + 24,
                canvasPoints: standardCanvas,
                maxMathXPoints: -20
            )
            XCTAssertGreaterThan(
                haloCrownDelta.pixelCount,
                1000,
                "SoftMistGlow outer crown sample (\(mode.suffix)) unexpectedly small (\(haloCrownDelta.pixelCount))"
            )
            XCTAssertGreaterThan(
                haloCrownDelta.meanRGBDelta,
                mode.isDark ? 3.0 : 1.5,
                "Zero-blur SoftMistGlow outer crown (\(mode.suffix)) too weak (meanDelta=\(String(format: "%.2f", haloCrownDelta.meanRGBDelta)), p95=\(String(format: "%.2f", haloCrownDelta.p95RGBDelta)))"
            )
            XCTAssertGreaterThan(
                haloCrownDelta.p95RGBDelta,
                mode.isDark ? 6.0 : 3.5,
                "Zero-blur SoftMistGlow outer crown (\(mode.suffix)) p95 too weak (p95=\(String(format: "%.2f", haloCrownDelta.p95RGBDelta)))"
            )

            let beyondDiscDelta = Self.annularBandDelta(
                activeMistImage,
                idleMistImage,
                innerRadiusPoints: discRadius + 2,
                outerRadiusPoints: discRadius + 22,
                canvasPoints: standardCanvas,
                maxMathXPoints: -20
            )
            XCTAssertGreaterThan(
                beyondDiscDelta.pixelCount,
                600,
                "SoftMistGlow beyond-disc sample (\(mode.suffix)) unexpectedly small (\(beyondDiscDelta.pixelCount))"
            )
            XCTAssertGreaterThan(
                beyondDiscDelta.meanRGBDelta,
                mode.isDark ? 0.8 : 0.4,
                "Zero-blur SoftMistGlow beyond-disc feather (\(mode.suffix)) missing (meanDelta=\(String(format: "%.2f", beyondDiscDelta.meanRGBDelta)), p95=\(String(format: "%.2f", beyondDiscDelta.p95RGBDelta)))"
            )
            XCTAssertGreaterThan(
                beyondDiscDelta.p95RGBDelta,
                mode.isDark ? 2.0 : 1.0,
                "Zero-blur SoftMistGlow beyond-disc feather (\(mode.suffix)) p95 too weak (p95=\(String(format: "%.2f", beyondDiscDelta.p95RGBDelta)))"
            )

            // Deterministic rest-pose A/B render (`reduceMotion: true`) of
            // `SoftMistHaloView` directly over the backdrop — zero wall-clock
            // TimelineView phase drift — confirming the zero-blur 6-stop
            // feathered gradient renders cleanly beyond `discRadius`.
            let restIdleMistView = ZStack {
                SyntheticBackdropView(style: mode.backdrop)
                SoftMistHaloView(
                    identityColor: nil,
                    isHovering: false,
                    isPresented: true,
                    isDark: mode.isDark,
                    highContrast: false,
                    reduceMotion: true,
                    haloDiameter: layout8.discDiameter,
                    totalDiameter: standardCanvas
                )
            }
            .frame(width: standardCanvas, height: standardCanvas)
            .clipped()
            .preferredColorScheme(mode.isDark ? .dark : .light)
            .environment(\.colorScheme, mode.isDark ? .dark : .light)

            let restActiveMistView = ZStack {
                SyntheticBackdropView(style: mode.backdrop)
                SoftMistHaloView(
                    identityColor: haloAccent,
                    isHovering: true,
                    isPresented: true,
                    isDark: mode.isDark,
                    highContrast: false,
                    reduceMotion: true,
                    haloDiameter: layout8.discDiameter,
                    totalDiameter: standardCanvas
                )
            }
            .frame(width: standardCanvas, height: standardCanvas)
            .clipped()
            .preferredColorScheme(mode.isDark ? .dark : .light)
            .environment(\.colorScheme, mode.isDark ? .dark : .light)

            let restIdleMistImage = try renderOffscreenView(
                restIdleMistView,
                size: CGSize(width: standardCanvas, height: standardCanvas),
                isDark: mode.isDark,
                renderScale: 1.0,
                settleInterval: 0.04,
                id: "wave21-softmist-rest-idle-\(mode.suffix)"
            )
            let restActiveMistImage = try renderOffscreenView(
                restActiveMistView,
                size: CGSize(width: standardCanvas, height: standardCanvas),
                isDark: mode.isDark,
                renderScale: 1.0,
                settleInterval: 0.04,
                id: "wave21-softmist-rest-active-\(mode.suffix)"
            )
            let restBeyondDiscDelta = Self.annularBandDelta(
                restActiveMistImage,
                restIdleMistImage,
                innerRadiusPoints: discRadius + 2,
                outerRadiusPoints: discRadius + 22,
                canvasPoints: standardCanvas
            )
            XCTAssertGreaterThan(
                restBeyondDiscDelta.pixelCount,
                1000,
                "Deterministic SoftMistHaloView beyond-disc sample (\(mode.suffix)) unexpectedly small (\(restBeyondDiscDelta.pixelCount))"
            )
            XCTAssertGreaterThan(
                restBeyondDiscDelta.meanRGBDelta,
                mode.isDark ? 1.5 : 0.75,
                "Deterministic SoftMistHaloView rest-pose beyond-disc feather (\(mode.suffix)) too weak (meanDelta=\(String(format: "%.2f", restBeyondDiscDelta.meanRGBDelta)), p95=\(String(format: "%.2f", restBeyondDiscDelta.p95RGBDelta)))"
            )
            XCTAssertGreaterThan(
                restBeyondDiscDelta.p95RGBDelta,
                mode.isDark ? 3.5 : 1.8,
                "Deterministic SoftMistHaloView rest-pose beyond-disc feather (\(mode.suffix)) p95 too weak (p95=\(String(format: "%.2f", restBeyondDiscDelta.p95RGBDelta)))"
            )

            sheetTiles.append((
                spec: TileSpec(
                    id: "wave21-softmist-active-\(mode.suffix)",
                    title: "4. Zero-Blur SoftMistGlow Halo",
                    subtitle: "\(mode.isDark ? "Dark" : "Light") · Active Hover Aura",
                    isDark: mode.isDark,
                    highContrast: false,
                    backdrop: mode.backdrop,
                    scenario: .actionArcBaseline
                ),
                image: activeMistImage
            ))
        }

        guard let outputPath = envPath, !outputPath.isEmpty else {
            return
        }

        let osVersion = ProcessInfo.processInfo.operatingSystemVersion
        let osLabel = "macOS \(osVersion.majorVersion).\(osVersion.minorVersion)"
        let sheet = try Self.compositeContactSheet(
            tiles: sheetTiles,
            columns: 4,
            rows: 2,
            headerTitle: "Halo Wave-21 Visual Regression Contact Sheet",
            headerSubtitle: "8 tiles (4×2 · Dark / Light)  ·  \(osLabel)  ·  7-Profile TabBar · 18-Slot HC Rim · Zero-Blur SoftMistGlow"
        )
        assertValidImage(sheet, label: "composited-wave21-sheet")

        let outputURL = URL(fileURLWithPath: outputPath)
        try FileManager.default.createDirectory(
            at: outputURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Self.writePNG(sheet, to: outputURL)

        let reloaded = try Self.loadPNG(from: outputURL)
        XCTAssertEqual(reloaded.width, sheet.width, "Written Wave-21 sheet PNG width mismatch")
        XCTAssertEqual(reloaded.height, sheet.height, "Written Wave-21 sheet PNG height mismatch")
        assertValidImage(reloaded, label: "reloaded-wave21-sheet-png")
    }

    /// Wave-33 headless visual regression suite covering Dark + Light renders
    /// with quantitative pixel assertions for:
    /// 1. `HoneycombGridView` with inline micro-labels + a long search query
    ///    (exercising Wave-31 `CappedWidthLayout` `searchPill` alongside
    ///    `runningFilterPill`) in Normal vs High Contrast, verifying non-blank
    ///    variance, measurable Normal vs HC pixel delta in both top chrome and
    ///    micro-label grid regions, and zero overflow/bleed into outer gutters.
    /// 2. `RadialView` with partial pins (Spatial Memory Mode / empty slots)
    ///    in Normal vs High Contrast, verifying measurable pixel delta inside
    ///    every empty-slot region for Wave-28 `EmptySlotMark` HC styling.
    ///
    /// Default `swift test` writes zero files. Set `HALO_WAVE33_SHEET_OUT`
    /// to emit a labeled 4×2 contact-sheet PNG for visual inspection.
    func testWave33RecentVisualSurfacesRenderCleanly() throws {
        ensureHeadlessAppKit()

        let snapshot = capturePreferences()
        defer {
            restorePreferences(snapshot)
            AppIconResolver._resetCacheForTests()
        }

        let envPath = ProcessInfo.processInfo.environment[Self.wave33OutputEnvKey]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let shouldWritePNG = (envPath?.isEmpty == false)
        let renderScale: CGFloat = shouldWritePNG ? 2.0 : 1.0
        let standardCanvas: CGFloat = Self.tileCanvasPoints

        let longQuery = "Workspace Studio Architecture Systems Engineering Notes"
        XCTAssertLessThan(
            HoneycombGridView.searchQueryMaxWidth(viewportWidth: standardCanvas),
            360,
            "660pt viewport should clamp searchQueryMaxWidth below the 360pt ceiling"
        )

        // Pre-warm the 6 synthetic mock icons deterministically so Normal and HC
        // renders never race a `.utility` background decode on loaded CI machines.
        for idx in 0..<6 {
            _ = AppIconResolver.cgIcon(
                for: "com.halo.visual.wave33.app.\(idx)",
                url: URL(fileURLWithPath: "/Applications/Wave33Mock\(idx).app")
            )
        }

        func makeWave33HoneycombState() -> HaloState {
            let s = HaloState()
            s.isGridMode = true
            s.profilePills = []
            let suffixes = ["Core", "Lab", "Deck", "Plan", "Docs", "Flow"]
            let mockApps: [GridState.GridApp] = suffixes.enumerated().map { idx, suffix in
                GridState.GridApp(
                    bundleID: "com.halo.visual.wave33.app.\(idx)",
                    name: "\(longQuery) \(suffix)",
                    url: URL(fileURLWithPath: "/Applications/Wave33Mock\(idx).app"),
                    rank: idx,
                    usageScore: Double(100 - idx * 10)
                )
            }
            s.gridState.menuBarInset = 0
            s.gridState.isLoading = false
            s.gridState.runningOnlyFilter = false
            s.gridState.apps = mockApps
            s.gridState.runningBundleIDs = Set(mockApps.prefix(3).map(\.bundleID))
            s.gridState.searchQuery = longQuery
            s.gridState.selectedBundleID = mockApps.first?.bundleID
            s.gridState.lens.reduceMotionOverride = true
            return s
        }

        let modes: [(suffix: String, isDark: Bool, backdrop: BackdropStyle)] = [
            ("dark", true, .darkDesktop),
            ("light", false, .lightDesktop),
        ]

        var sheetTiles: [(spec: TileSpec, image: CGImage)] = []
        sheetTiles.reserveCapacity(8)

        let layout8 = RadialGeometry.liveRingLayout(slotCount: 8)
        let emptySlotHalfSide = HaloUI.Geometry.iconSize / 2

        for mode in modes {
            // 1. HoneycombGridView with micro-labels + long search query (Normal vs HC)
            applyCanonicalLayoutPreferences(highContrast: false)
            let hcNormalGridState = makeWave33HoneycombState()
            let gridNormalView = ZStack {
                SyntheticBackdropView(style: mode.backdrop)
                HoneycombGridView(state: hcNormalGridState, reduceTransparencyOverride: false)
            }
            .frame(width: standardCanvas, height: standardCanvas)
            .clipped()
            .preferredColorScheme(mode.isDark ? .dark : .light)
            .environment(\.colorScheme, mode.isDark ? .dark : .light)

            let gridNormalImage = try renderOffscreenView(
                gridNormalView,
                size: CGSize(width: standardCanvas, height: standardCanvas),
                isDark: mode.isDark,
                renderScale: renderScale,
                settleInterval: 0.12,
                id: "wave33-honeycomb-normal-\(mode.suffix)"
            )
            assertValidImage(gridNormalImage, label: "wave33-honeycomb-normal-\(mode.suffix)")

            applyCanonicalLayoutPreferences(highContrast: true)
            let hcHighGridState = makeWave33HoneycombState()
            let gridHCView = ZStack {
                SyntheticBackdropView(style: mode.backdrop)
                HoneycombGridView(state: hcHighGridState, reduceTransparencyOverride: false)
            }
            .frame(width: standardCanvas, height: standardCanvas)
            .clipped()
            .preferredColorScheme(mode.isDark ? .dark : .light)
            .environment(\.colorScheme, mode.isDark ? .dark : .light)

            let gridHCImage = try renderOffscreenView(
                gridHCView,
                size: CGSize(width: standardCanvas, height: standardCanvas),
                isDark: mode.isDark,
                renderScale: renderScale,
                settleInterval: 0.12,
                id: "wave33-honeycomb-hc-\(mode.suffix)"
            )
            assertValidImage(gridHCImage, label: "wave33-honeycomb-hc-\(mode.suffix)")

            // Top search bar band (searchPill + runningFilterPill) must show measurable HC delta.
            let searchBarBand = CGRect(x: 24, y: 12, width: standardCanvas - 48, height: 52)
            let searchBarDelta = Self.rectRegionDelta(
                gridHCImage,
                gridNormalImage,
                rectPoints: searchBarBand,
                canvasPoints: CGSize(width: standardCanvas, height: standardCanvas)
            )
            XCTAssertGreaterThan(
                searchBarDelta.meanRGBDelta,
                1.2,
                "Wave-33 Honeycomb search bar (\(mode.suffix)) Normal vs HC delta too low (meanDelta=\(String(format: "%.2f", searchBarDelta.meanRGBDelta)), p95=\(String(format: "%.2f", searchBarDelta.p95RGBDelta)))"
            )
            XCTAssertGreaterThan(
                searchBarDelta.p95RGBDelta,
                8.0,
                "Wave-33 Honeycomb search bar (\(mode.suffix)) lacks HC capsule stroke/backing contrast (p95=\(String(format: "%.2f", searchBarDelta.p95RGBDelta)))"
            )

            // Outer 10pt left & right gutters beside the search bar must stay free of pill bleed.
            let leftSearchGutter = CGRect(x: 0, y: 12, width: 10, height: 52)
            let rightSearchGutter = CGRect(x: standardCanvas - 10, y: 12, width: 10, height: 52)
            let leftSearchGutterDelta = Self.rectRegionDelta(
                gridHCImage,
                gridNormalImage,
                rectPoints: leftSearchGutter,
                canvasPoints: CGSize(width: standardCanvas, height: standardCanvas)
            )
            let rightSearchGutterDelta = Self.rectRegionDelta(
                gridHCImage,
                gridNormalImage,
                rectPoints: rightSearchGutter,
                canvasPoints: CGSize(width: standardCanvas, height: standardCanvas)
            )
            XCTAssertLessThan(
                leftSearchGutterDelta.meanRGBDelta,
                0.5,
                "Wave-33 Honeycomb long search query (\(mode.suffix)) bled into left outer gutter (meanDelta=\(String(format: "%.2f", leftSearchGutterDelta.meanRGBDelta)))"
            )
            XCTAssertLessThan(
                rightSearchGutterDelta.meanRGBDelta,
                0.5,
                "Wave-33 Honeycomb long search query (\(mode.suffix)) bled into right outer gutter (meanDelta=\(String(format: "%.2f", rightSearchGutterDelta.meanRGBDelta)))"
            )

            // Honeycomb center area (icons + inline micro-labels) must show measurable HC delta.
            let gridCenterBand = CGRect(x: 70, y: 110, width: standardCanvas - 140, height: standardCanvas - 220)
            let gridCenterDelta = Self.rectRegionDelta(
                gridHCImage,
                gridNormalImage,
                rectPoints: gridCenterBand,
                canvasPoints: CGSize(width: standardCanvas, height: standardCanvas)
            )
            XCTAssertGreaterThan(
                gridCenterDelta.p95RGBDelta,
                4.0,
                "Wave-33 Honeycomb micro-labels (\(mode.suffix)) lack measurable HC contrast delta (meanDelta=\(String(format: "%.2f", gridCenterDelta.meanRGBDelta)), p95=\(String(format: "%.2f", gridCenterDelta.p95RGBDelta)))"
            )

            sheetTiles.append((
                spec: TileSpec(
                    id: "wave33-honeycomb-normal-\(mode.suffix)",
                    title: "1. ALL Long Query + Micro-Labels",
                    subtitle: "\(mode.isDark ? "Dark" : "Light") · Normal",
                    isDark: mode.isDark,
                    highContrast: false,
                    backdrop: mode.backdrop,
                    scenario: .idle
                ),
                image: gridNormalImage
            ))
            sheetTiles.append((
                spec: TileSpec(
                    id: "wave33-honeycomb-hc-\(mode.suffix)",
                    title: "2. ALL Long Query + Micro-Labels (HC)",
                    subtitle: "\(mode.isDark ? "Dark" : "Light") · High Contrast",
                    isDark: mode.isDark,
                    highContrast: true,
                    backdrop: mode.backdrop,
                    scenario: .highContrastHovered
                ),
                image: gridHCImage
            ))

            // 2. RadialView Spatial Memory partial pins (Normal vs HC EmptySlotMark)
            applyCanonicalLayoutPreferences(highContrast: false)
            let spatialNormalSpec = TileSpec(
                id: "wave33-spatial-normal-\(mode.suffix)",
                title: "3. Spatial Memory Empty Slots",
                subtitle: "\(mode.isDark ? "Dark" : "Light") · Normal",
                isDark: mode.isDark,
                highContrast: false,
                backdrop: mode.backdrop,
                scenario: .spatialPartialPins
            )
            let spatialNormalImage = try renderTile(
                spatialNormalSpec,
                renderScale: renderScale,
                canvasSide: standardCanvas
            )
            assertValidImage(spatialNormalImage, label: spatialNormalSpec.id)

            applyCanonicalLayoutPreferences(highContrast: true)
            let spatialHCSpec = TileSpec(
                id: "wave33-spatial-hc-\(mode.suffix)",
                title: "4. Spatial Memory Empty Slots (HC)",
                subtitle: "\(mode.isDark ? "Dark" : "Light") · High Contrast EmptySlotMark",
                isDark: mode.isDark,
                highContrast: true,
                backdrop: mode.backdrop,
                scenario: .spatialPartialPins
            )
            let spatialHCImage = try renderTile(
                spatialHCSpec,
                renderScale: renderScale,
                canvasSide: standardCanvas
            )
            assertValidImage(spatialHCImage, label: spatialHCSpec.id)

            // Verify measurable pixel delta specifically inside every empty-slot
            // region (Wave-28 EmptySlotMark HC dashed border & '+' styling).
            for slotIndex in Self.spatialEmptySlotIndices {
                let centerMath = layout8.iconCenter(forSlot: slotIndex)
                let slotRect = CGRect(
                    x: standardCanvas / 2 + centerMath.x - emptySlotHalfSide,
                    y: standardCanvas / 2 - centerMath.y - emptySlotHalfSide,
                    width: emptySlotHalfSide * 2,
                    height: emptySlotHalfSide * 2
                )
                let slotDelta = Self.rectRegionDelta(
                    spatialHCImage,
                    spatialNormalImage,
                    rectPoints: slotRect,
                    canvasPoints: CGSize(width: standardCanvas, height: standardCanvas)
                )
                XCTAssertGreaterThan(
                    slotDelta.pixelCount,
                    200,
                    "Wave-33 Spatial empty slot \(slotIndex) (\(mode.suffix)) sample unexpectedly tiny (\(slotDelta.pixelCount) px)"
                )
                XCTAssertGreaterThan(
                    slotDelta.meanRGBDelta,
                    2.5,
                    "Wave-33 Spatial empty slot \(slotIndex) (\(mode.suffix)) EmptySlotMark Normal vs HC mean delta too low (meanDelta=\(String(format: "%.2f", slotDelta.meanRGBDelta)), p95=\(String(format: "%.2f", slotDelta.p95RGBDelta)))"
                )
                XCTAssertGreaterThan(
                    slotDelta.p95RGBDelta,
                    12.0,
                    "Wave-33 Spatial empty slot \(slotIndex) (\(mode.suffix)) EmptySlotMark lacks crisp HC stroke/glyph contrast (p95=\(String(format: "%.2f", slotDelta.p95RGBDelta)))"
                )
            }

            // Direct isolated A/B check on EmptySlotMark itself (fixed backdrop)
            // so HC dashed-stroke + '+' contrast is guarded independently of
            // WheelChrome.highContrastPlate.
            let markCanvas = CGSize(width: 80, height: 80)
            let markBg: Color = mode.isDark ? Color(white: 0.14) : Color(white: 0.88)
            let markNormalImg = try renderOffscreenView(
                ZStack {
                    markBg
                    EmptySlotMark(active: false, highContrast: false)
                }
                .frame(width: markCanvas.width, height: markCanvas.height)
                .preferredColorScheme(mode.isDark ? .dark : .light)
                .environment(\.colorScheme, mode.isDark ? .dark : .light),
                size: markCanvas,
                isDark: mode.isDark,
                renderScale: 1.0,
                settleInterval: 0.04,
                id: "wave33-emptyslotmark-normal-\(mode.suffix)"
            )
            let markHCImg = try renderOffscreenView(
                ZStack {
                    markBg
                    EmptySlotMark(active: false, highContrast: true)
                }
                .frame(width: markCanvas.width, height: markCanvas.height)
                .preferredColorScheme(mode.isDark ? .dark : .light)
                .environment(\.colorScheme, mode.isDark ? .dark : .light),
                size: markCanvas,
                isDark: mode.isDark,
                renderScale: 1.0,
                settleInterval: 0.04,
                id: "wave33-emptyslotmark-hc-\(mode.suffix)"
            )
            let isolatedMarkDelta = Self.rectRegionDelta(
                markHCImg,
                markNormalImg,
                rectPoints: CGRect(origin: .zero, size: markCanvas),
                canvasPoints: markCanvas
            )
            XCTAssertGreaterThan(
                isolatedMarkDelta.p95RGBDelta,
                15.0,
                "Isolated EmptySlotMark (\(mode.suffix)) Normal vs HC delta too small (mean=\(String(format: "%.2f", isolatedMarkDelta.meanRGBDelta)), p95=\(String(format: "%.2f", isolatedMarkDelta.p95RGBDelta)))"
            )

            sheetTiles.append((spec: spatialNormalSpec, image: spatialNormalImage))
            sheetTiles.append((spec: spatialHCSpec, image: spatialHCImage))
        }

        guard let outputPath = envPath, !outputPath.isEmpty else {
            return
        }

        let osVersion = ProcessInfo.processInfo.operatingSystemVersion
        let osLabel = "macOS \(osVersion.majorVersion).\(osVersion.minorVersion)"
        let sheet = try Self.compositeContactSheet(
            tiles: sheetTiles,
            columns: 4,
            rows: 2,
            headerTitle: "Halo Wave-33 Visual Regression Contact Sheet",
            headerSubtitle: "8 tiles (4×2 · Dark / Light)  ·  \(osLabel)  ·  ALL CappedWidth + Micro-Labels · Spatial EmptySlotMark HC"
        )
        assertValidImage(sheet, label: "composited-wave33-sheet")

        let outputURL = URL(fileURLWithPath: outputPath)
        try FileManager.default.createDirectory(
            at: outputURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Self.writePNG(sheet, to: outputURL)

        let reloaded = try Self.loadPNG(from: outputURL)
        XCTAssertEqual(reloaded.width, sheet.width, "Written Wave-33 sheet PNG width mismatch")
        XCTAssertEqual(reloaded.height, sheet.height, "Written Wave-33 sheet PNG height mismatch")
        assertValidImage(reloaded, label: "reloaded-wave33-sheet-png")
    }

    // MARK: - v1.4 surface regression checks

    /// Pixel-level guards for the Action Arc 2.0, Presenter Mode, Spatial
    /// Memory, and App Constellation tiles. `bareWheels` maps `isDark` to the
    /// hovered-slot-2 wheel without an arc (non-presenter, normal contrast).
    private func assertNewSurfaceRegressions(
        renderedTiles: [(spec: TileSpec, image: CGImage)],
        bareWheels: [Bool: CGImage]
    ) throws {
        func tile(_ id: String) throws -> CGImage {
            try XCTUnwrap(
                renderedTiles.first(where: { $0.spec.id == id })?.image,
                "Missing rendered \(id) tile"
            )
        }

        for (suffix, isDark) in [("dark", true), ("light", false)] {
            let bareWheel = try XCTUnwrap(bareWheels[isDark], "Missing bare wheel baseline (\(suffix))")
            let idle = try tile("idle-\(suffix)")

            // Action Arc 2.0: 6 chips + keyboard-selected window capsules.
            let arc2 = try tile("arc2-\(suffix)")
            let arc2VsBare = Self.meanAbsoluteDifference(arc2, bareWheel)
            XCTAssertGreaterThan(
                arc2VsBare,
                2.0,
                "Action Arc 2.0 (\(suffix)) should visibly differ from the bare wheel (mean pixel diff=\(arc2VsBare))"
            )
            let arc2Chips = Self.measureActionArcChipRegionDeltas(
                arcImage: arc2,
                bareWheelImage: bareWheel,
                slotIndex: 2,
                sectorCount: 8,
                chipCount: 6
            )
            XCTAssertEqual(arc2Chips.count, 6, "Action Arc 2.0 (\(suffix)): expected 6 chip regions")
            for chip in arc2Chips {
                XCTAssertGreaterThan(
                    chip.meanRGBDelta,
                    8.0,
                    "Action Arc 2.0 (\(suffix)) chip \(chip.chipIndex) appears invisible (meanDelta=\(String(format: "%.2f", chip.meanRGBDelta)), p95=\(String(format: "%.2f", chip.p95RGBDelta)))"
                )
                XCTAssertGreaterThan(
                    chip.p95RGBDelta,
                    30.0,
                    "Action Arc 2.0 (\(suffix)) chip \(chip.chipIndex) lacks rim/glyph contrast (p95Delta=\(String(format: "%.2f", chip.p95RGBDelta)))"
                )
            }
            let arc4 = try tile("arc-\(suffix)")
            let arc2VsArc4 = Self.meanAbsoluteDifference(arc2, arc4)
            XCTAssertGreaterThan(
                arc2VsArc4,
                1.0,
                "Action Arc 2.0 (\(suffix)) should differ from the 4-chip arc (mean pixel diff=\(arc2VsArc4))"
            )

            // Presenter Mode + Directional Beam.
            let presenter = try tile("presenter-\(suffix)")
            let presenterVsIdle = Self.meanAbsoluteDifference(presenter, idle)
            XCTAssertGreaterThan(
                presenterVsIdle,
                1.5,
                "Presenter Mode (\(suffix)) should differ from normal idle (mean pixel diff=\(presenterVsIdle))"
            )
            let presenterVsHover = Self.meanAbsoluteDifference(presenter, bareWheel)
            XCTAssertGreaterThan(
                presenterVsHover,
                0.4,
                "Presenter Mode (\(suffix)) should differ from the same non-presenter hover (mean pixel diff=\(presenterVsHover))"
            )

            // Spatial Memory partial pins: empty slots keep crisp placeholder rings.
            let spatial = try tile("spatial-\(suffix)")
            let spatialVsIdle = Self.meanAbsoluteDifference(spatial, idle)
            XCTAssertGreaterThan(
                spatialVsIdle,
                0.6,
                "Spatial Memory (\(suffix)) should differ from the fully populated idle wheel (mean pixel diff=\(spatialVsIdle))"
            )
            let layout = RadialGeometry.liveRingLayout(slotCount: 8)
            for slotIndex in Self.spatialEmptySlotIndices {
                let stdDev = Self.regionLuminanceStdDev(
                    spatial,
                    centerMath: layout.iconCenter(forSlot: slotIndex),
                    halfSidePoints: HaloUI.Geometry.iconSize / 2
                )
                XCTAssertGreaterThan(
                    stdDev,
                    5.0,
                    "Spatial Memory (\(suffix)) empty slot \(slotIndex) lacks a crisp placeholder ring (stdDev=\(String(format: "%.2f", stdDev)))"
                )
            }
        }

        // Keyboard window focus must visibly change the capsule shelf.
        applyCanonicalLayoutPreferences(highContrast: false)
        let unselectedArc2 = try renderTile(
            TileSpec(
                id: "arc2-unselected-light",
                title: "Action Arc 2.0 (no window focus)",
                subtitle: "Light · Light Desktop",
                isDark: false,
                highContrast: false,
                backdrop: .lightDesktop,
                scenario: .actionArcWindows(selectedWindow: nil)
            ),
            renderScale: 2.0
        )
        let selectionDiff = Self.meanAbsoluteDifference(try tile("arc2-light"), unselectedArc2)
        XCTAssertGreaterThan(
            selectionDiff,
            0.2,
            "Keyboard-selected window capsule should visibly differ from an unselected shelf (mean pixel diff=\(selectionDiff))"
        )
    }

    /// Luminance standard deviation inside a square centered on a
    /// math-convention (y-up, wheel-centered) point.
    private static func regionLuminanceStdDev(
        _ image: CGImage,
        centerMath: CGPoint,
        halfSidePoints: CGFloat,
        canvasPoints: CGFloat = VisualContactSheetTests.tileCanvasPoints
    ) -> Double {
        let w = image.width
        let h = image.height
        let bytes = extractRGBA(image)
        guard w > 0, h > 0, bytes.count == w * h * 4 else { return 0 }

        let scale = CGFloat(w) / canvasPoints
        let cx = (canvasPoints / 2 + centerMath.x) * scale
        let cy = (canvasPoints / 2 - centerMath.y) * scale
        let half = halfSidePoints * scale
        let minX = max(0, Int(floor(cx - half)))
        let maxX = min(w - 1, Int(ceil(cx + half)))
        let minY = max(0, Int(floor(cy - half)))
        let maxY = min(h - 1, Int(ceil(cy + half)))
        guard minX <= maxX, minY <= maxY else { return 0 }

        var count = 0.0
        var sum = 0.0
        var sumSq = 0.0
        for py in minY...maxY {
            for px in minX...maxX {
                let off = (py * w + px) * 4
                let lum = 0.2126 * Double(bytes[off]) + 0.7152 * Double(bytes[off + 1]) + 0.0722 * Double(bytes[off + 2])
                sum += lum
                sumSq += lum * lum
                count += 1
            }
        }
        let mean = sum / count
        return sqrt(max(0, sumSq / count - mean * mean))
    }

    // MARK: - Tile specifications

    private enum BackdropStyle: String, Sendable {
        case darkDesktop = "Dark Desktop"
        case lightDesktop = "Light Desktop"
        case colorfulWallpaper = "Colorful Wallpaper"
    }

    private enum WheelScenario: Equatable, Sendable {
        case idle
        case hoveredWithLabel
        case highContrastHovered
        case actionArc
        case actionArcSixChips
        case actionArcBaseline
        case multiProfile
        /// Action Arc 2.0: 3 built-ins + 3 custom chips and same-app window
        /// capsules, optionally with one capsule keyboard-focused.
        case actionArcWindows(selectedWindow: Int?)
        /// Presenter Mode + Directional Beam while hovering a chromatic slot.
        case presenterBeam
        /// Spatial Memory Mode: 3 fixed pins and 5 open empty slots.
        case spatialPartialPins
        /// `AppConstellationView` with 8 wheel apps and 6 runner-ups.
        case constellation
    }

    private struct TileSpec: Sendable {
        let id: String
        let title: String
        let subtitle: String
        let isDark: Bool
        let highContrast: Bool
        let backdrop: BackdropStyle
        let scenario: WheelScenario

        var settleInterval: TimeInterval {
            switch scenario {
            case .actionArc, .actionArcSixChips, .actionArcWindows:
                // Allow ActionArcView's ChipEntryAnimation spring + stagger to finish.
                return 0.65
            case .presenterBeam:
                // Let the directional beam's opacity transition settle.
                return 0.3
            case .idle, .hoveredWithLabel, .highContrastHovered, .actionArcBaseline, .multiProfile,
                 .spatialPartialPins, .constellation:
                return 0.08
            }
        }
    }

    private static func contactSheetSpecs() -> [TileSpec] {
        // Rows 0–1: Dark across all 10 states; Rows 2–3: Light across all 10 states.
        // Backdrops span dark gradient, light desktop gradient, and high-saturation
        // colorful wallpaper (shared by Hovered and High Contrast for direct A/B).
        return [
            // Rows 0–1 — Dark
            TileSpec(
                id: "idle-dark",
                title: "1. Wheel Idle",
                subtitle: "Dark · Dark Desktop",
                isDark: true,
                highContrast: false,
                backdrop: .darkDesktop,
                scenario: .idle
            ),
            TileSpec(
                id: "hovered-dark",
                title: "2. Hovered + Label Chip",
                subtitle: "Dark · Colorful Wallpaper",
                isDark: true,
                highContrast: false,
                backdrop: .colorfulWallpaper,
                scenario: .hoveredWithLabel
            ),
            TileSpec(
                id: "highcontrast-dark",
                title: "3. High Contrast",
                subtitle: "Dark · Colorful Wallpaper",
                isDark: true,
                highContrast: true,
                backdrop: .colorfulWallpaper,
                scenario: .highContrastHovered
            ),
            TileSpec(
                id: "arc-dark",
                title: "4. Action Arc (Hover + AX Gate)",
                subtitle: "Dark · Dark Desktop",
                isDark: true,
                highContrast: false,
                backdrop: .darkDesktop,
                scenario: .actionArc
            ),
            TileSpec(
                id: "multiprofile-dark",
                title: "5. Multi-Profile Tab Bar",
                subtitle: "Dark · Dark Desktop",
                isDark: true,
                highContrast: false,
                backdrop: .darkDesktop,
                scenario: .multiProfile
            ),
            TileSpec(
                id: "arc-highcontrast-dark",
                title: "6. Action Arc High Contrast",
                subtitle: "Dark · Dark Desktop",
                isDark: true,
                highContrast: true,
                backdrop: .darkDesktop,
                scenario: .actionArc
            ),
            TileSpec(
                id: "arc2-dark",
                title: "7. Action Arc 2.0 (6 Chips + Windows)",
                subtitle: "Dark · Dark Desktop",
                isDark: true,
                highContrast: false,
                backdrop: .darkDesktop,
                scenario: .actionArcWindows(selectedWindow: 0)
            ),
            TileSpec(
                id: "presenter-dark",
                title: "8. Presenter Mode + Beam",
                subtitle: "Dark · Dark Desktop",
                isDark: true,
                highContrast: false,
                backdrop: .darkDesktop,
                scenario: .presenterBeam
            ),
            TileSpec(
                id: "spatial-dark",
                title: "9. Spatial Memory (3 Pins)",
                subtitle: "Dark · Dark Desktop",
                isDark: true,
                highContrast: false,
                backdrop: .darkDesktop,
                scenario: .spatialPartialPins
            ),
            TileSpec(
                id: "constellation-dark",
                title: "10. App Constellation",
                subtitle: "Dark · Dark Desktop",
                isDark: true,
                highContrast: false,
                backdrop: .darkDesktop,
                scenario: .constellation
            ),

            // Rows 2–3 — Light
            TileSpec(
                id: "idle-light",
                title: "1. Wheel Idle",
                subtitle: "Light · Light Desktop",
                isDark: false,
                highContrast: false,
                backdrop: .lightDesktop,
                scenario: .idle
            ),
            TileSpec(
                id: "hovered-light",
                title: "2. Hovered + Label Chip",
                subtitle: "Light · Colorful Wallpaper",
                isDark: false,
                highContrast: false,
                backdrop: .colorfulWallpaper,
                scenario: .hoveredWithLabel
            ),
            TileSpec(
                id: "highcontrast-light",
                title: "3. High Contrast",
                subtitle: "Light · Colorful Wallpaper",
                isDark: false,
                highContrast: true,
                backdrop: .colorfulWallpaper,
                scenario: .highContrastHovered
            ),
            TileSpec(
                id: "arc-light",
                title: "4. Action Arc (Hover + AX Gate)",
                subtitle: "Light · Light Desktop",
                isDark: false,
                highContrast: false,
                backdrop: .lightDesktop,
                scenario: .actionArc
            ),
            TileSpec(
                id: "multiprofile-light",
                title: "5. Multi-Profile Tab Bar",
                subtitle: "Light · Light Desktop",
                isDark: false,
                highContrast: false,
                backdrop: .lightDesktop,
                scenario: .multiProfile
            ),
            TileSpec(
                id: "arc-highcontrast-light",
                title: "6. Action Arc High Contrast",
                subtitle: "Light · Light Desktop",
                isDark: false,
                highContrast: true,
                backdrop: .lightDesktop,
                scenario: .actionArc
            ),
            TileSpec(
                id: "arc2-light",
                title: "7. Action Arc 2.0 (6 Chips + Windows)",
                subtitle: "Light · Light Desktop",
                isDark: false,
                highContrast: false,
                backdrop: .lightDesktop,
                scenario: .actionArcWindows(selectedWindow: 0)
            ),
            TileSpec(
                id: "presenter-light",
                title: "8. Presenter Mode + Beam",
                subtitle: "Light · Light Desktop",
                isDark: false,
                highContrast: false,
                backdrop: .lightDesktop,
                scenario: .presenterBeam
            ),
            TileSpec(
                id: "spatial-light",
                title: "9. Spatial Memory (3 Pins)",
                subtitle: "Light · Light Desktop",
                isDark: false,
                highContrast: false,
                backdrop: .lightDesktop,
                scenario: .spatialPartialPins
            ),
            TileSpec(
                id: "constellation-light",
                title: "10. App Constellation",
                subtitle: "Light · Light Desktop",
                isDark: false,
                highContrast: false,
                backdrop: .lightDesktop,
                scenario: .constellation
            ),
        ]
    }

    // MARK: - Deterministic mock states

    private static let workProfileID = UUID(uuidString: "11111111-1111-1111-1111-111111111101")!
    private static let codeProfileID = UUID(uuidString: "11111111-1111-1111-1111-111111111102")!
    private static let focusProfileID = UUID(uuidString: "11111111-1111-1111-1111-111111111103")!
    private static let customActionID = UUID(uuidString: "22222222-2222-2222-2222-222222222201")!
    private static let folderActionID = UUID(uuidString: "22222222-2222-2222-2222-222222222202")!
    private static let urlActionID = UUID(uuidString: "22222222-2222-2222-2222-222222222203")!
    private static let shortcutActionID = UUID(uuidString: "22222222-2222-2222-2222-222222222204")!

    /// Slots left open (`app == nil`) in the Spatial Memory partial-pin tile.
    private static let spatialEmptySlotIndices = [1, 3, 4, 6, 7]

    /// Spatial Memory partial-pin wheel: slots 0, 2, and 5 pinned, every
    /// other slot left as an open placeholder.
    private static func makeSpatialMemorySlots() -> [HaloSlot] {
        let mock = makeMockSlots()
        return mock.map { slot in
            spatialEmptySlotIndices.contains(slot.id)
                ? HaloSlot.emptySlot(id: slot.id, fallback: IdentityConflictResolver.neutral)
                : slot
        }
    }

    /// 8 inner-orbit wheel apps plus 6 outer-orbit runner-ups with
    /// deterministic 7-day usage.
    private static func makeConstellationNodes() -> [ConstellationNodeInput] {
        let slotted: [(String, String, Int, SlotSource, (Double, Double, Double))] = [
            ("safari", "Safari", 212, .pinned, (0.16, 0.56, 0.96)),
            ("terminal", "Terminal", 176, .pinned, (0.16, 0.78, 0.48)),
            ("code", "Code Studio", 240, .pinned, (0.40, 0.45, 0.96)),
            ("notes", "Notes", 64, .mfu, (0.95, 0.72, 0.16)),
            ("mail", "Mail", 118, .mfu, (0.14, 0.74, 0.88)),
            ("audio", "Audio", 42, .mru, (0.94, 0.28, 0.42)),
            ("render", "Render", 27, .mru, (0.68, 0.34, 0.94)),
            ("design", "Design Board", 88, .mfu, (0.96, 0.46, 0.22)),
        ]
        let runnerUps: [(String, String, Int, (Double, Double, Double))] = [
            ("calendar", "Calendar", 22, (0.92, 0.30, 0.30)),
            ("photos", "Photos", 18, (0.98, 0.62, 0.20)),
            ("maps", "Maps", 14, (0.30, 0.80, 0.42)),
            ("music", "Music", 11, (0.96, 0.26, 0.52)),
            ("files", "Files", 8, (0.34, 0.62, 0.98)),
            ("chat", "Chat", 5, (0.52, 0.84, 0.30)),
        ]
        let total = Double(slotted.reduce(0) { $0 + $1.2 } + runnerUps.reduce(0) { $0 + $1.2 })
        let busiest = Double(slotted.map(\.2).max() ?? 1)

        var nodes: [ConstellationNodeInput] = []
        for (index, entry) in slotted.enumerated() {
            nodes.append(ConstellationNodeInput(
                id: "com.halo.visual.mock.\(entry.0)",
                label: entry.1,
                activations7d: entry.2,
                normalizedScore: Double(entry.2) / busiest,
                activationShare: Double(entry.2) / total,
                source: entry.3,
                isSlotted: true,
                slotIndex: index,
                color: IdentityColor.fromSRGB(r: entry.4.0, g: entry.4.1, b: entry.4.2)
            ))
        }
        for entry in runnerUps {
            nodes.append(ConstellationNodeInput(
                id: "com.halo.visual.mock.\(entry.0)",
                label: entry.1,
                activations7d: entry.2,
                normalizedScore: Double(entry.2) / busiest,
                activationShare: Double(entry.2) / total,
                source: .empty,
                isSlotted: false,
                slotIndex: nil,
                color: IdentityColor.fromSRGB(r: entry.3.0, g: entry.3.1, b: entry.3.2)
            ))
        }
        return nodes
    }

    /// Deterministic 8-slot wheel using synthetic mock bundle IDs so rendering
    /// never depends on user-installed apps in `/Applications`.
    private static func makeMockSlots() -> [HaloSlot] {
        [
            HaloSlot(
                id: 0,
                app: AppRef(bundleID: "com.halo.visual.mock.safari", name: "Safari"),
                identityColor: IdentityColor.fromSRGB(r: 0.16, g: 0.56, b: 0.96),
                runState: .running
            ),
            HaloSlot(
                id: 1,
                app: AppRef(bundleID: "com.halo.visual.mock.terminal", name: "Terminal"),
                identityColor: IdentityColor.fromSRGB(r: 0.16, g: 0.78, b: 0.48),
                runState: .running
            ),
            HaloSlot(
                id: 2,
                app: AppRef(bundleID: "com.halo.visual.mock.code", name: "Code Studio"),
                identityColor: IdentityColor.fromSRGB(r: 0.40, g: 0.45, b: 0.96),
                runState: .running
            ),
            HaloSlot(
                id: 3,
                app: AppRef(bundleID: "com.halo.visual.mock.notes", name: "Notes"),
                identityColor: IdentityColor.fromSRGB(r: 0.95, g: 0.72, b: 0.16),
                runState: .launchable
            ),
            HaloSlot(
                id: 4,
                app: AppRef(bundleID: "com.halo.visual.mock.mail", name: "Mail"),
                identityColor: IdentityColor.fromSRGB(r: 0.14, g: 0.74, b: 0.88),
                runState: .running
            ),
            HaloSlot(
                id: 5,
                app: AppRef(bundleID: "com.halo.visual.mock.audio", name: "Audio"),
                identityColor: IdentityColor.fromSRGB(r: 0.94, g: 0.28, b: 0.42),
                runState: .launchable
            ),
            HaloSlot(
                id: 6,
                app: AppRef(bundleID: "com.halo.visual.mock.render", name: "Render"),
                identityColor: IdentityColor.fromSRGB(r: 0.68, g: 0.34, b: 0.94),
                runState: .failed
            ),
            HaloSlot.emptySlot(id: 7, fallback: IdentityConflictResolver.neutral),
        ]
    }

    private static func makeSixArcChips() -> [ArcChip] {
        [
            .builtin(.quit),
            .builtin(.fullscreenToggle),
            .builtin(.hide),
            .custom(HaloAction(
                id: Self.folderActionID,
                label: "Projects",
                kind: .openFolder,
                payload: "~/Projects"
            )),
            .custom(HaloAction(
                id: Self.urlActionID,
                label: "Docs",
                kind: .openURL,
                payload: "https://example.com/docs"
            )),
            .custom(HaloAction(
                id: Self.shortcutActionID,
                label: "New Tab",
                kind: .keyboardShortcut,
                payload: "⌘T",
                sfSymbol: "plus.square"
            )),
        ]
    }

    private func makeState(for scenario: WheelScenario) -> HaloState {
        let state = HaloState()
        state.slotCount = 8
        state.slots = Self.makeMockSlots()
        state.summonProgress = 1.0
        state.dismissProgress = 0.0
        state.edgeAnchor = .none

        switch scenario {
        case .idle:
            state.phase = .idle

        case .hoveredWithLabel:
            state.phase = .previewing(1)

        case .highContrastHovered:
            state.phase = .previewing(1)

        case .actionArc:
            state.phase = .hovering(2)
            let customChip = HaloAction(
                id: Self.customActionID,
                label: "New Tab",
                kind: .keyboardShortcut,
                payload: "⌘T",
                sfSymbol: "plus.square"
            )
            state.activeArc = ActiveArc(
                slotIndex: 2,
                bundleID: "com.halo.visual.mock.code",
                appName: "Code Studio",
                chips: [
                    .builtin(.quit),
                    .builtin(.fullscreenToggle),
                    .builtin(.hide),
                    .custom(customChip),
                ],
                appIsFullscreen: false,
                axGranted: false // Forces Fullscreen chip into AX-gated visual state
            )
            state.arcHoverChip = 0 // Hover "Quit" chip

        case .actionArcBaseline:
            // Identical hovered wheel without an open Action Arc, used as a
            // pixel-exact baseline to measure chip-region visual contrast.
            state.phase = .hovering(2)
            state.activeArc = nil
            state.arcHoverChip = nil

        case .multiProfile:
            state.phase = .idle
            let workTint = IdentityColor.fromSRGB(r: 0.16, g: 0.68, b: 0.95)
            state.profilePills = [
                ProfilePill(id: GridProfile.id, name: GridProfile.displayName, tint: nil),
                ProfilePill(id: Self.workProfileID, name: "Work", tint: workTint),
                ProfilePill(id: Self.codeProfileID, name: "Code", tint: IdentityColor.fromSRGB(r: 0.56, g: 0.38, b: 0.96)),
                ProfilePill(id: Self.focusProfileID, name: "Focus", tint: IdentityColor.fromSRGB(r: 0.95, g: 0.62, b: 0.18)),
            ]
            state.activeProfileID = Self.workProfileID
            state.profileTint = workTint

        case .actionArcSixChips:
            state.phase = .hovering(2)
            state.activeArc = ActiveArc(
                slotIndex: 2,
                bundleID: "com.halo.visual.mock.code",
                appName: "Code Studio",
                chips: Self.makeSixArcChips(),
                appIsFullscreen: false,
                axGranted: true
            )
            state.arcHoverChip = nil

        case .actionArcWindows(let selectedWindow):
            state.phase = .hovering(2)
            var arc = ActiveArc(
                slotIndex: 2,
                bundleID: "com.halo.visual.mock.code",
                appName: "Code Studio",
                chips: Self.makeSixArcChips(),
                appIsFullscreen: false,
                axGranted: true
            )
            arc.windows = [
                AppWindowSummary(id: 0, title: "HaloApp.swift — Halo", isMinimized: false),
                AppWindowSummary(id: 1, title: "Release Notes v1.4.md", isMinimized: false),
                AppWindowSummary(id: 2, title: "Scratch — Untitled", isMinimized: true),
            ]
            state.activeArc = arc
            state.arcHoverChip = nil
            state.arcSelectedWindowIndex = selectedWindow

        case .presenterBeam:
            state.phase = .hovering(2)

        case .spatialPartialPins:
            state.phase = .idle
            state.slots = Self.makeSpatialMemorySlots()

        case .constellation:
            state.phase = .idle
        }

        return state
    }

    // MARK: - Offscreen AppKit / SwiftUI Tile Renderer

    /// Hosts `RadialView` over a deterministic synthetic backdrop inside an
    /// offscreen borderless `NSWindow` so AppKit-backed effects
    /// (`NSVisualEffectView`, `.ultraThinMaterial`, macOS 26 `.glassEffect`)
    /// and `.onAppear` entry animations (`ActionArcView`) render faithfully
    /// without requiring Screen Recording or Accessibility permissions.
    private static func makeSevenLongProfilePills() -> [ProfilePill] {
        let namesAndHues: [(String, Double)] = [
            ("Engineering & Systems", 220),
            ("Product Design Studio", 315),
            ("Communications & Mail", 195),
            ("Research & Writing Lab", 42),
            ("Media Production Suite", 350),
            ("Finance & Operations", 145),
            ("Personal Productivity", 268),
        ]
        var pills: [ProfilePill] = [
            ProfilePill(id: GridProfile.id, name: GridProfile.displayName, tint: nil),
        ]
        for (idx, entry) in namesAndHues.enumerated() {
            let uuidString = String(format: "33333333-3333-3333-3333-3333333333%02d", idx + 1)
            let id = UUID(uuidString: uuidString)!
            let tint = IdentityColor(lightness: 0.62, chroma: 0.19, hue: entry.1)
            pills.append(ProfilePill(id: id, name: entry.0, tint: tint))
        }
        return pills
    }

    private static func makeMultiRingMockSlots(count: Int) -> [HaloSlot] {
        (0..<count).map { idx in
            let hue = Double(idx) * (360.0 / Double(max(count, 1)))
            return HaloSlot(
                id: idx,
                app: AppRef(
                    bundleID: "com.halo.visual.mock.dockapp.\(idx)",
                    name: "Dock App \(idx + 1)"
                ),
                identityColor: IdentityColor(lightness: 0.66, chroma: 0.19, hue: hue),
                runState: .running
            )
        }
    }

    private func renderOffscreenView<V: View>(
        _ rootView: V,
        size: CGSize,
        isDark: Bool,
        renderScale: CGFloat,
        settleInterval: TimeInterval,
        id: String
    ) throws -> CGImage {
        let appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        let previousAppAppearance = NSApp.appearance
        NSApp.appearance = appearance
        defer { NSApp.appearance = previousAppAppearance }

        let hostingView = NSHostingView(rootView: rootView)
        hostingView.frame = NSRect(origin: .zero, size: size)
        hostingView.appearance = appearance

        let windowRect = NSRect(x: -16000, y: -16000, width: size.width, height: size.height)
        let window = NSWindow(
            contentRect: windowRect,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = appearance
        window.isOpaque = true
        window.backgroundColor = isDark ? .black : .white
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.contentView = hostingView

        defer {
            window.orderOut(nil)
            window.contentView = nil
        }

        window.orderBack(nil)
        hostingView.layoutSubtreeIfNeeded()
        hostingView.displayIfNeeded()

        RunLoop.main.run(until: Date().addingTimeInterval(settleInterval))

        hostingView.layoutSubtreeIfNeeded()
        hostingView.displayIfNeeded()

        let pixelW = Int((size.width * renderScale).rounded())
        let pixelH = Int((size.height * renderScale).rounded())
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelW,
            pixelsHigh: pixelH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .calibratedRGB,
            bytesPerRow: pixelW * 4,
            bitsPerPixel: 32
        ) else {
            throw VisualHarnessError.bitmapAllocationFailed(id)
        }
        rep.size = size

        if let appearance {
            appearance.performAsCurrentDrawingAppearance {
                hostingView.cacheDisplay(in: hostingView.bounds, to: rep)
            }
        } else {
            hostingView.cacheDisplay(in: hostingView.bounds, to: rep)
        }

        guard let cgImage = rep.cgImage else {
            throw VisualHarnessError.cgImageExtractionFailed(id)
        }
        return cgImage
    }

    private struct RegionDeltaMetrics {
        let pixelCount: Int
        let meanRGBDelta: Double
        let p95RGBDelta: Double
    }

    private static func rectRegionDelta(
        _ a: CGImage,
        _ b: CGImage,
        rectPoints: CGRect,
        canvasPoints: CGSize
    ) -> RegionDeltaMetrics {
        let w = a.width
        let h = a.height
        guard w == b.width, h == b.height, w > 0, h > 0,
              canvasPoints.width > 0, canvasPoints.height > 0 else {
            return RegionDeltaMetrics(pixelCount: 0, meanRGBDelta: 0, p95RGBDelta: 0)
        }
        let bytesA = extractRGBA(a)
        let bytesB = extractRGBA(b)
        guard bytesA.count == bytesB.count, !bytesA.isEmpty else {
            return RegionDeltaMetrics(pixelCount: 0, meanRGBDelta: 0, p95RGBDelta: 0)
        }

        let scaleX = CGFloat(w) / canvasPoints.width
        let scaleY = CGFloat(h) / canvasPoints.height
        let minX = max(0, Int(floor(rectPoints.minX * scaleX)))
        let maxX = min(w - 1, Int(ceil(rectPoints.maxX * scaleX)) - 1)
        let minY = max(0, Int(floor(rectPoints.minY * scaleY)))
        let maxY = min(h - 1, Int(ceil(rectPoints.maxY * scaleY)) - 1)
        guard minX <= maxX, minY <= maxY else {
            return RegionDeltaMetrics(pixelCount: 0, meanRGBDelta: 0, p95RGBDelta: 0)
        }

        var deltas: [Double] = []
        deltas.reserveCapacity((maxX - minX + 1) * (maxY - minY + 1))
        var sum = 0.0
        for py in minY...maxY {
            let rowOff = py * w * 4
            for px in minX...maxX {
                let off = rowOff + px * 4
                let dr = abs(Int(bytesA[off]) - Int(bytesB[off]))
                let dg = abs(Int(bytesA[off + 1]) - Int(bytesB[off + 1]))
                let db = abs(Int(bytesA[off + 2]) - Int(bytesB[off + 2]))
                let delta = Double(dr + dg + db) / 3.0
                deltas.append(delta)
                sum += delta
            }
        }
        guard !deltas.isEmpty else {
            return RegionDeltaMetrics(pixelCount: 0, meanRGBDelta: 0, p95RGBDelta: 0)
        }
        deltas.sort()
        let p95 = deltas[min(deltas.count - 1, Int(Double(deltas.count) * 0.95))]
        return RegionDeltaMetrics(
            pixelCount: deltas.count,
            meanRGBDelta: sum / Double(deltas.count),
            p95RGBDelta: p95
        )
    }

    /// Measures RGB delta between `a` and `b` across an annular band
    /// `[innerRadiusPoints, outerRadiusPoints]` centered on the canvas.
    /// Optionally restricts samples to `mathX <= maxMathXPoints` (wheel-center
    /// x-right coordinates) to isolate one side of the wheel.
    private static func annularBandDelta(
        _ a: CGImage,
        _ b: CGImage,
        innerRadiusPoints: CGFloat,
        outerRadiusPoints: CGFloat,
        canvasPoints: CGFloat,
        maxMathXPoints: CGFloat? = nil
    ) -> RegionDeltaMetrics {
        let w = a.width
        let h = a.height
        guard w == b.width, h == b.height, w > 0, h > 0, canvasPoints > 0 else {
            return RegionDeltaMetrics(pixelCount: 0, meanRGBDelta: 0, p95RGBDelta: 0)
        }
        let bytesA = extractRGBA(a)
        let bytesB = extractRGBA(b)
        guard bytesA.count == bytesB.count, !bytesA.isEmpty else {
            return RegionDeltaMetrics(pixelCount: 0, meanRGBDelta: 0, p95RGBDelta: 0)
        }

        let scale = CGFloat(w) / canvasPoints
        let cx = CGFloat(w) / 2
        let cy = CGFloat(h) / 2
        let rInSq = (innerRadiusPoints * scale) * (innerRadiusPoints * scale)
        let rOutSq = (outerRadiusPoints * scale) * (outerRadiusPoints * scale)
        let maxDxPx = maxMathXPoints.map { $0 * scale }

        var deltas: [Double] = []
        var sum = 0.0
        for py in 0..<h {
            let dy = CGFloat(py) + 0.5 - cy
            let dySq = dy * dy
            if dySq > rOutSq { continue }
            let rowOff = py * w * 4
            for px in 0..<w {
                let dx = CGFloat(px) + 0.5 - cx
                if let maxDxPx, dx > maxDxPx { continue }
                let distSq = dx * dx + dySq
                if distSq < rInSq || distSq > rOutSq { continue }

                let off = rowOff + px * 4
                let dr = abs(Int(bytesA[off]) - Int(bytesB[off]))
                let dg = abs(Int(bytesA[off + 1]) - Int(bytesB[off + 1]))
                let db = abs(Int(bytesA[off + 2]) - Int(bytesB[off + 2]))
                let delta = Double(dr + dg + db) / 3.0
                deltas.append(delta)
                sum += delta
            }
        }
        guard !deltas.isEmpty else {
            return RegionDeltaMetrics(pixelCount: 0, meanRGBDelta: 0, p95RGBDelta: 0)
        }
        deltas.sort()
        let p95 = deltas[min(deltas.count - 1, Int(Double(deltas.count) * 0.95))]
        return RegionDeltaMetrics(
            pixelCount: deltas.count,
            meanRGBDelta: sum / Double(deltas.count),
            p95RGBDelta: p95
        )
    }

    private func renderTile(
        _ spec: TileSpec,
        renderScale: CGFloat,
        canvasSide: CGFloat = VisualContactSheetTests.tileCanvasPoints
    ) throws -> CGImage {
        let state = makeState(for: spec.scenario)
        let rootView = TileSceneView(
            state: state,
            scenario: spec.scenario,
            backdrop: spec.backdrop,
            isDark: spec.isDark,
            canvasSide: canvasSide
        )
        return try renderOffscreenView(
            rootView,
            size: CGSize(width: canvasSide, height: canvasSide),
            isDark: spec.isDark,
            renderScale: renderScale,
            settleInterval: spec.settleInterval,
            id: spec.id
        )
    }

    // MARK: - Contact Sheet Compositor

    private static func compositeContactSheet(
        tiles: [(spec: TileSpec, image: CGImage)],
        columns: Int,
        rows: Int,
        headerTitle: String = "Halo Visual Contact Sheet",
        headerSubtitle: String? = nil
    ) throws -> CGImage {
        let tileW = sheetTilePixels
        let tileH = sheetTilePixels
        let headerH = tileHeaderPixels
        let cellW = tileW
        let cellH = tileH + headerH
        let gutter = gridGutterPixels
        let topBarH = sheetHeaderPixels

        let totalW = gutter + columns * (cellW + gutter)
        let totalH = topBarH + gutter + rows * (cellH + gutter)

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: nil,
                width: totalW,
                height: totalH,
                bitsPerComponent: 8,
                bytesPerRow: totalW * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else {
            throw VisualHarnessError.contextCreationFailed
        }

        // Sheet canvas background (neutral dark graphite so both Dark & Light
        // tiles separate cleanly with crisp borders).
        ctx.setFillColor(CGColor(red: 0.085, green: 0.090, blue: 0.105, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: totalW, height: totalH))

        // Top sheet header bar (CG coordinates: y=0 at bottom).
        let headerBarRect = CGRect(x: 0, y: totalH - topBarH, width: totalW, height: topBarH)
        ctx.setFillColor(CGColor(red: 0.12, green: 0.125, blue: 0.145, alpha: 1.0))
        ctx.fill(headerBarRect)

        // Subtle separator line below header.
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.10))
        ctx.fill(CGRect(x: 0, y: totalH - topBarH, width: totalW, height: 1))

        // Draw sheet header text & synthetic Halo badge via NSGraphicsContext.
        let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
        let prevCtx = NSGraphicsContext.current
        NSGraphicsContext.current = nsCtx
        defer { NSGraphicsContext.current = prevCtx }

        // Synthetic emblem badge drawn via NSImage(size:flipped:drawingHandler:)
        let badgeImage = makeSyntheticHaloEmblem(side: 32)
        badgeImage.draw(in: NSRect(
            x: CGFloat(gutter),
            y: CGFloat(totalH - topBarH) + (CGFloat(topBarH) - 32) / 2,
            width: 32,
            height: 32
        ))

        let osVersion = ProcessInfo.processInfo.operatingSystemVersion
        let osLabel = "macOS \(osVersion.majorVersion).\(osVersion.minorVersion)"
        let headerMeta = headerSubtitle
            ?? "\(tiles.count) states (\(columns)×\(rows) · Dark / Light)  ·  \(osLabel)  ·  Deterministic Synthetic Fixtures"

        drawText(
            headerTitle,
            at: NSPoint(x: CGFloat(gutter + 44), y: CGFloat(totalH - topBarH) + 29),
            font: NSFont.systemFont(ofSize: 20, weight: .bold),
            color: NSColor(white: 0.96, alpha: 1.0)
        )
        drawText(
            headerMeta,
            at: NSPoint(x: CGFloat(gutter + 44), y: CGFloat(totalH - topBarH) + 11),
            font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular),
            color: NSColor(white: 0.68, alpha: 1.0)
        )

        // Draw each tile cell.
        ctx.interpolationQuality = .high
        for (index, item) in tiles.enumerated() {
            let col = index % columns
            let row = index / columns

            let cellX = gutter + col * (cellW + gutter)
            let cellTopY = totalH - topBarH - gutter - row * (cellH + gutter)
            let cellBottomY = cellTopY - cellH

            let cardRect = CGRect(x: cellX, y: cellBottomY, width: cellW, height: cellH)
            let imageRect = CGRect(x: cellX, y: cellBottomY, width: tileW, height: tileH)
            let titleBarRect = CGRect(x: cellX, y: cellBottomY + tileH, width: cellW, height: headerH)

            // Card container fill.
            ctx.setFillColor(CGColor(red: 0.135, green: 0.142, blue: 0.165, alpha: 1.0))
            ctx.fill(cardRect)

            // Draw rendered tile bitmap cleanly scaled to tileW × tileH.
            ctx.draw(item.image, in: imageRect)

            // Tile header bar.
            ctx.setFillColor(
                item.spec.isDark
                    ? CGColor(red: 0.14, green: 0.15, blue: 0.18, alpha: 1.0)
                    : CGColor(red: 0.20, green: 0.21, blue: 0.25, alpha: 1.0)
            )
            ctx.fill(titleBarRect)

            // Divider between title bar and tile image.
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.12))
            ctx.fill(CGRect(x: cellX, y: cellBottomY + tileH, width: cellW, height: 1))

            // Mode pill indicator dot (dark moon indigo vs light sun amber).
            let dotRect = CGRect(
                x: CGFloat(cellX + 12),
                y: CGFloat(cellBottomY + tileH) + 16,
                width: 11,
                height: 11
            )
            ctx.setFillColor(
                item.spec.isDark
                    ? CGColor(red: 0.48, green: 0.62, blue: 0.98, alpha: 1.0)
                    : CGColor(red: 0.98, green: 0.78, blue: 0.26, alpha: 1.0)
            )
            ctx.fillEllipse(in: dotRect)

            // Tile title & subtitle.
            drawText(
                item.spec.title,
                at: NSPoint(x: CGFloat(cellX + 30), y: CGFloat(cellBottomY + tileH) + 22),
                font: NSFont.systemFont(ofSize: 13.5, weight: .semibold),
                color: NSColor(white: 0.96, alpha: 1.0)
            )
            drawText(
                item.spec.subtitle,
                at: NSPoint(x: CGFloat(cellX + 30), y: CGFloat(cellBottomY + tileH) + 6),
                font: NSFont.monospacedSystemFont(ofSize: 10.5, weight: .regular),
                color: NSColor(white: 0.72, alpha: 1.0)
            )

            // Crisp outer border around each tile card.
            ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.18))
            ctx.setLineWidth(1.0)
            ctx.stroke(cardRect.insetBy(dx: 0.5, dy: 0.5))
        }

        guard let output = ctx.makeImage() else {
            throw VisualHarnessError.cgImageExtractionFailed("contact-sheet")
        }
        return output
    }

    private static func makeSyntheticHaloEmblem(side: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            let inset = rect.insetBy(dx: 3, dy: 3)
            let ring = NSBezierPath(ovalIn: inset)
            ring.lineWidth = 4.0
            NSColor(calibratedRed: 0.32, green: 0.68, blue: 0.98, alpha: 1.0).setStroke()
            ring.stroke()

            let inner = rect.insetBy(dx: side * 0.34, dy: side * 0.34)
            let hub = NSBezierPath(ovalIn: inner)
            NSColor(calibratedRed: 0.95, green: 0.76, blue: 0.28, alpha: 0.95).setFill()
            hub.fill()
            return true
        }
    }

    private static func drawText(_ text: String, at point: NSPoint, font: NSFont, color: NSColor) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
        ]
        (text as NSString).draw(at: point, withAttributes: attrs)
    }

    // MARK: - PNG I/O & Pixel Verification

    private static func writePNG(_ image: CGImage, to url: URL) throws {
        let rep = NSBitmapImageRep(cgImage: image)
        guard let data = rep.representation(using: .png, properties: [:]) else {
            throw VisualHarnessError.pngEncodingFailed
        }
        try data.write(to: url, options: .atomic)
    }

    private static func loadPNG(from url: URL) throws -> CGImage {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil)
        else {
            throw VisualHarnessError.pngReloadFailed(url.path)
        }
        return cg
    }

    private func assertValidImage(_ image: CGImage, label: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertGreaterThan(image.width, 0, "\(label): width must be > 0", file: file, line: line)
        XCTAssertGreaterThan(image.height, 0, "\(label): height must be > 0", file: file, line: line)

        let stats = Self.computePixelStats(image)
        XCTAssertGreaterThan(
            stats.nonTransparentFraction,
            0.50,
            "\(label): image appears mostly transparent (opaque fraction=\(stats.nonTransparentFraction))",
            file: file,
            line: line
        )
        XCTAssertGreaterThan(
            stats.luminanceStdDev,
            6.0,
            "\(label): image lacks pixel variance (stdDev=\(stats.luminanceStdDev)) — possible blank/solid render",
            file: file,
            line: line
        )
    }

    private struct PixelStats {
        let nonTransparentFraction: Double
        let luminanceStdDev: Double
    }

    private static func computePixelStats(_ image: CGImage) -> PixelStats {
        let bytes = extractRGBA(image)
        let pixelCount = bytes.count / 4
        guard pixelCount > 0 else {
            return PixelStats(nonTransparentFraction: 0, luminanceStdDev: 0)
        }

        // Sample strided pixels so even large contact sheets verify in < 5ms.
        let stridePixels = max(1, pixelCount / 16_384)
        var sampled = 0
        var opaqueCount = 0
        var sum = 0.0
        var sumSq = 0.0

        var idx = 0
        while idx < pixelCount {
            let offset = idx * 4
            let r = Double(bytes[offset])
            let g = Double(bytes[offset + 1])
            let b = Double(bytes[offset + 2])
            let a = bytes[offset + 3]
            if a > 10 { opaqueCount += 1 }
            let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
            sum += lum
            sumSq += lum * lum
            sampled += 1
            idx += stridePixels
        }

        let n = Double(max(sampled, 1))
        let mean = sum / n
        let variance = max(0, (sumSq / n) - (mean * mean))
        return PixelStats(
            nonTransparentFraction: Double(opaqueCount) / n,
            luminanceStdDev: sqrt(variance)
        )
    }

    private struct ChipRegionMetrics {
        let chipIndex: Int
        let pixelCount: Int
        let meanRGBDelta: Double
        let p95RGBDelta: Double
    }

    /// Verifies that every Action Arc chip disc (hovered, AX-gated, and idle)
    /// has measurable visual delta against the matching bare wheel without an
    /// arc, catching washed-out or invisible Light-mode Action Arc chips
    /// automatically.
    private func assertActionArcChipRegionContrast(
        arcImage: CGImage,
        bareWheelImage: CGImage,
        minOverallMeanDelta: Double,
        minPerChipMeanDelta: Double,
        minPerChipP95Delta: Double,
        label: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(
            arcImage.width,
            bareWheelImage.width,
            "\(label): arc and baseline widths must match",
            file: file,
            line: line
        )
        XCTAssertEqual(
            arcImage.height,
            bareWheelImage.height,
            "\(label): arc and baseline heights must match",
            file: file,
            line: line
        )

        let metrics = Self.measureActionArcChipRegionDeltas(
            arcImage: arcImage,
            bareWheelImage: bareWheelImage,
            slotIndex: 2,
            sectorCount: 8,
            chipCount: 4
        )
        XCTAssertEqual(metrics.count, 4, "\(label): expected 4 chip regions", file: file, line: line)

        let totalPixels = metrics.reduce(0) { $0 + $1.pixelCount }
        XCTAssertGreaterThan(totalPixels, 0, "\(label): chip regions must cover > 0 pixels", file: file, line: line)

        let overallMean = metrics.reduce(0.0) { $0 + $1.meanRGBDelta * Double($1.pixelCount) }
            / Double(max(totalPixels, 1))

        let summary = metrics.map {
            String(format: "chip%d(mean=%.2f,p95=%.2f)", $0.chipIndex, $0.meanRGBDelta, $0.p95RGBDelta)
        }.joined(separator: ", ")

        XCTAssertGreaterThan(
            overallMean,
            minOverallMeanDelta,
            "\(label): overall Action Arc chip-region delta too low (mean=\(String(format: "%.2f", overallMean)) <= \(minOverallMeanDelta); \(summary))",
            file: file,
            line: line
        )

        for chip in metrics {
            XCTAssertGreaterThan(
                chip.pixelCount,
                200,
                "\(label): chip \(chip.chipIndex) region unexpectedly tiny (\(chip.pixelCount) px)",
                file: file,
                line: line
            )
            XCTAssertGreaterThan(
                chip.meanRGBDelta,
                minPerChipMeanDelta,
                "\(label): chip \(chip.chipIndex) appears washed-out or invisible (meanDelta=\(String(format: "%.2f", chip.meanRGBDelta)) <= \(minPerChipMeanDelta); \(summary))",
                file: file,
                line: line
            )
            XCTAssertGreaterThan(
                chip.p95RGBDelta,
                minPerChipP95Delta,
                "\(label): chip \(chip.chipIndex) lacks crisp rim/glyph contrast (p95Delta=\(String(format: "%.2f", chip.p95RGBDelta)) <= \(minPerChipP95Delta); \(summary))",
                file: file,
                line: line
            )
        }
    }

    private static func measureActionArcChipRegionDeltas(
        arcImage: CGImage,
        bareWheelImage: CGImage,
        slotIndex: Int,
        sectorCount: Int,
        chipCount: Int,
        canvasPoints: CGFloat = VisualContactSheetTests.tileCanvasPoints
    ) -> [ChipRegionMetrics] {
        let w = arcImage.width
        let h = arcImage.height
        guard w == bareWheelImage.width, h == bareWheelImage.height, w > 0, h > 0 else {
            return []
        }

        let arcBytes = extractRGBA(arcImage)
        let bareBytes = extractRGBA(bareWheelImage)
        guard arcBytes.count == bareBytes.count, !arcBytes.isEmpty else {
            return []
        }

        let scaleX = CGFloat(w) / canvasPoints
        let scaleY = CGFloat(h) / canvasPoints
        // Sample the full chip disc plus a 2pt rim margin to capture both
        // glyph interior and rim stroke contrast without bleeding into neighbors.
        let radiusPt = ActionArcGeometry.chipDiameter / 2 + 2
        let radiusPx = radiusPt * ((scaleX + scaleY) / 2)
        let radiusPxSq = radiusPx * radiusPx

        var results: [ChipRegionMetrics] = []
        results.reserveCapacity(chipCount)

        for chipIdx in 0..<chipCount {
            let centerMath = ActionArcGeometry.chipCenter(
                chipIndex: chipIdx,
                slotIndex: slotIndex,
                sectorCount: sectorCount,
                chipCount: chipCount
            )
            // Convert math-convention y-up wheel-centered points to top-left-origin
            // RGBA buffer pixel coordinates.
            let cx = (canvasPoints / 2 + centerMath.x) * scaleX
            let cy = (canvasPoints / 2 - centerMath.y) * scaleY

            let minX = max(0, Int(floor(cx - radiusPx)))
            let maxX = min(w - 1, Int(ceil(cx + radiusPx)))
            let minY = max(0, Int(floor(cy - radiusPx)))
            let maxY = min(h - 1, Int(ceil(cy + radiusPx)))

            var deltas: [Double] = []
            deltas.reserveCapacity((maxX - minX + 1) * (maxY - minY + 1))
            var sumDelta = 0.0

            for py in minY...maxY {
                let dy = CGFloat(py) + 0.5 - cy
                let dySq = dy * dy
                let rowOffset = py * w * 4
                for px in minX...maxX {
                    let dx = CGFloat(px) + 0.5 - cx
                    if dx * dx + dySq > radiusPxSq { continue }

                    let off = rowOffset + px * 4
                    let dr = abs(Int(arcBytes[off]) - Int(bareBytes[off]))
                    let dg = abs(Int(arcBytes[off + 1]) - Int(bareBytes[off + 1]))
                    let db = abs(Int(arcBytes[off + 2]) - Int(bareBytes[off + 2]))
                    let delta = Double(dr + dg + db) / 3.0
                    deltas.append(delta)
                    sumDelta += delta
                }
            }

            let count = deltas.count
            guard count > 0 else {
                results.append(ChipRegionMetrics(
                    chipIndex: chipIdx,
                    pixelCount: 0,
                    meanRGBDelta: 0,
                    p95RGBDelta: 0
                ))
                continue
            }

            deltas.sort()
            let p95Index = min(count - 1, Int(Double(count) * 0.95))
            results.append(ChipRegionMetrics(
                chipIndex: chipIdx,
                pixelCount: count,
                meanRGBDelta: sumDelta / Double(count),
                p95RGBDelta: deltas[p95Index]
            ))
        }

        return results
    }

    private static func meanAbsoluteDifference(_ a: CGImage, _ b: CGImage) -> Double {
        guard a.width == b.width, a.height == b.height else { return 255.0 }
        let bytesA = extractRGBA(a)
        let bytesB = extractRGBA(b)
        guard bytesA.count == bytesB.count, !bytesA.isEmpty else { return 0 }

        let pixelCount = bytesA.count / 4
        let stridePixels = max(1, pixelCount / 16_384)
        var totalDiff = 0.0
        var sampled = 0
        var idx = 0
        while idx < pixelCount {
            let off = idx * 4
            let dr = abs(Int(bytesA[off]) - Int(bytesB[off]))
            let dg = abs(Int(bytesA[off + 1]) - Int(bytesB[off + 1]))
            let db = abs(Int(bytesA[off + 2]) - Int(bytesB[off + 2]))
            totalDiff += Double(dr + dg + db) / 3.0
            sampled += 1
            idx += stridePixels
        }
        return totalDiff / Double(max(sampled, 1))
    }

    private static func extractRGBA(_ image: CGImage) -> [UInt8] {
        let w = image.width
        let h = image.height
        var buffer = [UInt8](repeating: 0, count: w * h * 4)
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: &buffer,
                width: w,
                height: h,
                bitsPerComponent: 8,
                bytesPerRow: w * 4,
                space: cs,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else {
            return []
        }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return buffer
    }

    private enum VisualHarnessError: Error, CustomStringConvertible {
        case bitmapAllocationFailed(String)
        case cgImageExtractionFailed(String)
        case contextCreationFailed
        case pngEncodingFailed
        case pngReloadFailed(String)

        var description: String {
            switch self {
            case .bitmapAllocationFailed(let id): return "Failed to allocate bitmap for \(id)"
            case .cgImageExtractionFailed(let id): return "Failed to extract CGImage for \(id)"
            case .contextCreationFailed: return "Failed to create contact sheet CGContext"
            case .pngEncodingFailed: return "Failed to encode contact sheet PNG"
            case .pngReloadFailed(let path): return "Failed to reload PNG from \(path)"
            }
        }
    }

    // MARK: - SwiftUI Tile Scene & Synthetic Backdrops

    private struct TileSceneView: View {
        let state: HaloState
        let scenario: WheelScenario
        let backdrop: BackdropStyle
        let isDark: Bool
        let canvasSide: CGFloat

        var body: some View {
            ZStack {
                SyntheticBackdropView(style: backdrop)
                if scenario == .constellation {
                    AppConstellationView(nodes: VisualContactSheetTests.makeConstellationNodes())
                        .frame(width: canvasSide - 60, height: canvasSide * 0.62)
                } else {
                    RadialView(state: state, reduceTransparencyOverride: false)
                }
            }
            .frame(width: canvasSide, height: canvasSide)
            .clipped()
            .preferredColorScheme(isDark ? .dark : .light)
            .environment(\.colorScheme, isDark ? .dark : .light)
        }
    }

    /// Realistic, deterministic synthetic desktop wallpapers for testing glass
    /// refraction, rim contrast, and label legibility without capturing any
    /// real desktop or requiring Screen Recording permission.
    private struct SyntheticBackdropView: View {
        let style: BackdropStyle

        var body: some View {
            switch style {
            case .darkDesktop:
                ZStack {
                    LinearGradient(
                        colors: [
                            Color(red: 0.05, green: 0.07, blue: 0.14),
                            Color(red: 0.09, green: 0.11, blue: 0.22),
                            Color(red: 0.04, green: 0.05, blue: 0.10),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    RadialGradient(
                        colors: [
                            Color(red: 0.18, green: 0.34, blue: 0.68).opacity(0.45),
                            .clear,
                        ],
                        center: UnitPoint(x: 0.22, y: 0.25),
                        startRadius: 20,
                        endRadius: 340
                    )
                    RadialGradient(
                        colors: [
                            Color(red: 0.45, green: 0.18, blue: 0.56).opacity(0.35),
                            .clear,
                        ],
                        center: UnitPoint(x: 0.80, y: 0.78),
                        startRadius: 10,
                        endRadius: 300
                    )
                    subtleGridLines(color: .white.opacity(0.04))
                }

            case .lightDesktop:
                ZStack {
                    LinearGradient(
                        colors: [
                            Color(red: 0.84, green: 0.91, blue: 0.99),
                            Color(red: 0.95, green: 0.93, blue: 0.97),
                            Color(red: 0.99, green: 0.92, blue: 0.86),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    RadialGradient(
                        colors: [
                            Color(red: 0.56, green: 0.78, blue: 0.99).opacity(0.45),
                            .clear,
                        ],
                        center: UnitPoint(x: 0.25, y: 0.20),
                        startRadius: 20,
                        endRadius: 340
                    )
                    RadialGradient(
                        colors: [
                            Color(red: 0.99, green: 0.76, blue: 0.62).opacity(0.40),
                            .clear,
                        ],
                        center: UnitPoint(x: 0.78, y: 0.80),
                        startRadius: 10,
                        endRadius: 310
                    )
                    subtleGridLines(color: .black.opacity(0.035))
                }

            case .colorfulWallpaper:
                ZStack {
                    LinearGradient(
                        colors: [
                            Color(red: 0.96, green: 0.24, blue: 0.48),
                            Color(red: 0.48, green: 0.20, blue: 0.92),
                            Color(red: 0.06, green: 0.68, blue: 0.92),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    RadialGradient(
                        colors: [
                            Color(red: 1.0, green: 0.76, blue: 0.14).opacity(0.88),
                            .clear,
                        ],
                        center: UnitPoint(x: 0.82, y: 0.22),
                        startRadius: 10,
                        endRadius: 310
                    )
                    RadialGradient(
                        colors: [
                            Color(red: 0.08, green: 0.92, blue: 0.62).opacity(0.75),
                            .clear,
                        ],
                        center: UnitPoint(x: 0.18, y: 0.84),
                        startRadius: 10,
                        endRadius: 300
                    )
                    // Diagonal specular ribbons to stress-test translucent glass edges.
                    Ellipse()
                        .fill(Color.white.opacity(0.24))
                        .frame(width: 520, height: 130)
                        .rotationEffect(.degrees(-28))
                        .offset(x: -40, y: -120)
                        .blur(radius: 18)
                    Ellipse()
                        .fill(Color(red: 0.08, green: 0.04, blue: 0.24).opacity(0.30))
                        .frame(width: 560, height: 150)
                        .rotationEffect(.degrees(-28))
                        .offset(x: 60, y: 150)
                        .blur(radius: 22)
                }
            }
        }

        private func subtleGridLines(color: Color) -> some View {
            Canvas { context, size in
                var path = Path()
                let step: CGFloat = 44
                var x: CGFloat = step
                while x < size.width {
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: size.height))
                    x += step
                }
                var y: CGFloat = step
                while y < size.height {
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: size.width, y: y))
                    y += step
                }
                context.stroke(path, with: .color(color), lineWidth: 0.75)
            }
        }
    }
}
