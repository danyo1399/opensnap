import AppKit
import OpenSnapCore
import OpenSnapPlatform
import SwiftUI

/// What the editor's buttons do outside the canvas. Supplied by `AnnotationEditorWindowController`.
public struct AnnotationEditorActions {
    public var addImage: @MainActor () -> Void
    public var copy: @MainActor () -> Void
    public var saveAs: @MainActor () -> Void
    public var saveAndExit: @MainActor () -> Void
    /// Shows the share menu anchored to the given view.
    public var share: @MainActor (NSView) -> Void
    /// The rendered image as a file, for dragging into other apps.
    public var dragItem: @MainActor () -> NSItemProvider
    /// Pins the rendered image to the screen as a floating window.
    public var pin: @MainActor () -> Void

    public init(
        addImage: @escaping @MainActor () -> Void = {},
        copy: @escaping @MainActor () -> Void,
        saveAs: @escaping @MainActor () -> Void,
        saveAndExit: @escaping @MainActor () -> Void,
        share: @escaping @MainActor (NSView) -> Void,
        dragItem: @escaping @MainActor () -> NSItemProvider,
        pin: @escaping @MainActor () -> Void
    ) {
        self.addImage = addImage
        self.copy = copy
        self.saveAs = saveAs
        self.saveAndExit = saveAndExit
        self.share = share
        self.dragItem = dragItem
        self.pin = pin
    }
}

/// The editor: tools in the window's title bar, the canvas, and an action bar along the bottom.
/// The tools only show up in the title bar when the hosting view bridges toolbars
/// (`sceneBridgingOptions`), which `AnnotationEditorWindowController` sets up.
public struct AnnotationEditorView: View {
    @Bindable var model: AnnotationEditorModel
    let actions: AnnotationEditorActions

    @State private var shareAnchor = ViewAnchor.Holder()
    @State private var inspectorCursorPoint: CGPoint?
    @State private var copiedColorFeedback: String?
    @State private var copiedFeedbackTask: Task<Void, Never>?
    /// Screen pixels per point of the window's display, to keep the canvas on whole pixels.
    @Environment(\.displayScale) private var backingScale

    private static let canvasPadding: CGFloat = 24

