import AppKit
import SwiftUI
import HaloCore
import HaloUI

struct StudioInspector: View {
    @ObservedObject var model: StudioModel
    var escapeEnabled: Bool = true
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var forgeHue: Double = 0
    @State private var forgeMood: StudioForgeMood = .vibrant
    /// Tracks the last hex colour forged so switching moods back and forth
    /// reuses the exact pre-quantized `forgeHue` with zero sRGB hue drift.
    @State private var lastForgedColor: String?
    /// Tracks the exact forged theme so mood buttons only highlight while the
    /// live draft still matches the last Theme Forge output.
    @State private var lastForgedTheme: StudioTheme?
    private var theme: StudioTheme { model.theme }

    private var chromePolicy: StudioInspectorChromePolicy {
        StudioInspectorChromePolicy.resolve(
            isDark: colorScheme == .dark,
            highContrast: colorSchemeContrast == .increased,
            reduceTransparency: reduceTransparency
        )
    }

    var body: some View {
        VStack(spacing: 12) {
            presets
            forge
            Divider()
            Picker("Design layer", selection: $model.tab) {
                Text("Wheel").tag(StudioModel.Tab.wheel)
                Text("Petal").tag(StudioModel.Tab.petal)
                Text("Background").tag(StudioModel.Tab.background)
                Text("Widgets").tag(StudioModel.Tab.widgets)
            }.pickerStyle(.segmented).labelsHidden()
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    switch model.tab {
                    case .wheel where model.showHandles && hasContour:
                        StudioHandles(model: model, escapeEnabled: escapeEnabled)
                        contourSliders
                    case .wheel: wheel
                    case .petal: petal
                    case .background: background
                    case .widgets: widgets
                    }
                }.padding(4)
            }
            .id(model.tab)
            .id(model.showHandles)
        }
        .padding(14)
        .settingsCardSurface(cornerRadius: SettingsRadius.outerCard)
        .toggleStyle(.switch)
        .controlSize(.small)
        .compatOnChange(of: model.tab) { _ in
            model.endNonWidgetGesture()
            StudioWindowLifecyclePolicy.dismissSharedColorPanelIfVisible()
        }
        .compatOnChange(of: model.showHandles) { _ in
            model.endNonWidgetGesture()
            StudioWindowLifecyclePolicy.dismissSharedColorPanelIfVisible()
        }
        .compatOnChange(of: model.selectedID) { _ in
            model.endNonWidgetGesture()
            StudioWindowLifecyclePolicy.dismissSharedColorPanelIfVisible()
        }
        .compatOnChange(of: model.profileID) { _ in
            model.endNonWidgetGesture()
            StudioWindowLifecyclePolicy.dismissSharedColorPanelIfVisible()
            forgeHue = 0
            lastForgedColor = nil
            lastForgedTheme = nil
        }
        .compatOnChange(of: model.draft.theme.usesGradientEndColor) { usesGradientEndColor in
            if StudioWindowLifecyclePolicy.shouldDismissColorPanelOnControlVisibilityChange(
                isOwnerTabActive: model.tab == .background,
                isControlVisible: usesGradientEndColor
            ) {
                model.endNonWidgetGesture()
                StudioWindowLifecyclePolicy.dismissSharedColorPanelIfVisible()
            }
        }
        .compatOnChange(of: model.draft.theme.shape != .classic || model.draft.theme.texture != nil) { hasWheelColorPicker in
            if StudioWindowLifecyclePolicy.shouldDismissColorPanelOnControlVisibilityChange(
                isOwnerTabActive: model.tab == .wheel && !model.showHandles,
                isControlVisible: hasWheelColorPicker
            ) {
                model.endNonWidgetGesture()
                StudioWindowLifecyclePolicy.dismissSharedColorPanelIfVisible()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            if note.object is NSColorPanel { model.endNonWidgetGesture() }
        }
        .onDisappear {
            model.endNonWidgetGesture()
            StudioWindowLifecyclePolicy.dismissSharedColorPanelIfVisible()
        }
    }

    private func heading(_ title: LocalizedStringKey, layer: StudioTheme.Layer) -> some View {
        let locked = model.draft.locks.contains(layer)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(HaloFont.sectionTitle)
                Spacer()
                Button { model.toggleLock(layer) } label: {
                    Label(locked ? "Locked" : "Lock", systemImage: locked ? "lock.fill" : "lock.open")
                        .lineLimit(1)
                        .frame(minWidth: 74, alignment: .trailing)
                }
                .buttonStyle(.borderless)
                .disabled(!model.canEditDraft)
                .help("Locks protect layers from Agent edits. You can still adjust them here.")
                .accessibilityValue(locked ? Text("Locked") : Text("Unlocked"))
            }
            if locked {
                Text("Locks protect layers from Agent edits. You can still adjust them here.")
                    .font(HaloFont.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var presets: some View {
        VStack(spacing: 9) {
            HStack {
                Text("Theme presets").font(HaloFont.sectionTitle)
                Spacer()
                Button("Restore built-in appearance") {
                    guard StudioWindowLifecyclePolicy.canMutateInspectorDraft(canEditDraft: model.canEditDraft) else { return }
                    if model.set(StudioTheme()) {
                        lastForgedColor = nil
                        lastForgedTheme = nil
                        model.setShowHandles(false)
                    }
                }
                    .buttonStyle(.link)
                    .font(HaloFont.caption)
                    .disabled(theme == StudioTheme() || !StudioWindowLifecyclePolicy.canMutateInspectorDraft(canEditDraft: model.canEditDraft))
            }
            HStack(spacing: 8) {
                ForEach(StudioPreset.allCases, id: \.self) { preset in
                    let sample = preset.theme
                    tile(preset.name, selected: theme == sample, height: 62, action: {
                        guard StudioWindowLifecyclePolicy.canMutateInspectorDraft(canEditDraft: model.canEditDraft) else { return }
                        if model.set(sample) {
                            lastForgedColor = nil
                            lastForgedTheme = nil
                            model.setShowHandles(false)
                        }
                    }) {
                        ZStack {
                            StudioBackground(artwork: StudioArtwork(theme: sample), opacityOverride: 1.0)
                            miniature(sample, tint: Color(studioHex: sample.color))
                                .frame(width: 46, height: 46)
                                .shadow(color: .black.opacity(0.28), radius: 3, y: 2)
                        }
                    }
                }
            }
        }
    }

    private var forge: some View {
        VStack(spacing: 7) {
            HStack(spacing: 6) {
                Text("Theme Forge").font(HaloFont.sectionTitle)
                Spacer(minLength: 4)
                Button { forgeNextHue() } label: {
                    Label("Forge random hue", systemImage: "die.face.5")
                        .lineLimit(1)
                }
                .buttonStyle(.link)
                .font(HaloFont.caption)
                .help("Forge a fresh OKLCH theme in the current shape. Undo with ⌘Z.")
            }
            HStack(spacing: 8) {
                ForEach(StudioForgePreset.allCases) { preset in
                    forgeSwatch(preset)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 4) {
                let isDark = colorScheme == .dark
                let isIncreasedContrast = colorSchemeContrast == .increased
                let moodChrome = chromePolicy.moodPill
                let pillShape = RoundedRectangle(cornerRadius: SettingsRadius.badge, style: .continuous)
                let unselectedBorder: Color = (moodChrome.usesOpaqueBase || isIncreasedContrast)
                    ? (isDark ? Color.white : Color.black).opacity(moodChrome.unselectedBorderOpacity)
                    : SettingsLayout.groupStroke
                ForEach(StudioForgeMood.allCases, id: \.self) { mood in
                    let isActive = forgeMood == mood && model.theme == lastForgedTheme
                    Button {
                        reharmonize(for: mood)
                    } label: {
                        Text(mood.name)
                            .font(HaloFont.captionMedium)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                            .background {
                                if moodChrome.usesOpaqueBase {
                                    ZStack {
                                        pillShape
                                            .fill(Color(.sRGB, white: moodChrome.opaqueBaseWhite, opacity: 1.0))
                                            .allowsHitTesting(false)
                                        pillShape
                                            .fill(
                                                isActive
                                                    ? Color.accentColor.opacity(moodChrome.selectedFillOpacity)
                                                    : Color.primary.opacity(moodChrome.unselectedFillOverlayOpacity)
                                            )
                                            .allowsHitTesting(false)
                                    }
                                } else {
                                    pillShape.fill(
                                        isActive
                                            ? Color.accentColor.opacity(moodChrome.selectedFillOpacity)
                                            : SettingsLayout.controlFill
                                    )
                                }
                            }
                            .overlay(
                                pillShape
                                    .strokeBorder(
                                        isActive
                                            ? Color.accentColor.opacity(moodChrome.selectedBorderOpacity)
                                            : unselectedBorder,
                                        lineWidth: isActive ? moodChrome.selectedBorderWidth : moodChrome.unselectedBorderWidth
                                    )
                                    .allowsHitTesting(false)
                            )
                            .contentShape(pillShape)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isActive ? .isSelected : [])
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text("Mood"))
        }
    }

    private func forgeSwatch(_ preset: StudioForgePreset) -> some View {
        let sample = StudioThemeForge.theme(for: preset)
        let selected = theme == sample
        let badge = RoundedRectangle(cornerRadius: SettingsRadius.badge, style: .continuous)
        let isDark = colorScheme == .dark
        let isIncreasedContrast = colorSchemeContrast == .increased
        let moodChrome = chromePolicy.moodPill
        let borderColor: Color = (moodChrome.usesOpaqueBase || isIncreasedContrast)
            ? (isDark ? Color.white : Color.black).opacity(moodChrome.swatchBorderOpacity)
            : Color.white.opacity(moodChrome.swatchBorderOpacity)
        return Button {
            guard StudioWindowLifecyclePolicy.canMutateInspectorDraft(canEditDraft: model.canEditDraft) else { return }
            if model.set(sample) {
                lastForgedColor = nil
                lastForgedTheme = nil
                model.setShowHandles(false)
            }
        } label: {
            ZStack {
                if moodChrome.swatchUsesOpaqueBase {
                    badge
                        .fill(Color(.sRGB, white: moodChrome.opaqueBaseWhite, opacity: 1.0))
                        .allowsHitTesting(false)
                }
                badge
                    .fill(LinearGradient(
                        colors: [Color(studioHex: sample.color), Color(studioHex: sample.backgroundColor)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ))
            }
            .frame(width: 26, height: 26)
            .overlay(
                badge
                    .strokeBorder(borderColor, lineWidth: moodChrome.swatchBorderWidth)
                    .allowsHitTesting(false)
            )
            .overlay {
                if selected {
                    badge
                        .strokeBorder(Color.accentColor, lineWidth: 2)
                        .padding(-2.5)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(badge)
        }
        .buttonStyle(.plain)
        .help(Text(preset.name))
        .accessibilityLabel(Text(preset.name))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// Steps the forge hue by the golden angle so consecutive clicks spread
    /// around the colour wheel while keeping the selected mood and current
    /// wheel shape (upgrading `.classic` to `.glass` because `.classic`
    /// ignores `theme.color`) and preserving contour, petals, and widgets.
    /// Routed through `model.edit` so any active widget drag settles before
    /// reading the base theme and ⌘Z undoes it cleanly.
    private func forgeNextHue() {
        guard StudioWindowLifecyclePolicy.canMutateInspectorDraft(canEditDraft: model.canEditDraft) else { return }
        let nextHue = StudioThemeForge.normalizedHue(forgeHue + StudioThemeForge.goldenAngle)
        let mood = forgeMood
        var forgedOutput: StudioTheme?
        let accepted = model.edit { base in
            var preserved = base
            if preserved.shape == .classic { preserved.shape = .glass }
            let forged = StudioThemeForge.forge(hueDegrees: nextHue, mood: mood, preserving: preserved)
            forgedOutput = forged
            base = forged
        }
        if accepted, let forgedOutput, model.theme == forgedOutput {
            forgeHue = nextHue
            lastForgedColor = forgedOutput.color
            lastForgedTheme = forgedOutput
        }
    }

    /// Re-harmonizes the current wheel colour's OKLCH hue into `mood`. Reuses
    /// the exact `forgeHue` while stepping across moods (zero sRGB drift), and
    /// extracts the hue from `theme.color` whenever the user changed colours.
    private func reharmonize(for mood: StudioForgeMood) {
        guard StudioWindowLifecyclePolicy.canMutateInspectorDraft(canEditDraft: model.canEditDraft) else { return }
        let hue: Double
        if theme.color == lastForgedColor {
            hue = forgeHue
        } else {
            hue = StudioThemeForge.hueDegrees(fromHex: theme.color) ?? forgeHue
        }
        var forgedOutput: StudioTheme?
        let accepted = model.edit { base in
            var preserved = base
            if preserved.shape == .classic { preserved.shape = .glass }
            let forged = StudioThemeForge.forge(hueDegrees: hue, mood: mood, preserving: preserved)
            forgedOutput = forged
            base = forged
        }
        if accepted, let forgedOutput, model.theme == forgedOutput {
            forgeHue = hue
            forgeMood = mood
            lastForgedColor = forgedOutput.color
            lastForgedTheme = forgedOutput
        }
    }

    @ViewBuilder private var wheel: some View {
        heading("Wheel shape", layer: .wheel)
        HStack(spacing: 6) {
            ForEach(StudioTheme.Shape.allCases, id: \.self) { shape in
                tile(shape.name, selected: theme.shape == shape, height: 42, action: { model.edit { $0.shape = shape } }) {
                    thumbnail(shape)
                }
            }
        }
        if model.hasNoApps {
            Text("Pin apps or use more apps to fill the wheel.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if theme.shape != .classic || theme.texture != nil {
            colorPicker("Wheel color", hex: model.binding(\.color, gesture: "color-wheel"))
            slider("Opacity", \.opacity, 0.15...1)
        }
        if hasContour {
            contourSliders
        }
        HStack(spacing: 8) {
            if hasContour {
                Button { model.setShowHandles(true) } label: {
                    Label("Edit contour…", systemImage: "point.topleft.down.curvedto.point.bottomright.up")
                }
                .compatGlassButtonStyle()
                .disabled(!StudioWindowLifecyclePolicy.canEnterContourHandles(
                    canEditDraft: model.canEditDraft,
                    hasContour: hasContour
                ))
            }
            Button("Import texture…") { model.importFile(.texture) }
                .compatGlassButtonStyle()
                .disabled(!model.canImport)
            if theme.texture != nil {
                Button { model.edit { $0.texture = nil } } label: {
                    Label("Remove texture", systemImage: "trash").labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .help("Remove texture")
            }
        }
        .compatGlassEffectContainer(spacing: 8)
        Toggle("Selection ripple", isOn: model.binding(\.ripple))
    }

    private var hasContour: Bool { theme.shape == .leaf || theme.shape == .petal }

    @ViewBuilder private var contourSliders: some View {
        slider("Curvature", \.curve)
        slider("Shoulder", \.shoulder)
    }

    private var addImageSymbolName: String {
        if #available(macOS 14.0, *) { return "photo.badge.plus" }
        return "photo"
    }

    private var backdropBlurSymbolName: String {
        if #available(macOS 14.0, *) { return "drop.halffull" }
        return "drop"
    }

    @ViewBuilder private var background: some View {
        heading("Backdrop", layer: .background)
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 10) {
            ForEach(StudioTheme.Backdrop.allCases, id: \.self) { style in
                if style == .image && theme.picture == nil {
                    tile("Import", selected: false, height: 48, action: { model.importFile(.picture) }) {
                        Image(systemName: addImageSymbolName).font(.title2)
                    }
                    .disabled(!model.canImport)
                    .help("Import background…")
                    .accessibilityLabel(Text("Import background…"))
                } else {
                    tile(style.name, selected: theme.backdrop == style, height: 48, action: { model.edit { $0.backdrop = style } }) {
                        backdropThumbnail(style)
                    }
                }
            }
        }
        if theme.usesGradientEndColor {
            colorPicker("Gradient start", hex: model.binding(\.backgroundColor, gesture: "color-background"))
            colorPicker("Gradient end", hex: model.binding(\.color, gesture: "color-wheel"))
        }
        if theme.backdrop != .transparent {
            BackdropOpacitySlider(prefs: model.prefs, isEnabled: model.canEditDraft)
            slider("Dimming", \.dim, 0...0.85)
        }
        if theme.backdrop == .image {
            slider("Crop horizontally", \.cropX)
            slider("Crop vertically", \.cropY)
        }
        if theme.picture != nil {
            HStack(spacing: 8) {
                Button("Import background…") { model.importFile(.picture) }
                    .compatGlassButtonStyle()
                    .disabled(!model.canImport)
                Button("Remove") {
                    model.edit {
                        $0.picture = nil
                        if $0.backdrop == .image { $0.backdrop = .transparent }
                    }
                }
                .compatGlassButtonStyle()
            }
            .compatGlassEffectContainer(spacing: 8)
        }
    }

    private func tile<Content: View>(_ title: LocalizedStringKey, selected: Bool, height: CGFloat,
                                     action: @escaping () -> Void, @ViewBuilder content: () -> Content) -> some View {
        let border = RoundedRectangle(cornerRadius: SettingsRadius.control, style: .continuous)
        let isDark = colorScheme == .dark
        let isIncreasedContrast = colorSchemeContrast == .increased
        let tileChrome = chromePolicy.selectorTile
        let unselectedStroke: Color = (tileChrome.usesOpaqueBase || isIncreasedContrast)
            ? (isDark ? Color.white : Color.black).opacity(tileChrome.unselectedBorderOpacity)
            : SettingsLayout.groupStroke
        let preview = content()
        return Button(action: action) {
            VStack(spacing: 5) {
                preview
                    .frame(maxWidth: .infinity)
                    .frame(height: height)
                    .background {
                        if tileChrome.usesOpaqueBase {
                            Color(.sRGB, white: tileChrome.opaqueBaseWhite, opacity: 1.0)
                                .allowsHitTesting(false)
                        } else {
                            Color.black.opacity(tileChrome.backgroundFillOpacity)
                        }
                    }
                    .clipShape(border)
                    .overlay(
                        border
                            .strokeBorder(
                                selected ? Color.accentColor.opacity(tileChrome.selectedBorderOpacity) : unselectedStroke,
                                lineWidth: selected ? tileChrome.selectedBorderWidth : tileChrome.unselectedBorderWidth
                            )
                            .allowsHitTesting(false)
                    )
                Text(title)
                    .font(selected ? HaloFont.microSemibold : HaloFont.micro)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private func backdropThumbnail(_ style: StudioTheme.Backdrop) -> some View {
        let tileChrome = chromePolicy.selectorTile
        switch style {
        case .transparent:
            Image(systemName: "square.dashed").font(.title2)
        case .dim:
            let preview = StudioInspectorChromePolicy.dimBackdropPreview(
                dim: theme.dim,
                isDark: colorScheme == .dark,
                highContrast: colorSchemeContrast == .increased,
                reduceTransparency: reduceTransparency
            )
            (preview.usesOpaquePlate
                ? Color(.sRGB, white: preview.plateWhite, opacity: 1.0)
                : Color.black.opacity(preview.scrimOpacity))
                .overlay { Image(systemName: "moon.fill").foregroundStyle(.white) }
        case .blur:
            Image(systemName: backdropBlurSymbolName).font(.title2)
        case .image where model.artwork.image == nil:
            ZStack {
                if tileChrome.usesOpaqueBase {
                    Color(.sRGB, white: tileChrome.missingImageBaseWhite, opacity: 1.0)
                } else {
                    Color.secondary.opacity(tileChrome.missingImageFillOpacity)
                }
                Image(systemName: "photo")
                    .font(.title2)
                    .foregroundStyle(.secondary)
            }
        default:
            StudioBackground(artwork: backdropArtwork(style), opacityOverride: 1.0)
        }
    }

    private func backdropArtwork(_ style: StudioTheme.Backdrop) -> StudioArtwork {
        var sample = model.artwork
        sample.theme.backdrop = style
        return sample
    }

    private func thumbnail(_ shape: StudioTheme.Shape) -> some View {
        var sample = theme
        sample.shape = shape
        let tint: Color = switch shape {
        case .leaf: .green
        case .petal: .pink
        case .glass: .cyan
        case .bubble: .blue
        case .classic: .gray
        }
        return miniature(sample, tint: tint).frame(width: 32, height: 32)
    }

    private func miniature(_ sample: StudioTheme, tint: Color) -> some View {
        ZStack {
            ForEach(0..<8, id: \.self) { index in
                let path = StudioSector(index: index, count: 8, theme: sample)
                path.fill(tint.gradient).overlay(path.stroke(.white.opacity(0.4), lineWidth: 0.5))
            }
        }
    }

    @ViewBuilder private var petal: some View {
        heading("Petal", layer: .wheel)
        if model.hasNoApps {
            Text("Pin apps or use more apps to fill the wheel.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            StudioPetalDoneButton(model: model, escapeEnabled: escapeEnabled)
        } else {
            petalAppSelector
            if let id = model.selectedID {
                let hex = Binding<String>(
                    get: { model.theme.petal(for: id)?.color ?? model.theme.color },
                    set: { selected in
                        let current = model.theme.petal(for: id)?.color ?? model.theme.color
                        guard selected.caseInsensitiveCompare(current) != .orderedSame else { return }
                        model.edit(gesture: "color-petal-\(id)") { $0[petal: id].color = selected }
                    }
                )
                colorPicker("Petal color", hex: hex)
                if theme.shape != .classic {
                    slider("Rim length", \.[petal: id].length, 0.84...1.02, gestureID: "slider-petal-\(id)-length")
                }
                slider("Icon size", \.[petal: id].iconScale, 0.74...1.10, gestureID: "slider-petal-\(id)-iconScale")
                VStack(alignment: .leading, spacing: 5) {
                    Text("Icon mount")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("Icon mount", selection: model.binding(\.[petal: id].mount)) {
                        Text("None").tag(StudioTheme.Mount.none)
                        Text("Dewdrop").tag(StudioTheme.Mount.drop)
                        Text("Frosted tile").tag(StudioTheme.Mount.tile)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                HStack {
                    Button("Reset this petal") { model.edit { $0.setPetal(nil, for: id) } }
                        .compatGlassButtonStyle()
                        .disabled(!theme.hasCustomPetal(for: id))
                    Spacer()
                    StudioPetalDoneButton(model: model, escapeEnabled: escapeEnabled)
                }
                Text("Choose an app on the wheel. This style follows the app in this profile.")
                    .font(HaloFont.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var petalAppSelector: some View {
        let selection = Binding<String>(
            get: { model.selectedID ?? "" },
            set: { model.selectPetal($0) }
        )
        let apps = model.profileUniqueApps
        let canStep = apps.count > 1
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Picker("App", selection: selection) {
                    ForEach(apps, id: \.bundleID) { app in
                        Text(app.name).tag(app.bundleID)
                    }
                }
                .pickerStyle(.menu)
                .frame(maxWidth: .infinity, alignment: .leading)
                .disabled(!model.canEditDraft)
                .help("Choose the app whose petal you want to style")
                ControlGroup {
                    Button { model.stepPetal(forward: false) } label: {
                        Image(systemName: "chevron.left")
                    }
                    .help(canStep ? Text("Previous app (⌘[)") : Text("Only one app in this profile"))
                    .accessibilityLabel(Text("Previous app"))
                    Button { model.stepPetal(forward: true) } label: {
                        Image(systemName: "chevron.right")
                    }
                    .help(canStep ? Text("Next app (⌘])") : Text("Only one app in this profile"))
                    .accessibilityLabel(Text("Next app"))
                }
                .fixedSize()
                .disabled(!canStep || !model.canEditDraft)
            }
            if !model.selectedPetalIsVisible {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Label("This app is outside the preview.", systemImage: "eye.slash")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button("Show all slots") { model.resizePreview(0) }
                        .buttonStyle(.link)
                        .font(.caption)
                        .help("Show every app slot in the preview")
                }
                .accessibilityElement(children: .contain)
            }
        }
    }

    @ViewBuilder private var widgets: some View {
        heading("Widgets", layer: .widgets)
        Toggle("Clock", isOn: model.binding(\.clock.visible))
        if theme.clock.visible { slider("Clock size", \.clock.scale, 0.6...1.6) }
        Toggle("Agent status", isOn: model.binding(\.agents.visible))
        if theme.agents.visible {
            slider("Widget size", \.agents.scale, 0.6...1.6)
            Toggle(isOn: model.binding(\.waitingOnly)) {
                Text("Only when a draft needs review")
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        Text("Drag widgets or use arrow keys to move them. Pause at the wheel center to see them when using Halo.")
            .font(HaloFont.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        Text("Agent status shows generation tasks started in Halo Studio.")
            .font(HaloFont.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        Button("Reset positions") {
            let defaults = StudioTheme()
            model.edit {
                $0.clock.x = defaults.clock.x
                $0.clock.y = defaults.clock.y
                $0.agents.x = defaults.agents.x
                $0.agents.y = defaults.agents.y
            }
        }
        .compatGlassButtonStyle()
        .disabled(widgetsAtDefaultPositions)
    }

    private var widgetsAtDefaultPositions: Bool {
        let defaults = StudioTheme()
        let epsilon = 1e-5
        return abs(theme.clock.x - defaults.clock.x) <= epsilon
            && abs(theme.clock.y - defaults.clock.y) <= epsilon
            && abs(theme.agents.x - defaults.agents.x) <= epsilon
            && abs(theme.agents.y - defaults.agents.y) <= epsilon
    }

    /// Two-row compact slider prevents label truncation in both English and Chinese
    /// while giving the slider full inspector width for fine adjustment.
    private func slider(_ label: LocalizedStringKey, _ key: WritableKeyPath<StudioTheme, Double>,
                        _ range: ClosedRange<Double> = 0...1,
                        gestureID: String? = nil) -> some View {
        let value = model.binding(key, gesture: gestureID ?? "slider-\(String(describing: key))")
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(label)
                    .lineLimit(1)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Text(value.wrappedValue, format: .percent.precision(.fractionLength(0)))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: range, onEditingChanged: { if !$0 { model.endNonWidgetGesture() } })
                .accessibilityLabel(Text(label))
                .accessibilityValue(Text(value.wrappedValue, format: .percent.precision(.fractionLength(0))))
        }
    }

    private func colorPicker(_ label: LocalizedStringKey, hex: Binding<String>) -> some View {
        ColorPicker(label, selection: Binding(get: { Color(studioHex: hex.wrappedValue) }, set: { color in
            guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return }
            let bytes = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent].map { channel -> Int in
                let finite = channel.isFinite ? channel : 0
                return Int((max(0, min(1, finite)) * 255).rounded())
            }
            let nextHex = String(format: "#%02X%02X%02X", bytes[0], bytes[1], bytes[2])
            guard nextHex.caseInsensitiveCompare(hex.wrappedValue) != .orderedSame else { return }
            hex.wrappedValue = nextHex
        }), supportsOpacity: false)
    }
}

private struct BackdropOpacitySlider: View {
    @ObservedObject var prefs: AppPreferences
    var isEnabled: Bool = true

    private var guardedOpacity: Binding<Double> {
        Binding(
            get: { prefs.backdropOpacity },
            set: { newValue in
                guard isEnabled, NSApp?.modalWindow == nil else { return }
                prefs.backdropOpacity = newValue
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text("Backdrop opacity")
                    .lineLimit(1)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Text(prefs.backdropOpacity, format: .percent.precision(.fractionLength(0)))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Slider(value: guardedOpacity, in: AppPreferences.backdropOpacityRange, step: 0.05)
                .disabled(!isEnabled)
                .accessibilityLabel(Text("Backdrop opacity"))
                .accessibilityValue(Text(prefs.backdropOpacity, format: .percent.precision(.fractionLength(0))))
        }
    }
}

struct StudioPetalDoneButton: View {
    @ObservedObject var model: StudioModel
    var escapeEnabled: Bool = true

    var body: some View {
        Button("Done", action: model.finishPetalEditing)
            .compatGlassButtonStyle()
            .disabled(!model.canEditDraft)
            .keyboardShortcut(escapeEnabled && !model.generating && model.canEditDraft ? .cancelAction : nil)
    }
}

private extension StudioTheme {
    subscript(petal id: String) -> Petal {
        get { petal(for: id) ?? Petal() }
        set { setPetal(newValue, for: id) }
    }
}

private extension StudioPreset {
    var name: LocalizedStringKey {
        switch self {
        case .pond: "Pond"
        case .spring: "Spring"
        case .night: "Starry sky"
        }
    }
}

private extension StudioForgeMood {
    var name: LocalizedStringKey {
        switch self {
        case .vibrant: "Vibrant"
        case .calm: "Calm"
        case .midnight: "Midnight"
        }
    }
}

private extension StudioForgePreset {
    var name: LocalizedStringKey {
        switch self {
        case .vaporwave: "Vaporwave"
        case .solarizedDusk: "Solarized Dusk"
        case .terminalGreen: "Terminal Green"
        case .glassCandy: "Glass Candy"
        case .warmAmber: "Warm Amber"
        }
    }
}

private extension StudioTheme.Shape {
    var name: LocalizedStringKey {
        switch self {
        case .classic: "Classic"
        case .leaf: "Leaf"
        case .petal: "Petals"
        case .glass: "Glass"
        case .bubble: "Bubbles"
        }
    }
}

private extension StudioTheme.Backdrop {
    var name: LocalizedStringKey {
        switch self {
        case .transparent: "Transparent"
        case .dim: "Dim"
        case .blur: "Blur"
        case .gradient: "Gradient"
        case .pond: "Pond"
        case .dawn: "Dawn"
        case .night: "Starry sky"
        case .image: "Image"
        }
    }
}
