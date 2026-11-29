import SwiftUI
import SceneKit

// MARK: - SceneKit bridge

struct ViewerSceneView: NSViewRepresentable {
    let model: ViewerModel

    func makeNSView(context: Context) -> SCNView {
        let v = SCNView(frame: .zero, options: nil)
        v.antialiasingMode = .multisampling4X
        v.allowsCameraControl = true
        v.autoenablesDefaultLighting = false
        v.isPlaying = true
        v.loops = true
        v.preferredFramesPerSecond = 120
        v.backgroundColor = .black
        model.attach(v)
        return v
    }

    func updateNSView(_ nsView: SCNView, context: Context) {}
}

// MARK: - Root

struct ContentView: View {
    @EnvironmentObject private var model: ViewerModel
    @State private var isDropTargeted = false

    var body: some View {
        ZStack {
            ViewerSceneView(model: model)
                .ignoresSafeArea()

            HStack(alignment: .top, spacing: 0) {
                ZStack {
                    centerOverlay
                    VStack(spacing: 0) {
                        HStack(alignment: .top) {
                            if model.phase == .loaded && model.showInfo {
                                InfoCard()
                                    .transition(.move(edge: .leading).combined(with: .opacity))
                            }
                            Spacer(minLength: 0)
                        }
                        Spacer(minLength: 0)
                        if model.phase == .loaded {
                            ViewerControlBar()
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                    .padding(16)
                }
                if model.showInspector {
                    InspectorPanel()
                        .frame(width: 304)
                        .padding(.vertical, 12)
                        .padding(.trailing, 12)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }

            if isDropTargeted {
                DropHighlight()
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
        .animation(.spring(response: 0.42, dampingFraction: 0.82), value: model.showInspector)
        .animation(.spring(response: 0.42, dampingFraction: 0.82), value: model.showInfo)
        .animation(.spring(response: 0.42, dampingFraction: 0.82), value: model.phase)
        .animation(.easeOut(duration: 0.15), value: isDropTargeted)
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first(where: ModelFormat.isSupported) ?? urls.first else { return false }
            model.open(url)
            return true
        } isTargeted: { isDropTargeted = $0 }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button { model.presentOpenPanel() } label: {
                    Label("Öffnen", systemImage: "folder")
                }
                .help("Modell öffnen (⌘O)")
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button { model.saveSnapshot() } label: {
                    Label("Schnappschuss", systemImage: "camera")
                }
                .help("Schnappschuss sichern (⇧⌘S)")
                Button { model.showInfo.toggle() } label: {
                    Label("Info", systemImage: "info.circle")
                }
                .help("Modellinfo ein-/ausblenden")
                .disabled(model.phase != .loaded)
                Button { model.showInspector.toggle() } label: {
                    Label("Inspektor", systemImage: "slider.horizontal.3")
                }
                .help("Licht & Darstellung (⌥⌘I)")
            }
        }
        .navigationTitle(model.windowTitle)
        .navigationSubtitle(model.windowSubtitle)
        .frame(minWidth: 920, minHeight: 600)
    }

    @ViewBuilder private var centerOverlay: some View {
        switch model.phase {
        case .empty:
            WelcomeCard()
                .transition(.scale(scale: 0.96).combined(with: .opacity))
        case .loading(let name):
            LoadingCapsule(name: name)
                .transition(.scale(scale: 0.9).combined(with: .opacity))
        case .failed(let message):
            ErrorCard(message: message)
                .transition(.scale(scale: 0.96).combined(with: .opacity))
        case .loaded:
            EmptyView()
        }
    }
}

// MARK: - Overlays

struct WelcomeCard: View {
    @EnvironmentObject private var model: ViewerModel

    var body: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle()
                    .fill(LinearGradient(colors: [.indigo.opacity(0.55), .cyan.opacity(0.45)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 82, height: 82)
                Image(systemName: "cube.transparent")
                    .font(.system(size: 38, weight: .light))
                    .foregroundStyle(.white)
            }
            .glassEffect(.clear, in: .circle)

            VStack(spacing: 6) {
                Text("Lumen")
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                Text("3D-Modelle ansehen und ins richtige Licht rücken.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Button { model.presentOpenPanel() } label: {
                Label("Modell öffnen …", systemImage: "folder")
                    .padding(.horizontal, 10)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.extraLarge)
            .keyboardShortcut(.defaultAction)

            Text("oder Datei einfach in das Fenster ziehen")
                .font(.footnote)
                .foregroundStyle(.secondary)

            FlowLayout(spacing: 6) {
                ForEach(ModelFormat.chips, id: \.self) { chip in
                    Text(chip)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.primary.opacity(0.08), in: Capsule())
                }
            }
            .frame(maxWidth: 360)

            if !model.recentFiles.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Zuletzt geöffnet")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Leeren") { model.clearRecents() }
                            .buttonStyle(.plain)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(model.recentFiles.prefix(5), id: \.self) { url in
                        RecentRow(url: url)
                    }
                }
                .padding(.top, 4)
            }
        }
        .padding(30)
        .frame(width: 440)
        .glassEffect(.regular, in: .rect(cornerRadius: 34))
    }
}

