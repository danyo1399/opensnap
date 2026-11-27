import AppKit
import OpenSnapCore
import SwiftUI
import UniformTypeIdentifiers

/// The sidebar shown by the Background button: what fills the frame around the screenshot, and
/// how the screenshot sits in it.
struct BackgroundPanel: View {
    @Bindable var model: AnnotationEditorModel

    @State private var showsAllGradients = false
    @State private var isNamingPreset = false
    @State private var presetName = ""

    private let columns = Array(repeating: GridItem(.fixed(40), spacing: 7), count: 5)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                presets
                Button { model.setBackground(nil) } label: {
                    Text("None").frame(maxWidth: .infinity)
                }
                .controlSize(.large)
                .overlay(selectionRing(!model.hasBackground, cornerRadius: 6))

                gradients
                wallpapers
                blurred
                plainColors

                Divider()

                slider("Padding", \.padding, 0...240)
                HStack(alignment: .bottom, spacing: 12) {
                    slider("Inset", \.inset, 0...120)
                    Toggle("Auto-balance", isOn: binding(\.autoBalance))
                        .toggleStyle(.checkbox)
                        .help("Trim the screenshot's uneven margins so the content sits centred in the inset")
                }
                HStack(spacing: 12) {
                    slider("Shadow", \.shadow, 0...1)
                    slider("Corners", \.cornerRadius, 0...48)
                }
                HStack(alignment: .top, spacing: 12) {
                    alignmentGrid
                    VStack(alignment: .leading, spacing: 4) {
                        caption("Ratio")
                        Picker("Ratio", selection: binding(\.ratio)) {
                            ForEach(BackgroundRatio.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        .labelsHidden()
                    }
                }
            }
            .padding(12)
        }
        .background(.background.secondary)
        .alert("Save Preset", isPresented: $isNamingPreset) {
            TextField("Name", text: $presetName)
            Button("Save") { model.savePreset(named: presetName) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Saves the current background settings for other screenshots.")
        }
    }

    // MARK: Sections

    private var presets: some View {
        HStack(spacing: 6) {
            Menu("Presets…") {
                if model.backgroundLibrary.presets.isEmpty {
                    Text("No presets yet")
                }
                ForEach(model.backgroundLibrary.presets) { preset in
                    Button(preset.name) { model.setBackground(preset.settings) }
                }
                if !model.backgroundLibrary.presets.isEmpty {
                    Divider()
                    Menu("Delete") {
                        ForEach(model.backgroundLibrary.presets) { preset in
                            Button(preset.name, role: .destructive) { model.deletePreset(preset.id) }
                        }
                    }
                }
            }
            Button {
                presetName = ""
                isNamingPreset = true
            } label: {
                Image(systemName: "plus")
            }
            .buttonStyle(.borderless)
            .help("Save these settings as a preset")
        }
    }

    private var gradients: some View {
        let shown = showsAllGradients ? GradientFill.presets : Array(GradientFill.presets.prefix(10))
        return section("Gradients", trailing: Button(showsAllGradients ? "Show less" : "Show more") {
            showsAllGradients.toggle()
        }) {
            ForEach(shown, id: \.self) { gradient in
                swatch(.gradient(gradient)) { gradientView(gradient) }
            }
        }
    }

