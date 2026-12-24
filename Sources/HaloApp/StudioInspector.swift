import SwiftUI
import HaloCore
import HaloUI

struct StudioInspector: View {
    @ObservedObject var model: StudioModel
    private var theme: StudioTheme { model.theme }

    var body: some View {
        VStack(spacing: 12) {
            Picker("Design layer", selection: $model.tab) {
                Text("Appearance").tag(StudioModel.Tab.appearance)
                Text("Petal").tag(StudioModel.Tab.petal)
                Text("Widgets").tag(StudioModel.Tab.widgets)
            }.pickerStyle(.segmented).labelsHidden()
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    switch model.tab {
                    case .appearance: appearance
                    case .petal: petal
                    case .widgets: widgets
                    }
                    Divider()
                    Text("Locks protect layers from Agent edits. You can still adjust them here.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }.padding(4)
            }
            .id(model.tab)
        }
        .padding(14)
        .background(
            .regularMaterial,
            in: RoundedRectangle(cornerRadius: SettingsRadius.outerCard, style: .continuous)
        )
        .toggleStyle(.switch)
        .controlSize(.small)
    }

    private func heading(_ layer: StudioTheme.Layer) -> some View {
        let locked = model.draft.locks.contains(layer)
        return HStack {
            Text(layer.title).font(.headline)
            Spacer()
            Button { model.toggleLock(layer) } label: {
                Label(locked ? "Locked" : "Lock", systemImage: locked ? "lock.fill" : "lock.open")
                    .lineLimit(1)
                    .frame(minWidth: 74, alignment: .leading)
            }
            .buttonStyle(.borderless)
            .accessibilityValue(locked ? Text("Locked") : Text("Unlocked"))
        }
    }