struct RecentRow: View {
    @EnvironmentObject private var model: ViewerModel
    let url: URL
    @State private var hovering = false

    var body: some View {
        Button { model.open(url) } label: {
            HStack(spacing: 10) {
                Image(systemName: "cube")
                    .foregroundStyle(.tint)
                Text(url.lastPathComponent)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Text(ModelFormat.displayName(for: url.pathExtension))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(.primary.opacity(hovering ? 0.1 : 0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

struct LoadingCapsule: View {
    let name: String
    var body: some View {
        HStack(spacing: 12) {
            ProgressView()
                .controlSize(.small)
            Text("Lade \(name) …")
                .font(.callout.weight(.medium))
                .lineLimit(1)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .glassEffect(.regular, in: .capsule)
    }
}

struct ErrorCard: View {
    @EnvironmentObject private var model: ViewerModel
    let message: String

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 34))
                .foregroundStyle(.yellow)
            Text("Öffnen nicht möglich")
                .font(.title3.weight(.semibold))
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("Schließen") { model.dismissError() }
                    .buttonStyle(.glass)
                Button("Andere Datei …") { model.presentOpenPanel() }
                    .buttonStyle(.glassProminent)
            }
            .controlSize(.large)
        }
        .padding(28)
        .frame(width: 400)
        .glassEffect(.regular, in: .rect(cornerRadius: 30))
    }
}

struct DropHighlight: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [10, 8]))
                .padding(14)
            VStack(spacing: 10) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 42))
                    .foregroundStyle(.tint)
                Text("Loslassen zum Öffnen")
                    .font(.title3.weight(.semibold))
            }
            .padding(28)
            .glassEffect(.regular, in: .rect(cornerRadius: 28))
        }
        .ignoresSafeArea()
    }
}

// MARK: - Info card

struct InfoCard: View {
    @EnvironmentObject private var model: ViewerModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(model.formatName)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.accentColor.gradient, in: Capsule())
                Text(model.fileURL?.deletingPathExtension().lastPathComponent ?? "")
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 5) {
                row("Vertices", model.stats.vertices.formatted())
                row("Polygone", model.stats.polygons.formatted())
                row("Meshes", model.stats.meshes.formatted())
                row("Materialien", model.stats.materials.formatted())
                row("Texturen", model.stats.textures.formatted())
                row("Größe", model.dimensionText)
                if model.stats.animated { row("Animation", "Ja") }
            }
            .font(.callout)
        }
        .padding(16)
        .frame(width: 250, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
    }

    @ViewBuilder private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            Text(value).monospacedDigit().lineLimit(1)
        }
    }
}

// MARK: - Bottom bar

struct ViewerControlBar: View {
    @EnvironmentObject private var model: ViewerModel
    @Namespace private var selection