    public init(model: AnnotationEditorModel, actions: AnnotationEditorActions) {
        self.model = model
        self.actions = actions
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if model.isBackgroundPanelShown {
                    BackgroundPanel(model: model)
                        .frame(width: 252)
                    Divider()
                }
                canvasArea
            }
            Divider()
            bottomBar
        }
        .background(Color(nsColor: .underPageBackgroundColor))
        .background { keyboardShortcuts }
        .toolbar { toolbarContent }
        .onDeleteCommand { model.deleteSelection() }
        .onExitCommand { model.escape() }
    }

    // MARK: Title bar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Toggle(isOn: cropBinding) {
                Label("Crop", systemImage: "crop")
            }
            .toggleStyle(.button)
            .help(AnnotationTool.crop.helpText)
        }

        ToolbarItem(placement: .navigation) {
            Button(action: actions.addImage) {
                Label("Add Image", systemImage: "photo.badge.plus")
            }
            .help("Add an image beside the screenshot, or drop image files on the canvas (\(AnnotationEditorShortcut.addImage.displayKey))")
        }

        ToolbarItem(placement: .navigation) {
            Toggle(isOn: Binding(get: { model.isBackgroundPanelShown }, set: { model.setBackgroundPanelShown($0) })) {
                Label("Background", systemImage: "photo.on.rectangle")
            }
            .toggleStyle(.button)
            .help("Background: padding, gradient or wallpaper, shadow and rounded corners (\(AnnotationEditorShortcut.toggleBackground.displayKey))")
        }

        ToolbarItem(placement: .principal) {
            Picker("Tool", selection: toolBinding) {
                ForEach(AnnotationTool.drawingTools) { tool in
                    Label(tool.title, systemImage: tool.systemImage)
                        .help(tool.helpText)
                        .tag(tool)
                }
            }
            .pickerStyle(.segmented)
            .labelStyle(.iconOnly)
        }

        ToolbarItemGroup(placement: .primaryAction) {
            if model.tool == .crop {
                cropControls
            } else if model.tool == .colorInspector {
                colorInspectorControls
            } else {
                colorMenu
                if model.showsFontSize {
                    fontSizeMenu
                } else {
                    strokeMenu
                }
                if model.showsArrowStyle {
                    arrowMenu
                }
            }

            Button("Save As…") { actions.saveAs() }
                .help("Save a copy somewhere else (⇧⌘S)")
            Button("Save & Exit") { actions.saveAndExit() }
                .buttonStyle(.borderedProminent)
                .help("Save and close the editor (⌘S)")
        }
    }

    private var toolBinding: Binding<AnnotationTool> {
        Binding(get: { model.tool }, set: { model.choose($0) })
    }

    private var cropBinding: Binding<Bool> {
        Binding(
            get: { model.tool == .crop },
            set: { isOn in isOn ? model.choose(.crop) : model.finishCropping() }
        )
    }

    private var colorMenu: some View {
        Menu {
            ForEach(RGBAColor.palette, id: \.self) { color in
                Button {
                    model.style.color = color
                    model.applyStyleToSelection()
                } label: {
                    Label { Text(color.name) } icon: { Image(nsImage: Self.swatch(color)) }
                }
            }
            Divider()
            Toggle("Fill Shapes", isOn: Binding(
                get: { model.style.isFilled },
                set: { model.style.isFilled = $0; model.applyStyleToSelection() }
            ))
        } label: {
            Image(nsImage: Self.swatch(model.style.color, filled: model.style.isFilled))
        }
        .help("Colour")
    }

    private var strokeMenu: some View {
        Menu {
            Picker("Stroke Width", selection: Binding(
                get: { model.style.lineWidth },
                set: { model.style.lineWidth = $0; model.applyStyleToSelection() }
            )) {
                ForEach(strokeWidths, id: \.self) { width in
                    Text("\(Int(width / Double(model.scale))) pt").tag(width)
                }
            }
            .pickerStyle(.inline)
        } label: {
            Image(systemName: "lineweight")
        }
        .help("Stroke width")
    }

    private var fontSizeMenu: some View {
        Menu {
            Picker("Font Size", selection: Binding(
                get: { model.style.fontSize },
                set: { model.style.fontSize = $0; model.applyStyleToSelection() }
            )) {
                ForEach(fontSizes, id: \.self) { size in
                    Text("\(Int((size / Double(model.scale)).rounded())) pt").tag(size)
                }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "textformat.size")
                Text("\(Int((model.style.fontSize / Double(model.scale)).rounded()))")
                    .monospacedDigit()
            }
        }
        .help("Font size")
    }

    private var colorInspectorControls: some View {
        Group {
            let activeColor = model.activeInspectedColor
            Circle()
                .fill(activeColor.map { Color(nsColor: $0.nsColor) } ?? Color.clear)
                .overlay(Circle().strokeBorder(.secondary.opacity(0.6), lineWidth: 1))
                .frame(width: 14, height: 14)

            Picker("Format", selection: Binding(
                get: { model.colorInspectorFormat },
                set: { model.setColorInspectorFormat($0) }
            )) {
                ForEach(ColorFormat.allCases, id: \.self) { format in
                    Text(format.title).tag(format)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 132)
            .help("Color value format")

            Text(activeColor?.formatted(as: model.colorInspectorFormat) ?? "Hover image")
                .font(.system(.callout, design: .monospaced))
                .foregroundStyle(activeColor == nil ? .secondary : .primary)
                .frame(minWidth: 110, alignment: .leading)

            Button {
                if let activeColor {
                    copyFormattedColor(activeColor.formatted(as: model.colorInspectorFormat))
                }
            } label: {
                if copiedColorFeedback != nil {
                    Label("Copied", systemImage: "checkmark")
                } else {
                    Label("Copy Color", systemImage: "doc.on.doc")
                }
            }
            .disabled(activeColor == nil)
            .help("Copy inspected color value (or click a pixel)")
        }
    }

    private var arrowMenu: some View {
        Menu {
            Picker("Arrow Style", selection: Binding(
                get: { model.style.arrowStyle },
                set: { model.style.arrowStyle = $0; model.applyStyleToSelection() }
            )) {
                ForEach(ArrowStyle.allCases, id: \.self) { style in
                    Label { Text(style.title) } icon: { Image(nsImage: Self.arrowPreview(style)) }
                        .tag(style)
                }
            }
            .pickerStyle(.inline)
        } label: {
            Image(nsImage: Self.arrowPreview(model.style.arrowStyle))
        }
        .help("Arrow style")
    }

    /// A small arrow drawn by the real renderer, as a template image so it follows the menu's colours.
    private static func arrowPreview(_ arrowStyle: ArrowStyle) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let style = AnnotationStyle(color: .black, lineWidth: 1.6, arrowStyle: arrowStyle)
            let arrow = Annotation(shape: .arrow(from: CGPoint(x: 3, y: 15), to: CGPoint(x: 15, y: 3)), style: style)
            AnnotationRenderer.draw(arrow, baseImage: nil, in: context)
            return true
        }
        image.isTemplate = true
        return image
    }

    /// Widths in image pixels that look the same on Retina and non-Retina captures. Keeps the current
    /// width in the list so the picker always shows a selection.
    private var strokeWidths: [Double] {
        let widths = [1.0, 2, 3, 4, 6, 8, 12].map { $0 * Double(model.scale) }
        return widths.contains(model.style.lineWidth) ? widths : (widths + [model.style.lineWidth]).sorted()
    }

    /// Font sizes in image pixels that look the same on Retina and non-Retina captures. Keeps the
    /// current size in the list so the picker always shows a selection.
    private var fontSizes: [Double] {
        let sizes = [12.0, 14, 16, 18, 20, 24, 28, 32, 40, 48, 64, 72].map { $0 * Double(model.scale) }
        return sizes.contains(model.style.fontSize) ? sizes : (sizes + [model.style.fontSize]).sorted()
    }

    private var cropControls: some View {
        Group {
            let size = model.outputSize
            Text("\(Int(size.width.rounded())) × \(Int(size.height.rounded())) px")
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Button("Reset") { model.resetCrop() }
                .disabled(!model.isCropped)
                .help("Show the whole image again")
            Button("Done") { model.finishCropping() }
                .help("Keep this crop and go back to annotating (Return)")
        }
    }

    /// A colour dot for menus. Toolbar and menu images are drawn as templates (monochrome) unless
    /// they are bitmaps like this one.
    private static func swatch(_ color: RGBAColor, filled: Bool = true) -> NSImage {
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            let circle = NSBezierPath(ovalIn: rect.insetBy(dx: 1.5, dy: 1.5))
            if filled {
                color.nsColor.setFill()
                circle.fill()
            }
            (filled ? NSColor.secondaryLabelColor : color.nsColor).setStroke()
            circle.lineWidth = filled ? 1 : 2.5
            circle.stroke()
            return true
        }
        image.isTemplate = false
        return image
    }

    // MARK: Bottom bar

    private var bottomBar: some View {
        ZStack {
            HStack(spacing: 8) {
                zoomMenu
                Button { model.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                    .disabled(!model.canUndo)
                    .help("Undo (⌘Z)")
                Button { model.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                    .disabled(!model.canRedo)
                    .help("Redo (⇧⌘Z)")
                Spacer()
                Button { actions.share(shareAnchor.view ?? NSView()) } label: { Image(systemName: "square.and.arrow.up") }
                    .background(ViewAnchor(holder: shareAnchor))
                    .help("Share")
                Button { actions.pin() } label: { Image(systemName: "pin") }
                    .help("Pin to the screen as a floating window")
                Button { actions.copy() } label: { Image(systemName: "doc.on.doc") }
                    .help("Copy (⌘C)")
            }

            dragHandle
        }
        .buttonStyle(.bordered)
        .controlSize(.regular)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var zoomMenu: some View {
        Menu {
            Button("Zoom In") { model.zoomIn() }
            Button("Zoom Out") { model.zoomOut() }
            Button("Zoom to Fit") { model.zoom = .fit }
            Divider()
            ForEach([0.5, 1, 2], id: \.self) { level in
                Button(ZoomLevel.percentLabel(level)) { model.zoom = .fixed(level) }
            }
        } label: {
            Text(ZoomLevel.percentLabel(model.displayScale)).monospacedDigit()
        }
        .menuStyle(.button)
        .fixedSize()
        .help("Zoom (⌘+ / ⌘− / ⌘0 to fit)")
    }

    private var dragHandle: some View {
        HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
            Text("Drag Me")
            Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
        }
        .font(.callout.weight(.medium))
        .padding(.horizontal, 14)
        .padding(.vertical, 5)
        .background(.quaternary, in: .capsule)
        .contentShape(.capsule)
        .onDrag { actions.dragItem() }
        .help("Drag the image into another app")
    }

    /// Window-wide shortcuts. Kept out of the toolbar, whose items may be hidden in its overflow menu.
    private var keyboardShortcuts: some View {
        ZStack {
            // While typing on the canvas, ⌘C/⌘Z belong to the text field.
            Group {
                Button("") { model.undo() }.keyboardShortcut("z", modifiers: .command).disabled(!model.canUndo)
                Button("") { model.redo() }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!model.canRedo)
                Button("") { actions.copy() }.keyboardShortcut("c", modifiers: .command)
            }
            .disabled(model.textEdit != nil)
            Button("") { actions.saveAndExit() }.keyboardShortcut("s", modifiers: .command)
            Button("") { actions.saveAs() }.keyboardShortcut("s", modifiers: [.command, .shift])
            Button("") { model.zoomIn() }.keyboardShortcut("=", modifiers: .command)
            Button("") { model.zoomOut() }.keyboardShortcut("-", modifiers: .command)
            Button("") { model.zoom = .fit }.keyboardShortcut("0", modifiers: .command)
            if model.tool == .crop {
                Button("") { model.finishCropping() }.keyboardShortcut(.return, modifiers: [])
            }
        }
        .buttonStyle(.plain)
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }

    // MARK: Canvas

    private var canvasArea: some View {
        GeometryReader { proxy in
            // Size and place the canvas on whole screen pixels: a canvas that starts or ends
            // part-way through a pixel resamples the whole screenshot and blurs it.
            let canvasLayout = ScreenGeometry.pixelAlignedCanvas(
                contentPixels: model.composition(annotations: []).outputSize,
                pointsPerPixel: model.pointsPerPixel,
                backingScale: backingScale
            )
            let size = canvasLayout.size
            let padding = Self.canvasPadding
            ScrollView([.horizontal, .vertical]) {
                ZStack(alignment: .topLeading) {
                    if model.textEdit != nil {
                        Color.clear
                            .contentShape(.rect)
                            .onTapGesture { model.commitTextEdit() }
                    }
                    canvas(pointsPerPixel: canvasLayout.pointsPerPixel, canvasSize: size)
                        .frame(width: size.width, height: size.height)
                        .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
                        .padding(.leading, ScreenGeometry.centeredOffset(size.width, in: proxy.size.width, margin: padding, backingScale: backingScale))
                        .padding(.top, ScreenGeometry.centeredOffset(size.height, in: proxy.size.height, margin: padding, backingScale: backingScale))
                        .padding([.trailing, .bottom], padding)
                }
                .frame(minWidth: proxy.size.width, minHeight: proxy.size.height, alignment: .topLeading)
            }
            .onAppear { updateAvailableSize(proxy.size) }
            .onChange(of: proxy.size) { _, size in updateAvailableSize(size) }
            .onChange(of: model.tool) { _, newTool in
                if newTool != .colorInspector {
                    inspectorCursorPoint = nil
                }
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            urls.reduce(false) { added, url in model.addImage(contentsOf: url) || added }
        }
    }

    private func updateAvailableSize(_ size: CGSize) {
        let inset = Self.canvasPadding * 2
        model.canvasAvailableSize = CGSize(width: max(size.width - inset, 1), height: max(size.height - inset, 1))
    }

    /// - Parameter scale: Canvas points per output pixel, per axis (from `pixelAlignedCanvas`).
    private func canvas(pointsPerPixel scale: CGSize, canvasSize: CGSize) -> some View {
        // Read observable state in `body` so SwiftUI re-renders the Canvas when it changes.
        let composition = canvasComposition(pointsPerPixel: scale)
        let selection = model.selectionBounds
        // The axes differ by under a pixel across the canvas; one factor is plenty for chrome sizes.
        let factor = scale.width
        let crop = model.tool == .crop ? model.editingCropRect : nil
        let handles = model.selectionHandles
        let viewport = composition.region

        return Canvas { context, _ in
            context.withCGContext { cg in
                cg.scaleBy(x: scale.width, y: scale.height)
                AnnotationRenderer.draw(composition, in: cg) { cg in
                    if let selection {
                        cg.setStrokeColor(NSColor.controlAccentColor.cgColor)
                        cg.setLineWidth(1.5 / factor)
                        cg.setLineDash(phase: 0, lengths: [6 / factor, 4 / factor])
                        cg.stroke(selection.insetBy(dx: -4 / factor, dy: -4 / factor))
                        Self.drawHandles(handles, factor: factor, in: cg)
                    }
                    if let crop {
                        Self.drawCropOverlay(crop, viewport: viewport, factor: factor, in: cg)
                    }
                }
            }
        }
        .onContinuousHover(coordinateSpace: .local) { phase in
            guard model.tool == .colorInspector else { return }
            switch phase {
            case let .active(location):
                inspectorCursorPoint = location
                model.hoverColorInspector(atOutputPoint: outputPoint(location, scale))
            case .ended:
                inspectorCursorPoint = nil
                model.endColorInspectorHover()
            }
        }
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if model.tool == .colorInspector {
                        inspectorCursorPoint = value.location
                        model.hoverColorInspector(atOutputPoint: outputPoint(value.location, scale))
                    } else {
                        model.dragChanged(
                            start: imagePoint(value.startLocation, composition, scale),
                            current: imagePoint(value.location, composition, scale)
                        )
                    }
                }
                .onEnded { value in
                    if model.tool == .colorInspector {
                        inspectorCursorPoint = value.location
                        if let formatted = model.pickColor(atOutputPoint: outputPoint(value.location, scale)) {
                            copyFormattedColor(formatted)
                        }
                    } else {
                        model.dragEnded(at: imagePoint(value.location, composition, scale))
                    }
                }
        )
        .overlay(alignment: .topLeading) { textField(composition: composition, scale: scale) }
        .overlay(alignment: .topLeading) { colorInspectorOverlay(canvasSize: canvasSize) }
    }

    /// The composition with the screenshot prepared for this canvas's on-screen pixel size.
    private func canvasComposition(pointsPerPixel scale: CGSize) -> Composition {
        var composition = model.composition(annotations: model.visibleAnnotations)
        composition.screenImage = model.screenImage(
            devicePixelsPerImagePixel: CGSize(width: scale.width * backingScale, height: scale.height * backingScale)
        )
        return composition
    }

    private func outputPoint(_ point: CGPoint, _ scale: CGSize) -> CGPoint {
        ScreenGeometry.imagePoint(fromCanvas: point, viewport: .zero, pointsPerPixel: scale)
    }

    /// Canvas points → image pixels: undo the zoom, then the background's offset.
    private func imagePoint(_ point: CGPoint, _ composition: Composition, _ scale: CGSize) -> CGPoint {
        composition.imagePoint(fromOutput: outputPoint(point, scale))
    }

    private func copyFormattedColor(_ value: String) {
        Pasteboard.copy(string: value)
        copiedFeedbackTask?.cancel()
        copiedColorFeedback = value
        copiedFeedbackTask = Task {
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            copiedColorFeedback = nil
        }
    }

    @ViewBuilder
    private func colorInspectorOverlay(canvasSize: CGSize) -> some View {
        if model.tool == .colorInspector,
           let pixel = model.hoveredPixel,
           let cursor = inspectorCursorPoint {
            ColorInspectorLoupe(
                pixel: pixel,
                format: model.colorInspectorFormat,
                cursorPoint: cursor,
                canvasSize: canvasSize,
                copiedMessage: copiedColorFeedback
            )
        }
    }

    /// The field for typing on the canvas, drawn where the text annotation will be.
    @ViewBuilder
    private func textField(composition: Composition, scale: CGSize) -> some View {
        if let edit = model.textEdit {
            let origin = composition.outputPoint(fromImage: edit.origin)
            let pad: CGFloat = 4
            CanvasTextEditor(
                text: Binding(get: { model.textEdit?.text ?? "" }, set: { model.textEdit?.text = $0 }),
                fontSize: edit.style.fontSize * scale.width,
                color: edit.style.color.nsColor,
                displayScale: backingScale,
                onCommit: { model.commitTextEdit() }
            )
            .padding(pad)
            .background {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(0.85), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
            .offset(
                x: origin.x * scale.width - pad,
                y: origin.y * scale.height - pad
            )
            .id(edit.id)
        }
    }

    private static func drawHandles(_ points: [CGPoint], factor: CGFloat, in cg: CGContext) {
        guard !points.isEmpty else { return }
        cg.saveGState()
        defer { cg.restoreGState() }
        cg.setLineDash(phase: 0, lengths: [])
        cg.setLineWidth(1.5 / factor)
        cg.setFillColor(NSColor.white.cgColor)
        cg.setStrokeColor(NSColor.controlAccentColor.cgColor)
        let radius = 4.5 / factor
        for point in points {
            let dot = CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
            cg.fillEllipse(in: dot)
            cg.strokeEllipse(in: dot)
        }
    }

    /// Dims everything outside `crop` and draws its outline, rule-of-thirds guides and handles.
    /// Sizes are divided by `factor` so the chrome has a constant on-screen size.
    private static func drawCropOverlay(_ crop: CGRect, viewport: CGRect, factor: CGFloat, in cg: CGContext) {
        cg.saveGState()
        defer { cg.restoreGState() }

        cg.addRect(viewport)
        cg.addRect(crop)
        cg.setFillColor(NSColor.black.withAlphaComponent(0.55).cgColor)
        cg.fillPath(using: .evenOdd)

        cg.setStrokeColor(NSColor.white.withAlphaComponent(0.45).cgColor)
        cg.setLineWidth(1 / factor)
        for third: CGFloat in [1.0 / 3, 2.0 / 3] {
            let x = crop.minX + crop.width * third
            let y = crop.minY + crop.height * third
            cg.strokeLineSegments(between: [
                CGPoint(x: x, y: crop.minY), CGPoint(x: x, y: crop.maxY),
                CGPoint(x: crop.minX, y: y), CGPoint(x: crop.maxX, y: y),
            ])
        }

        cg.setStrokeColor(NSColor.white.cgColor)
        cg.setLineWidth(1.5 / factor)
        cg.stroke(crop)

        let size = 9 / factor
        cg.setFillColor(NSColor.white.cgColor)
        cg.setStrokeColor(NSColor.black.withAlphaComponent(0.5).cgColor)
        cg.setLineWidth(1 / factor)
        for handle in CropHandle.allCases {
            guard let center = handle.position(in: crop) else { continue }
            let square = CGRect(x: center.x - size / 2, y: center.y - size / 2, width: size, height: size)
            cg.fill(square)
            cg.stroke(square)
        }
    }
}

/// Exposes the `NSView` behind a SwiftUI view, so AppKit popovers (the share menu) can anchor to it.
struct ViewAnchor: NSViewRepresentable {
    final class Holder {
        weak var view: NSView?
    }

    let holder: Holder

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        holder.view = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        holder.view = nsView
    }
}

extension RGBAColor {
    /// Name for menus and accessibility.
    var name: String {
        switch self {
        case .red: "Red"
        case .orange: "Orange"
        case .yellow: "Yellow"
        case .green: "Green"
        case .blue: "Blue"
        case .purple: "Purple"
        case .black: "Black"
        case .white: "White"
        default: "Custom"
        }
    }
}