    @ViewBuilder private var appearance: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Try a style").font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                Button("Pond") { model.tryStyle(.pond) }.frame(maxWidth: .infinity)
                Button("Spring") { model.tryStyle(.dawn) }.frame(maxWidth: .infinity)
                Button("Starry sky") { model.tryStyle(.night) }.frame(maxWidth: .infinity)
            }
        }
        Divider()
        heading(.wheel)
        HStack(spacing: 6) {
            ForEach(StudioTheme.Shape.allCases, id: \.self) { shape in
                Button { model.edit { $0.shape = shape } } label: {
                    VStack(spacing: 5) {
                        thumbnail(shape)
                            .frame(height: 40)
                            .frame(maxWidth: .infinity)
                            // Concentric inner control radius inside the 16pt inspector container.
                            .background(
                                .black.opacity(0.14),
                                in: RoundedRectangle(cornerRadius: SettingsRadius.control, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: SettingsRadius.control, style: .continuous)
                                    .strokeBorder(theme.shape == shape ? Color.accentColor : Color.clear, lineWidth: 2)
                            )
                        Text(shape.name)
                            .font(.caption)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(theme.shape == shape ? .isSelected : [])
            }
        }
        Picker("Preview slots", selection: Binding(get: { model.previewCount }, set: { model.resizePreview($0) })) {
            Text("Actual").tag(0)
            ForEach([4, 6, 8, 10, 12], id: \.self) { Text(String($0)).tag($0) }
        }.pickerStyle(.menu)
        if model.hasNoApps {
            Text("Pin apps or use more apps to fill the wheel.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if theme.shape != .classic || theme.texture != nil {
            colorPicker("Wheel color", hex: model.binding(\.color))
            slider("Opacity", \.opacity, 0.15...1)
        }
        if theme.shape == .leaf || theme.shape == .petal {
            slider("Curvature", \.curve)
            slider("Shoulder", \.shoulder)
            Button { model.showHandles.toggle() } label: {
                Label("Edit contour…", systemImage: "point.topleft.down.curvedto.point.bottomright.up")
            }
        }
        HStack {
            Button("Import texture…") { model.importFile(.texture) }
            if theme.texture != nil { Button("Remove") { model.edit { $0.texture = nil } } }
        }
        Toggle("Selection ripple", isOn: model.binding(\.ripple))
        Divider()
        heading(.background)
        Picker("Backdrop", selection: model.binding(\.backdrop)) {
            ForEach(StudioTheme.Backdrop.allCases, id: \.self) { style in
                if style != .image || theme.picture != nil { Text(style.name).tag(style) }
            }
        }.pickerStyle(.menu)
        if theme.backdrop == .gradient { colorPicker("Gradient start", hex: model.binding(\.backgroundColor)) }
        if theme.backdrop != .transparent { slider("Dimming", \.dim, 0...0.85) }
        if theme.backdrop == .image {
            slider("Crop horizontally", \.cropX)
            slider("Crop vertically", \.cropY)
        }
        HStack {
            Button("Import background…") { model.importFile(.picture) }
            if theme.picture != nil {
                Button("Remove") {
                    model.edit {
                        $0.picture = nil
                        if $0.backdrop == .image { $0.backdrop = .transparent }
                    }
                }
            }
        }
        Button("Restore built-in appearance") { model.set(StudioTheme()) }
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
        return ZStack {
            ForEach(0..<8, id: \.self) { index in
                let path = StudioSector(index: index, count: 8, theme: sample)
                path.fill(tint.gradient).overlay(path.stroke(.white.opacity(0.4), lineWidth: 0.5))
            }
        }.frame(width: 32, height: 32)
    }

    @ViewBuilder private var petal: some View {
        heading(.wheel)
        if model.hasNoApps {
            Text("Pin apps or use more apps to fill the wheel.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            let selection = Binding<String>(
                get: { model.selectedID ?? "" },
                set: { model.selectedAppID = $0 }
            )
            Picker("App", selection: selection) {
                ForEach(model.profileUniqueApps, id: \.bundleID) { app in
                    Text(app.name).tag(app.bundleID)
                }
            }.pickerStyle(.menu)
            if let id = model.selectedID {
                let hex = Binding<String>(
                    get: { model.theme.petals[id]?.color ?? model.theme.color },
                    set: { selected in
                        let current = model.theme.petals[id]?.color ?? model.theme.color
                        guard selected.caseInsensitiveCompare(current) != .orderedSame else { return }
                        model.edit { $0.petals[id, default: .init()].color = selected }
                    }
                )
                colorPicker("Petal color", hex: hex)
                if theme.shape != .classic {
                    slider("Rim length", \.[petal: id].length, 0.84...1.02)
                }
                slider("Icon size", \.[petal: id].iconScale, 0.74...1.10)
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
                Button("Reset this petal") { model.edit { $0.petals[id] = nil } }
                Text("Choose an app on the wheel. This style follows the app in this profile.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private var widgets: some View {
        heading(.widgets)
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
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        Text("Agent status shows generation tasks started in Halo Studio.")
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        Button("Reset positions") {
            model.edit {
                $0.clock.x = 0.04
                $0.clock.y = 0.06
                $0.agents.x = 0.96
                $0.agents.y = 0.06
            }
        }
    }

    /// Two-row compact slider prevents label truncation in both English and Chinese
    /// while giving the slider full inspector width for fine adjustment.
    private func slider(_ label: LocalizedStringKey, _ key: WritableKeyPath<StudioTheme, Double>,
                        _ range: ClosedRange<Double> = 0...1) -> some View {
        let value = model.binding(key, gesture: "slider")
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
            Slider(value: value, in: range, onEditingChanged: { if !$0 { model.endGesture() } })
                .accessibilityLabel(Text(label))
        }
    }

    private func colorPicker(_ label: LocalizedStringKey, hex: Binding<String>) -> some View {
        ColorPicker(label, selection: Binding(get: { Color(studioHex: hex.wrappedValue) }, set: { color in
            guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return }
            let bytes = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent].map { Int((max(0, min(1, $0)) * 255).rounded()) }
            let nextHex = String(format: "#%02X%02X%02X", bytes[0], bytes[1], bytes[2])
            guard nextHex.caseInsensitiveCompare(hex.wrappedValue) != .orderedSame else { return }
            hex.wrappedValue = nextHex
        }), supportsOpacity: false)
    }
}

private extension StudioTheme {
    subscript(petal id: String) -> Petal {
        get { petals[id] ?? Petal() }
        set { petals[id] = newValue }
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
