import Foundation

/// Builds file names for new captures from a user-editable pattern.
///
/// Supported tokens:
/// - `{date}`  → `2026-11-27`
/// - `{time}`  → `20.15.03` (dots, because `:` is not allowed in Finder names)
/// - `{kind}`  → `Screenshot`, `Recording` or `GIF`
/// - `{timestamp}` → Unix time in seconds
public struct FileNameTemplate: Codable, Equatable, Sendable {
    public var pattern: String

    public init(pattern: String) {
        self.pattern = pattern
    }

    public static let `default` = FileNameTemplate(pattern: "OpenSnap {kind} {date} at {time}")

    public func fileName(for date: Date, kind: CaptureKind, timeZone: TimeZone = .current) -> String {
        let replacements: [String: String] = [
            "{date}": Self.format(date, "yyyy-MM-dd", timeZone),
            "{time}": Self.format(date, "HH.mm.ss", timeZone),
            "{kind}": kind.displayName,
            "{timestamp}": String(Int(date.timeIntervalSince1970)),
        ]
        var name = pattern
        for (token, value) in replacements {
            name = name.replacingOccurrences(of: token, with: value)
        }
        name = Self.sanitize(name)
        return name.isEmpty ? Self.sanitize(FileNameTemplate.default.fileName(for: date, kind: kind, timeZone: timeZone)) : name
    }

    /// Removes characters that are invalid or awkward in macOS file names.
    static func sanitize(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/:\\\u{0}").union(.newlines).union(.controlCharacters)
        let cleaned = name.unicodeScalars.map { invalid.contains($0) ? "-" : String($0) }.joined()
        var trimmed = cleaned.trimmingCharacters(in: .whitespaces)
        while trimmed.hasPrefix(".") { trimmed.removeFirst() } // avoid hidden files
        return trimmed
    }

    private static func format(_ date: Date, _ format: String, _ timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = format
        return formatter.string(from: date)
    }
}
