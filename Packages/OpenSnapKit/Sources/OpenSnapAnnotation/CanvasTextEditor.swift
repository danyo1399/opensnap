import AppKit
import SwiftUI

/// Inline canvas text editor backed by AppKit's `NSTextView` so it auto-grows horizontally and
/// vertically without artificial wrapping, acquires keyboard focus immediately on creation, and
/// matches `AnnotationRenderer`'s typography.
struct CanvasTextEditor: NSViewRepresentable {
    @Binding var text: String
    var fontSize: CGFloat
    var color: NSColor
    var displayScale: CGFloat
    var placeholder: String = "Type here"
    var onCommit: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> AutoGrowingTextView {
        let textView = AutoGrowingTextView(usingTextLayoutManager: false)
        textView.delegate = context.coordinator
        textView.placeholder = placeholder
        textView.drawsBackground = false
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = false
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.heightTracksTextView = false
        textView.textContainer?.containerSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainerInset = .zero
        textView.setContentHuggingPriority(.required, for: .horizontal)
        textView.setContentHuggingPriority(.required, for: .vertical)

        textView.string = text
        textView.applyStyling(
            font: NSFont.systemFont(ofSize: max(fontSize, 1), weight: .bold),
            color: color,
            displayScale: displayScale
        )
        return textView
    }

    func updateNSView(_ textView: AutoGrowingTextView, context: Context) {
        context.coordinator.parent = self
        if textView.string != text {
            let selection = textView.selectedRange()
            textView.string = text
            let length = (text as NSString).length
            let clampedLocation = min(selection.location, length)
            let clampedLength = min(selection.length, max(0, length - clampedLocation))
            textView.setSelectedRange(NSRange(location: clampedLocation, length: clampedLength))
            textView.invalidateIntrinsicContentSize()
            textView.needsDisplay = true
        }
        textView.applyStyling(
            font: NSFont.systemFont(ofSize: max(fontSize, 1), weight: .bold),
            color: color,
            displayScale: displayScale
        )
        textView.requestInitialFocusIfNeeded()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: AutoGrowingTextView, context: Context) -> CGSize? {
        nsView.intrinsicContentSize
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CanvasTextEditor

        init(_ parent: CanvasTextEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? AutoGrowingTextView else { return }
            if parent.text != textView.string {
                parent.text = textView.string
            }
            textView.invalidateIntrinsicContentSize()
            textView.needsDisplay = true
        }

        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                let modifiers = NSApp.currentEvent?.modifierFlags.intersection([.shift, .option]) ?? []
                if !modifiers.isEmpty {
                    textView.insertNewlineIgnoringFieldEditor(nil)
                    return true
                }
                parent.onCommit()
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                parent.onCommit()
                return true
            }
            return false
        }
    }
}

/// `NSTextView` subclass that measures its own unwrapped text dimensions and acquires first
/// responder automatically when inserted into a window.
final class AutoGrowingTextView: NSTextView {
    var placeholder: String = "Type here"
    private var currentFont: NSFont = .systemFont(ofSize: 18, weight: .bold)
    private var currentColor: NSColor = .red
    private var currentShadowBlur: CGFloat = 2
    private var didAcquireInitialFocus = false

    override var intrinsicContentSize: NSSize {
        Self.measuredSize(text: string, placeholder: placeholder, font: currentFont)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        requestInitialFocusIfNeeded()
    }

    func requestInitialFocusIfNeeded() {
        guard !didAcquireInitialFocus, window != nil else { return }
        didAcquireInitialFocus = true
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window else { return }
            if window.firstResponder !== self {
                window.makeFirstResponder(self)
            }
            let end = (self.string as NSString).length
            self.setSelectedRange(NSRange(location: end, length: 0))
        }
    }

    func applyStyling(font: NSFont, color: NSColor, displayScale: CGFloat) {
        let shadowBlur = max(0.5, 2 * displayScale)
        let fontChanged = currentFont != font
        let colorChanged = currentColor != color
        let blurChanged = currentShadowBlur != shadowBlur
        guard fontChanged || colorChanged || blurChanged || textStorage?.length == 0 else { return }

        currentFont = font
        currentColor = color
        currentShadowBlur = shadowBlur

        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
        shadow.shadowBlurRadius = shadowBlur
        shadow.shadowOffset = .zero

        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .shadow: shadow,
        ]
        self.font = font
        self.textColor = color
        self.insertionPointColor = color
        self.typingAttributes = attributes

        if let storage = textStorage, storage.length > 0 {
            let selection = selectedRange()
            storage.beginEditing()
            storage.setAttributes(attributes, range: NSRange(location: 0, length: storage.length))
            storage.endEditing()
            setSelectedRange(selection)
        }

        if fontChanged {
            invalidateIntrinsicContentSize()
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !placeholder.isEmpty else { return }
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
        shadow.shadowBlurRadius = currentShadowBlur
        shadow.shadowOffset = .zero
        let attributes: [NSAttributedString.Key: Any] = [
            .font: currentFont,
            .foregroundColor: currentColor.withAlphaComponent(0.45),
            .shadow: shadow,
        ]
        (placeholder as NSString).draw(at: .zero, withAttributes: attributes)
    }

    /// Computes the exact unwrapped bounding size of `text` (or `placeholder` when empty) for `font`.
    static func measuredSize(text: String, placeholder: String, font: NSFont) -> CGSize {
        let content = text.isEmpty ? placeholder : text
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        let lines = content.split(separator: "\n", omittingEmptySubsequences: false)
        var maxLineWidth: CGFloat = 0
        for line in lines {
            let lineWidth = (String(line) as NSString).size(withAttributes: [.font: font]).width
            if lineWidth > maxLineWidth {
                maxLineWidth = lineWidth
            }
        }
        let width = max(ceil(maxLineWidth) + 12, 24)
        let height = max(ceil(CGFloat(max(lines.count, 1)) * lineHeight) + 2, lineHeight)
        return CGSize(width: width, height: height)
    }
}
