import XCTest
@testable import OpenSnapCore

final class KeystrokeTests: XCTestCase {
    private func key(_ typed: String, base: String? = nil, _ modifiers: KeyModifiers = []) -> Keystroke {
        Keystroke(keyCode: 0, typedCharacters: typed, baseCharacters: base ?? typed, modifiers: modifiers)!
    }

    private func special(_ keyCode: Int, _ modifiers: KeyModifiers = []) -> Keystroke {
        Keystroke(keyCode: keyCode, typedCharacters: nil, baseCharacters: nil, modifiers: modifiers)!
    }

    func testLabels() {
        XCTAssertEqual(key("$", base: "4", [.shift, .command]).label, "⇧⌘4")
        XCTAssertEqual(key("c", [.command]).label, "⌘C")
        XCTAssertEqual(key("A", base: "a", [.shift]).label, "A")
        XCTAssertEqual(special(0x35).label, "⎋")
        XCTAssertEqual(special(0x31, [.control]).label, "⌃Space")
        XCTAssertEqual(special(0x7B, [.option, .command]).label, "⌥⌘←")
        XCTAssertEqual(KeyModifiers([.command, .shift, .option, .control]).symbols, "⌃⌥⇧⌘")
    }

    func testControlCharactersFallBackToTheBaseKey() {
        // ⌃C types U+0003; the label should still read ⌃C.
        let stroke = Keystroke(keyCode: 8, typedCharacters: "\u{3}", baseCharacters: "c", modifiers: [.control])
        XCTAssertEqual(stroke?.label, "⌃C")
        XCTAssertNil(Keystroke(keyCode: 0, typedCharacters: "", baseCharacters: "", modifiers: []))
    }

    func testTypingJoinsIntoOneLine() {
        var display = KeystrokeDisplay()
        for (index, letter) in ["h", "i"].enumerated() {
            display.record(key(letter), at: Double(index) * 0.2)
        }
        display.record(special(0x31), at: 0.4)
        display.record(key("Y", base: "y", [.shift]), at: 0.6)
        XCTAssertEqual(display.visibleText(at: 0.6), "hi Y")
    }

    func testPauseStartsANewLine() {
        var display = KeystrokeDisplay()
        display.record(key("a"), at: 0)
        display.record(key("b"), at: 5)
        XCTAssertEqual(display.text, "b")
    }

    func testShortcutReplacesTypingAndCountsRepeats() {
        var display = KeystrokeDisplay()
        display.record(key("a"), at: 0)
        display.record(key("z", [.command]), at: 0.1)
        XCTAssertEqual(display.text, "⌘Z")
        display.record(key("z", [.command]), at: 0.3)
        display.record(key("z", [.command]), at: 0.5)
        XCTAssertEqual(display.text, "⌘Z ×3")
        display.record(key("z", [.command]), at: 10)
        XCTAssertEqual(display.text, "⌘Z")
    }

    func testDeleteAndReturnWhileTyping() {
        var display = KeystrokeDisplay()
        display.record(key("a"), at: 0)
        display.record(key("b"), at: 0.1)
        display.record(special(0x33), at: 0.2)
        XCTAssertEqual(display.text, "a")
        display.record(special(0x24), at: 0.3)
        XCTAssertEqual(display.text, "a ↩")
        display.record(key("c"), at: 0.4)
        XCTAssertEqual(display.text, "c")
        display.record(special(0x33), at: 0.5)
        XCTAssertEqual(display.text, "⌫")
    }

    func testLoneSpaceIsNamed() {
        var display = KeystrokeDisplay()
        display.record(special(0x31), at: 0)
        XCTAssertEqual(display.text, "Space")
    }

    func testShortcutsOnlyFilter() {
        var display = KeystrokeDisplay(filter: .shortcutsOnly)
        XCTAssertFalse(display.record(key("a"), at: 0))
        XCTAssertFalse(display.record(special(0x24), at: 0))
        XCTAssertNil(display.visibleText(at: 0))
        XCTAssertTrue(display.record(key("s", [.command]), at: 1))
        XCTAssertEqual(display.visibleText(at: 1), "⌘S")
    }

    func testHidesAfterVisibleDuration() {
        var display = KeystrokeDisplay()
        display.record(key("a"), at: 10)
        XCTAssertEqual(display.visibleText(at: 9.9 + KeystrokeDisplay.visibleDuration), "a")
        XCTAssertNil(display.visibleText(at: 10.1 + KeystrokeDisplay.visibleDuration))
    }

    func testLongTypingKeepsTheEnd() {
        var display = KeystrokeDisplay()
        for index in 0..<60 {
            display.record(key(String(index % 10)), at: Double(index) * 0.05)
        }
        XCTAssertEqual(display.text.count, KeystrokeDisplay.maxCharacters)
        XCTAssertTrue(display.text.hasPrefix("…"))
        XCTAssertTrue(display.text.hasSuffix("789"))
    }
}