    var body: some View {
        GlassEffectContainer(spacing: 16) {
            HStack(spacing: 14) {
                HStack(spacing: 2) {
                    ForEach(ViewerModel.DisplayMode.allCases) { mode in
                        let selected = model.displayMode == mode
                        Button {
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.78)) { model.displayMode = mode }
                        } label: {
                            Image(systemName: mode.icon)
                                .font(.system(size: 14, weight: .medium))
                                .frame(width: 36, height: 30)
                                .foregroundStyle(selected ? Color.white : Color.primary)
                                .background {
                                    if selected {
                                        Capsule()
                                            .fill(Color.accentColor.gradient)
                                            .matchedGeometryEffect(id: "mode", in: selection)
                                    }
                                }
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .help(mode.title)
                        .accessibilityLabel(mode.title)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .padding(5)
                .glassEffect(.regular.interactive(), in: .capsule)

                HStack(spacing: 2) {
                    BarToggle(icon: "rotate.3d", help: "Drehteller", isOn: $model.turntable)
                    BarToggle(icon: "squareshape.split.3x3", help: "Raster", isOn: $model.showGrid)
                    BarToggle(icon: "shadow", help: "Bodenschatten", isOn: $model.showFloor)
                    if model.stats.animated {
                        BarToggle(icon: model.animationsPlaying ? "pause.fill" : "play.fill",
                                  help: "Animation abspielen", isOn: $model.animationsPlaying)
                    }
                }
                .padding(5)
                .glassEffect(.regular.interactive(), in: .capsule)

                HStack(spacing: 2) {
                    BarButton(icon: "scope", help: "Ansicht zurücksetzen (⌘0)") { model.resetView() }
                    BarButton(icon: "camera", help: "Schnappschuss sichern (⇧⌘S)") { model.saveSnapshot() }
                }
                .padding(5)
                .glassEffect(.regular.interactive(), in: .capsule)
            }
        }
    }
}

struct BarToggle: View {
    let icon: String
    let help: String
    @Binding var isOn: Bool

    var body: some View {
        Button { withAnimation(.snappy) { isOn.toggle() } } label: {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .medium))
                .frame(width: 36, height: 30)
                .foregroundStyle(isOn ? Color.accentColor : Color.primary.opacity(0.75))
                .background(isOn ? Color.accentColor.opacity(0.18) : .clear, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
        .accessibilityValue(isOn ? "Ein" : "Aus")
    }
}

struct BarButton: View {
    let icon: String
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .medium))
                .frame(width: 36, height: 30)
                .background(Color.primary.opacity(hovering ? 0.08 : 0), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

// MARK: - Inspector

struct InspectorPanel: View {
    @EnvironmentObject private var model: ViewerModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PanelSection(title: "Umgebung", icon: "globe.europe.africa.fill") { EnvironmentSection() }
                Divider()
                PanelSection(title: "Licht", icon: "sun.max.fill") { LightSection() }
                Divider()
                PanelSection(title: "Kamera & Belichtung", icon: "camera.aperture") { CameraSection() }
                Divider()
                PanelSection(title: "Szene", icon: "cube") { SceneSection() }

                Button { withAnimation { model.resetSettings() } } label: {
                    Label("Alles zurücksetzen", systemImage: "arrow.counterclockwise")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                .controlSize(.large)
                .padding(.top, 4)
            }
            .padding(18)
        }
        .scrollIndicators(.never)
        .clipShape(.rect(cornerRadius: 26))
        .glassEffect(.regular, in: .rect(cornerRadius: 26))
    }
}

