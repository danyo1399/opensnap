import AppKit
import CoreGraphics
import OpenSnapCore
import XCTest
@testable import OpenSnapAnnotation

final class AnnotationShortcutTests: XCTestCase {
    private func makeImage(width: Int = 200, height: Int = 100) -> CGImage {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    @MainActor
    private func makeController() -> AnnotationEditorWindowController {
        AnnotationEditorWindowController(
            image: makeImage(),
            scale: 1,
            saveOptions: AnnotationEditorSaveOptions(
                fileURL: nil,
                directory: FileManager.default.temporaryDirectory,
                fileName: "test",
                format: .png,
                quality: 0.9
            ),
            onCopy: { _, _ in },
            onSaved: { _ in },
            onClose: { _ in }
        )
    }

    private func keyEvent(
        _ characters: String,
        modifiers: NSEvent.ModifierFlags = [],
        isARepeat: Bool = false,
        windowNumber: Int = 0
    ) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: 0,
            windowNumber: windowNumber,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: isARepeat,
            keyCode: 0
        ))
    }

    func testEveryShortcutHasAUniqueKey() {
        let keys = AnnotationEditorShortcut.allCases.map(\.key)
        XCTAssertEqual(Set(keys).count, keys.count, "every tool shortcut must use a distinct key")
        XCTAssertEqual(keys.count, AnnotationTool.allCases.count + 2)
    }

    func testMatchesEveryToolAndToolbarAction() {
        for tool in AnnotationTool.allCases {
            let key = String(tool.shortcutKey)
            XCTAssertEqual(AnnotationEditorShortcut.match(characters: key, modifiers: []), .tool(tool))
            XCTAssertEqual(
                AnnotationEditorShortcut.match(characters: key.uppercased(), modifiers: .capsLock),
                .tool(tool),
                "Caps Lock should still match \(tool)"
            )
            XCTAssertEqual(tool.helpText, "\(tool.title) (\(tool.shortcutDisplay))")
        }

        XCTAssertEqual(AnnotationEditorShortcut.match(characters: "i", modifiers: []), .addImage)
        XCTAssertEqual(AnnotationEditorShortcut.match(characters: "g", modifiers: []), .toggleBackground)
        XCTAssertNil(AnnotationEditorShortcut.match(characters: "z", modifiers: []))
        XCTAssertNil(AnnotationEditorShortcut.match(characters: "", modifiers: []))
        XCTAssertNil(AnnotationEditorShortcut.match(characters: "ab", modifiers: []))
        XCTAssertNil(AnnotationEditorShortcut.match(characters: nil, modifiers: []))
    }

    func testRejectsModifiedKeys() {
        let forbidden: [NSEvent.ModifierFlags] = [.command, .option, .control, .shift, [.command, .shift]]
        for modifiers in forbidden {
            XCTAssertNil(AnnotationEditorShortcut.match(characters: "c", modifiers: modifiers))
            XCTAssertNil(AnnotationEditorShortcut.match(characters: "s", modifiers: modifiers))
            XCTAssertNil(AnnotationEditorShortcut.match(characters: "a", modifiers: modifiers))
            XCTAssertNil(AnnotationEditorShortcut.match(characters: "i", modifiers: modifiers))
            XCTAssertNil(AnnotationEditorShortcut.match(characters: "g", modifiers: modifiers))
        }
    }

    @MainActor
    func testWindowSwitchesEveryToolViaKeyboard() throws {
        let controller = makeController()
        let window = try XCTUnwrap(controller.window)

        for tool in AnnotationTool.allCases {
            let event = try keyEvent(String(tool.shortcutKey), windowNumber: window.windowNumber)
            window.sendEvent(event)
            XCTAssertEqual(controller.model.tool, tool, "pressing \(tool.shortcutKey) should select \(tool)")
        }

        // Entering crop with 'c' and switching to another tool with its key leaves crop mode.
        window.sendEvent(try keyEvent("c", windowNumber: window.windowNumber))
        XCTAssertEqual(controller.model.tool, .crop)
        window.sendEvent(try keyEvent("a", windowNumber: window.windowNumber))
        XCTAssertEqual(controller.model.tool, .arrow)
    }

    @MainActor
    func testBackgroundShortcutTogglesAndIgnoresKeyRepeat() throws {
        let controller = makeController()
        let window = try XCTUnwrap(controller.window)
        XCTAssertFalse(controller.model.isBackgroundPanelShown)

        window.sendEvent(try keyEvent("g", windowNumber: window.windowNumber))
        XCTAssertTrue(controller.model.isBackgroundPanelShown)

        // Holding the key down should not flicker the panel closed.
        window.sendEvent(try keyEvent("g", isARepeat: true, windowNumber: window.windowNumber))
        XCTAssertTrue(controller.model.isBackgroundPanelShown)

        window.sendEvent(try keyEvent("g", windowNumber: window.windowNumber))
        XCTAssertFalse(controller.model.isBackgroundPanelShown)
    }

    @MainActor
    func testShortcutsAreIgnoredWhileTypingCanvasText() throws {
        let controller = makeController()
        let window = try XCTUnwrap(controller.window)

        controller.model.choose(.text)
        controller.model.dragChanged(start: CGPoint(x: 20, y: 20), current: CGPoint(x: 20, y: 20))
        controller.model.dragEnded(at: CGPoint(x: 20, y: 20))
        XCTAssertNotNil(controller.model.textEdit)

        XCTAssertFalse(controller.handleKeyDown(try keyEvent("r", windowNumber: window.windowNumber)))
        XCTAssertEqual(controller.model.tool, .text)
    }

    @MainActor
    func testShortcutsAreIgnoredWhenTextFieldHasFocus() throws {
        let controller = makeController()
        let window = try XCTUnwrap(controller.window)

        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 24))
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        container.addSubview(textView)
        window.contentView = container
        XCTAssertTrue(window.makeFirstResponder(textView))
        controller.model.choose(.arrow)

        window.sendEvent(try keyEvent("r", windowNumber: window.windowNumber))
        XCTAssertEqual(controller.model.tool, .arrow, "keys should go to the focused text view, not switch tools")
        XCTAssertEqual(textView.string, "r")
    }

    @MainActor
    func testShortcutsAreIgnoredWhileDraggingOrWithModifiers() throws {
        let controller = makeController()
        let window = try XCTUnwrap(controller.window)
        controller.model.choose(.arrow)

        // Modified key (e.g. ⌘C) must not switch to Crop.
        XCTAssertFalse(controller.handleKeyDown(try keyEvent("c", modifiers: .command, windowNumber: window.windowNumber)))
        XCTAssertEqual(controller.model.tool, .arrow)

        // Mid-drag must not switch tools.
        controller.model.dragChanged(start: CGPoint(x: 10, y: 10), current: CGPoint(x: 50, y: 50))
        XCTAssertTrue(controller.model.isDragging)
        XCTAssertFalse(controller.handleKeyDown(try keyEvent("r", windowNumber: window.windowNumber)))
        XCTAssertEqual(controller.model.tool, .arrow)
        controller.model.dragEnded(at: CGPoint(x: 50, y: 50))
    }
}
