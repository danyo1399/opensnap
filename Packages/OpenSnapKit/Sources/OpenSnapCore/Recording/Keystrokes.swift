import Foundation

/// Modifier keys held during a key press.
public struct KeyModifiers: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let control = KeyModifiers(rawValue: 1 << 0)
    public static let option = KeyModifiers(rawValue: 1 << 1)
    public static let shift = KeyModifiers(rawValue: 1 << 2)
    public static let command = KeyModifiers(rawValue: 1 << 3)

    /// Symbols in the order macOS menus use: ⌃⌥⇧⌘.
    public var symbols: String {
        var result = ""
        if contains(.control) { result += "⌃" }
        if contains(.option) { result += "⌥" }
        if contains(.shift) { result += "⇧" }
        if contains(.command) { result += "⌘" }
        return result
    }

    /// ⌃, ⌥ or ⌘ turn a key press into a shortcut. Shift alone is still typing.
    public var makesShortcut: Bool {
        !isDisjoint(with: [.control, .option, .command])
    }
}

/// Which key presses the recording overlay shows.
public enum KeystrokeFilter: String, Codable, CaseIterable, Sendable {
    /// Typing and shortcuts.
    case allKeys
    /// Only presses with ⌃, ⌥ or ⌘.
    case shortcutsOnly

    public var title: String {
        switch self {
        case .allKeys: "All keys"
        case .shortcutsOnly: "Shortcuts only"
        }
    }
}

/// One key press, reduced to what the keystroke overlay needs.
public struct Keystroke: Equatable, Sendable {
    public enum Key: Equatable, Sendable {
        /// A key that produces text. `typed` is the text with Shift applied ("A", "?"); `base` is the
        /// unmodified key ("a", "/"), used to label shortcuts.
        case character(typed: String, base: String)
        /// A key with a name or symbol of its own, e.g. "↩", "⎋", "F5", "Space".
        case special(String)
    }

    public var key: Key
    public var modifiers: KeyModifiers

    public init(key: Key, modifiers: KeyModifiers) {
        self.key = key
        self.modifiers = modifiers
    }

    /// Builds a keystroke from a macOS key event. `keyCode` is the virtual key code
    /// (`kVK_*` in Carbon's Events.h). Returns `nil` for presses there is nothing to show for,
    /// such as dead keys.
    public init?(keyCode: Int, typedCharacters: String?, baseCharacters: String?, modifiers: KeyModifiers) {
        if let name = Self.specialKeyNames[keyCode] {
            self.init(key: .special(name), modifiers: modifiers)
            return
        }
        let typed = Self.visible(typedCharacters)
        let base = Self.visible(baseCharacters) ?? typed
        guard let base else { return nil }
        self.init(key: .character(typed: typed ?? base, base: base), modifiers: modifiers)
    }

    /// Typing (rather than a shortcut or a special key), and the text it adds.
    public var typedText: String? {
        guard !modifiers.makesShortcut else { return nil }
        switch key {
        case let .character(typed, _): return typed
        case .special(Self.space): return " "
        case .special: return nil
        }
    }

    /// How the overlay labels the press on its own, e.g. "⇧⌘4", "⌘C", "⎋", "a".
    public var label: String {
        switch key {
        case let .character(typed, base):
            if modifiers.makesShortcut { return modifiers.symbols + base.uppercased() }
            return typed
        case let .special(name):
            return modifiers.symbols + name
        }
    }

    public var isShortcut: Bool { modifiers.makesShortcut }

    static let space = "Space"
    static let delete = "⌫"
    static let returnKey = "↩"

    /// Names for keys that don't type a visible character, by virtual key code.
    static let specialKeyNames: [Int: String] = [
        0x24: returnKey, 0x4C: "⌤", 0x30: "⇥", 0x31: space, 0x33: delete, 0x75: "⌦", 0x35: "⎋",
        0x7B: "←", 0x7C: "→", 0x7D: "↓", 0x7E: "↑",
        0x73: "↖", 0x77: "↘", 0x74: "⇞", 0x79: "⇟", 0x72: "Help", 0x47: "⌧",
        0x7A: "F1", 0x78: "F2", 0x63: "F3", 0x76: "F4", 0x60: "F5", 0x61: "F6", 0x62: "F7",
        0x64: "F8", 0x65: "F9", 0x6D: "F10", 0x67: "F11", 0x6F: "F12", 0x69: "F13", 0x6B: "F14",
        0x71: "F15", 0x6A: "F16", 0x40: "F17", 0x4F: "F18", 0x50: "F19", 0x5A: "F20",
    ]

    /// `nil` for empty strings and control characters (what ⌃-combinations type).
    private static func visible(_ characters: String?) -> String? {
        guard let characters, !characters.isEmpty else { return nil }
        let isControl = characters.unicodeScalars.allSatisfy { $0.value < 0x20 || $0.value == 0x7F }
        return isControl ? nil : characters
    }
}

/// What the keystroke overlay shows: one line that collects typing, or the last shortcut.
///
/// Consecutive typing joins into one line (so "hello" reads as a word, not five flashes). A shortcut
/// or special key replaces the line, and the same one pressed again counts up ("⌘Z ×3"). The line
/// disappears `visibleDuration` seconds after the last key. Times are seconds on any monotonic clock.
public struct KeystrokeDisplay: Equatable, Sendable {
    public var filter: KeystrokeFilter
    public private(set) var text = ""
    public private(set) var lastInput = -Double.infinity

    private var isTyping = false
    private var lastLabel = ""
    private var repeatCount = 0

    /// Typing paused longer than this starts a new line.
    public static let typingContinuation = 1.5
    public static let visibleDuration = 1.8
    public static let maxCharacters = 40

    public init(filter: KeystrokeFilter = .allKeys) {
        self.filter = filter
    }

    /// The text to show at `time`, or `nil` when the overlay should be hidden.
    public func visibleText(at time: Double) -> String? {
        guard !text.isEmpty, time - lastInput <= Self.visibleDuration else { return nil }
        return text
    }

    /// Adds a key press. Returns `false` if the filter ignores it.
    @discardableResult
    public mutating func record(_ keystroke: Keystroke, at time: Double) -> Bool {
        if filter == .shortcutsOnly, !keystroke.isShortcut { return false }
        let continues = time - lastInput <= Self.typingContinuation
        defer { lastInput = time }

        if isTyping, continues, keystroke.modifiers.isDisjoint(with: [.control, .option, .command]) {
            switch keystroke.key {
            case .special(Keystroke.delete):
                if !text.isEmpty { text.removeLast() }
                if text.isEmpty { showKey(keystroke, continues: false) }
                return true
            case .special(Keystroke.returnKey):
                setText(text + " ↩")
                isTyping = false
                return true
            default:
                break
            }
        }

        // A space on its own shows as "Space"; inside typing it is just a space.
        if let typed = keystroke.typedText, typed != " " || (isTyping && continues) {
            setText((isTyping && continues ? text : "") + typed)
            isTyping = true
            lastLabel = ""
            return true
        }

        showKey(keystroke, continues: continues)
        return true
    }

    private mutating func showKey(_ keystroke: Keystroke, continues: Bool) {
        let label = keystroke.label
        let repeats = continues && !isTyping && label == lastLabel
        repeatCount = repeats ? repeatCount + 1 : 1
        lastLabel = label
        isTyping = false
        setText(repeatCount > 1 ? "\(label) ×\(repeatCount)" : label)
    }

    private mutating func setText(_ value: String) {
        if value.count > Self.maxCharacters {
            text = "…" + value.suffix(Self.maxCharacters - 1)
        } else {
            text = value
        }
    }
}