struct PanelSection<Content: View>: View {
    let title: String
    let icon: String
    @ViewBuilder var content: Content
    @State private var expanded = true

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { withAnimation(.snappy) { expanded.toggle() } } label: {
                HStack(spacing: 8) {
                    Image(systemName: icon)
                        .foregroundStyle(.tint)
                        .frame(width: 20)
                    Text(title)
                        .font(.headline)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if expanded {
                VStack(alignment: .leading, spacing: 12) { content }
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }
}

struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var defaultValue: Double? = nil
    var format: (Double) -> String = { $0.formatted(.number.precision(.fractionLength(2))) }
    var disabled = false

    var body: some View {
        VStack(spacing: 3) {
            HStack {
                Text(title)
                Spacer()
                Text(format(value))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .font(.callout)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { if let d = defaultValue { withAnimation { value = d } } }
            .help(defaultValue != nil ? "Doppelklick setzt den Wert zurück" : "")
            Slider(value: $value, in: range)
                .controlSize(.small)
        }
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1)
    }
}

struct ToggleRow: View {
    let title: String
    @Binding var isOn: Bool
    var body: some View {
        Toggle(isOn: $isOn) { Text(title).font(.callout) }
            .toggleStyle(.switch)
            .controlSize(.small)
    }
}

struct EnvironmentSection: View {
    @EnvironmentObject private var model: ViewerModel
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 3)