    private var wallpapers: some View {
        section("Wallpapers") {
            if let desktop = Self.desktopWallpaper {
                swatch(.image(desktop), help: "Desktop picture") { thumbnail(desktop, blurred: false) }
            }
            ForEach(model.backgroundLibrary.wallpapers, id: \.self) { url in
                swatch(.image(url), help: url.lastPathComponent) { thumbnail(url, blurred: false) }
                    .contextMenu {
                        Button("Remove", role: .destructive) { model.removeWallpaper(url) }
                    }
            }
            Button(action: chooseWallpaper) {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(.secondary, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .overlay(Image(systemName: "plus"))
                    .frame(width: 40, height: 40)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Add an image")
        }
    }

    private var blurred: some View {
        section("Blurred") {
            swatch(.blurredScreenshot, help: "This screenshot, blurred") {
                if let image = FillImageCache.shared.blurred(model.baseImage) {
                    Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill)
                }
            }
            if let desktop = Self.desktopWallpaper {
                swatch(.blurredImage(desktop), help: "Desktop picture, blurred") { thumbnail(desktop, blurred: true) }
            }
            ForEach(model.backgroundLibrary.wallpapers, id: \.self) { url in
                swatch(.blurredImage(url), help: url.lastPathComponent) { thumbnail(url, blurred: true) }
            }
        }
    }

    private var plainColors: some View {
        VStack(alignment: .leading, spacing: 6) {
            caption("Plain Colour")
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(20), spacing: 6), count: 9), alignment: .leading, spacing: 6) {
                ForEach(Self.plainColors, id: \.self) { color in
                    let fill = BackgroundFill.color(color)
                    Button { apply(fill) } label: {
                        Circle()
                            .fill(Color(nsColor: color.nsColor))
                            .overlay(Circle().strokeBorder(.secondary.opacity(0.4), lineWidth: 1))
                            .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: isSelected(fill) ? 2 : 0).padding(-3))
                            .frame(width: 18, height: 18)
                    }
                    .buttonStyle(.plain)
                }
                ColorPicker("Custom colour", selection: customColor, supportsOpacity: false)
                    .labelsHidden()
                    .frame(width: 20, height: 20)
            }
        }
    }

    private var alignmentGrid: some View {
        VStack(alignment: .leading, spacing: 4) {
            caption("Alignment")
            Grid(horizontalSpacing: 4, verticalSpacing: 4) {
                ForEach(0..<3) { row in
                    GridRow {
                        ForEach(0..<3) { column in
                            let alignment = BackgroundAlignment.grid[row * 3 + column]
                            alignmentButton(alignment)
                        }
                    }
                }
            }
        }
    }

    private func alignmentButton(_ alignment: BackgroundAlignment) -> some View {
        let selected = model.editableBackground.alignment == alignment
        let horizontal: HorizontalAlignment = alignment.x < 0.25 ? .leading : alignment.x > 0.75 ? .trailing : .center
        let vertical: VerticalAlignment = alignment.y < 0.25 ? .top : alignment.y > 0.75 ? .bottom : .center
        return Button {
            update { $0.alignment = alignment }
        } label: {
            RoundedRectangle(cornerRadius: 3)
                .strokeBorder(selected ? Color.accentColor : .secondary.opacity(0.6), lineWidth: selected ? 1.5 : 1)
                .frame(width: 26, height: 20)
                .overlay(alignment: Alignment(horizontal: horizontal, vertical: vertical)) {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(selected ? Color.accentColor : .secondary)
                        .frame(width: 11, height: 8)
                        .padding(3)
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    // MARK: Building blocks

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        section(title, trailing: EmptyView(), content: content)
    }

    private func section<Trailing: View, Content: View>(
        _ title: String,
        trailing: Trailing,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                caption(title)
                Spacer()
                trailing.buttonStyle(.borderless).font(.caption)
            }
            LazyVGrid(columns: columns, alignment: .leading, spacing: 7) {
                content()
            }
        }
    }

    private func caption(_ title: String) -> some View {
        Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
    }

    private func swatch<Content: View>(_ fill: BackgroundFill, help: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        Button { apply(fill) } label: {
            content()
                .frame(width: 40, height: 40)
                .clipShape(.rect(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.secondary.opacity(0.3), lineWidth: 1))
                .overlay(selectionRing(isSelected(fill), cornerRadius: 10))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(help ?? "")
    }

    private func selectionRing(_ selected: Bool, cornerRadius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: cornerRadius)
            .strokeBorder(Color.accentColor, lineWidth: selected ? 2.5 : 0)
            .padding(-3)
    }

    private func gradientView(_ gradient: GradientFill) -> some View {
        let (start, end) = gradient.endpoints(in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return LinearGradient(
            colors: gradient.colors.map { Color(nsColor: $0.nsColor) },
            startPoint: UnitPoint(x: start.x, y: start.y),
            endPoint: UnitPoint(x: end.x, y: end.y)
        )
    }

    @ViewBuilder
    private func thumbnail(_ url: URL, blurred: Bool) -> some View {
        if let image = FillImageCache.shared.image(for: url, blurred: blurred) {
            Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill)
        } else {
            Rectangle().fill(.quaternary).overlay(Image(systemName: "photo").foregroundStyle(.secondary))
        }
    }

    private func slider(_ title: String, _ keyPath: WritableKeyPath<BackgroundSettings, Double>, _ range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            caption(title)
            Slider(
                value: Binding(
                    get: { model.editableBackground[keyPath: keyPath] },
                    set: { value in
                        var settings = model.editableBackground
                        settings[keyPath: keyPath] = value
                        model.previewBackground(settings)
                    }
                ),
                in: range,
                onEditingChanged: { editing in
                    if !editing { model.commitBackgroundPreview() }
                }
            )
            .controlSize(.small)
        }
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<BackgroundSettings, Value>) -> Binding<Value> {
        Binding(
            get: { model.editableBackground[keyPath: keyPath] },
            set: { value in update { $0[keyPath: keyPath] = value } }
        )
    }

    private var customColor: Binding<Color> {
        Binding(
            get: {
                if case let .color(color) = model.editableBackground.fill { return Color(nsColor: color.nsColor) }
                return .white
            },
            set: { color in
                guard let srgb = NSColor(color).usingColorSpace(.sRGB) else { return }
                apply(.color(RGBAColor(red: srgb.redComponent, green: srgb.greenComponent, blue: srgb.blueComponent)))
            }
        )
    }

    // MARK: Actions

    private func isSelected(_ fill: BackgroundFill) -> Bool {
        model.hasBackground && model.editableBackground.fill == fill
    }

    private func apply(_ fill: BackgroundFill) {
        update { $0.fill = fill }
    }

    private func update(_ change: (inout BackgroundSettings) -> Void) {
        var settings = model.editableBackground
        change(&settings)
        model.setBackground(settings)
    }

    private func chooseWallpaper() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.prompt = "Add"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            MainActor.assumeIsolated { model.addWallpaper(url) }
        }
    }

    /// The main screen's desktop picture, when it is a single image file.
    private static var desktopWallpaper: URL? {
        guard let screen = NSScreen.main, let url = NSWorkspace.shared.desktopImageURL(for: screen) else { return nil }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue else { return nil }
        return url
    }

    private static let plainColors: [RGBAColor] = {
        let base = RGBAColor.palette
        let soft = base.map { c in RGBAColor(red: c.red + (1 - c.red) * 0.6, green: c.green + (1 - c.green) * 0.6, blue: c.blue + (1 - c.blue) * 0.6) }
        return Array(Set(base + soft)).sorted { ($0.red + $0.green + $0.blue, $0.red) < ($1.red + $1.green + $1.blue, $1.red) }
    }()
}