    var body: some View {
        LazyVGrid(columns: columns, spacing: 8) {
            ForEach(EnvironmentPreset.allCases) { preset in
                let selected = model.customHDRI == nil && model.environment == preset
                Button { withAnimation(.snappy) { model.environment = preset } } label: {
                    VStack(spacing: 5) {
                        Image(nsImage: EnvironmentLibrary.thumbnail(for: preset))
                            .resizable()
                            .frame(width: 50, height: 50)
                            .shadow(color: .black.opacity(0.3), radius: 3, y: 2)
                        Text(preset.title)
                            .font(.caption2.weight(selected ? .semibold : .regular))
                            .lineLimit(1)
                    }
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity)
                    .background {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(selected ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.04))
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 1.5)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }

        if let hdri = model.customHDRI {
            HStack(spacing: 8) {
                Image(systemName: "photo.fill").foregroundStyle(.tint)
                Text(hdri.lastPathComponent).font(.callout).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button { model.customHDRI = nil } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Eigene HDRI entfernen")
            }
            .padding(8)
            .background(Color.accentColor.opacity(0.15), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }

        Button { model.presentHDRIPanel() } label: {
            Label("Eigene HDRI laden …", systemImage: "photo.badge.plus")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.glass)

        SliderRow(title: "Intensität", value: $model.environmentIntensity, range: 0...3, defaultValue: 1,
                  format: { "\(Int(($0 * 100).rounded())) %" })
        SliderRow(title: "Drehung", value: $model.environmentRotation, range: -180...180, defaultValue: 0,
                  format: { "\(Int($0.rounded()))°" })

        VStack(alignment: .leading, spacing: 6) {
            Text("Hintergrund").font(.callout)
            Picker("Hintergrund", selection: $model.backgroundMode) {
                ForEach(ViewerModel.BackgroundMode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if model.backgroundMode != .environment {
                ColorPicker("Farbe", selection: $model.backgroundColor, supportsOpacity: false)
                    .font(.callout)
            }
        }
    }
}

struct LightSection: View {
    @EnvironmentObject private var model: ViewerModel

    var body: some View {
        ToggleRow(title: "Hauptlicht", isOn: $model.keyLightEnabled)
        let off = !model.keyLightEnabled
        SliderRow(title: "Stärke", value: $model.keyIntensity, range: 0...4, defaultValue: 1,
                  format: { "\(Int(($0 * 100).rounded())) %" }, disabled: off)
        SliderRow(title: "Richtung", value: $model.keyAzimuth, range: -180...180, defaultValue: -50,
                  format: { "\(Int($0.rounded()))°" }, disabled: off)
        SliderRow(title: "Höhe", value: $model.keyElevation, range: 2...90, defaultValue: 40,
                  format: { "\(Int($0.rounded()))°" }, disabled: off)
        VStack(spacing: 3) {
            HStack {
                Text("Farbtemperatur")
                Spacer()
                Circle()
                    .fill(Color(nsColor: kelvinColor(model.keyTemperature)))
                    .frame(width: 12, height: 12)
                    .overlay(Circle().strokeBorder(.primary.opacity(0.2)))
                Text("\(Int(model.keyTemperature.rounded())) K")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .font(.callout)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { withAnimation { model.keyTemperature = 5600 } }
            Slider(value: $model.keyTemperature, in: 1800...12000)
                .controlSize(.small)
        }
        .disabled(off)
        .opacity(off ? 0.45 : 1)

        ToggleRow(title: "Schatten", isOn: $model.shadowsEnabled)
        SliderRow(title: "Schattenweichheit", value: $model.shadowSoftness, range: 0...1, defaultValue: 0.4,
                  format: { "\(Int(($0 * 100).rounded())) %" }, disabled: !model.shadowsEnabled || off)
        ToggleRow(title: "Aufhelllicht", isOn: $model.fillLightEnabled)
    }
}

struct CameraSection: View {
    @EnvironmentObject private var model: ViewerModel

    var body: some View {
        SliderRow(title: "Belichtung", value: $model.exposure, range: -4...4, defaultValue: 0,
                  format: { String(format: "%+.1f EV", $0) })
        SliderRow(title: "Bloom", value: $model.bloom, range: 0...1, defaultValue: 0.15,
                  format: { "\(Int(($0 * 100).rounded())) %" })
        SliderRow(title: "Umgebungsverdeckung", value: $model.ambientOcclusion, range: 0...1, defaultValue: 0.5,
                  format: { "\(Int(($0 * 100).rounded())) %" })
        SliderRow(title: "Vignette", value: $model.vignette, range: 0...1, defaultValue: 0.25,
                  format: { "\(Int(($0 * 100).rounded())) %" })
        SliderRow(title: "Kontrast", value: $model.contrast, range: -0.5...0.5, defaultValue: 0,
                  format: { String(format: "%+.2f", $0) })
        SliderRow(title: "Sättigung", value: $model.saturation, range: 0...2, defaultValue: 1,
                  format: { "\(Int(($0 * 100).rounded())) %" })
        SliderRow(title: "Sichtfeld", value: $model.fieldOfView, range: 10...100, defaultValue: 35,
                  format: { "\(Int($0.rounded()))°" })
    }
}

struct SceneSection: View {
    @EnvironmentObject private var model: ViewerModel

    var body: some View {
        ToggleRow(title: "Bodenschatten", isOn: $model.showFloor)
        ToggleRow(title: "Raster", isOn: $model.showGrid)
        ToggleRow(title: "Drehteller", isOn: $model.turntable)
        SliderRow(title: "Drehgeschwindigkeit", value: $model.turntableSpeed, range: 0.2...4, defaultValue: 1,
                  format: { String(format: "%.1f×", $0) }, disabled: !model.turntable)
        ToggleRow(title: "Z-Achse zeigt nach oben", isOn: $model.zUp)
        ToggleRow(title: "Rückseiten anzeigen", isOn: $model.doubleSided)
    }
}

// MARK: - Flow layout

struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    private func rows(_ subviews: Subviews, width: CGFloat) -> [[(Int, CGSize)]] {
        var rows: [[(Int, CGSize)]] = [[]]
        var x: CGFloat = 0
        for (i, s) in subviews.enumerated() {
            let size = s.sizeThatFits(.unspecified)
            if x + size.width > width && !rows[rows.count - 1].isEmpty {
                rows.append([])
                x = 0
            }
            rows[rows.count - 1].append((i, size))
            x += size.width + spacing
        }
        return rows
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 400
        let r = rows(subviews, width: width)
        let height = r.reduce(CGFloat(0)) { $0 + ($1.map(\.1.height).max() ?? 0) } + spacing * CGFloat(max(0, r.count - 1))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(subviews, width: bounds.width) {
            let rowWidth = row.reduce(CGFloat(0)) { $0 + $1.1.width } + spacing * CGFloat(max(0, row.count - 1))
            var x = bounds.minX + (bounds.width - rowWidth) / 2
            let h = row.map(\.1.height).max() ?? 0
            for (i, size) in row {
                subviews[i].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += h + spacing
        }
    }
}
