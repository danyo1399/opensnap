import Foundation

/// Persists `Preferences` in `UserDefaults` as a JSON blob.
///
/// Loading deep-merges the stored JSON over the JSON of `Preferences()`, so preferences written by
/// an older build (missing newer keys) still decode, and unknown keys are ignored.
public final class PreferencesStore {
    public static let storageKey = "preferences.v1"

    private let defaults: UserDefaults
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        encoder.outputFormatting = [.sortedKeys]
    }

    public func load() -> Preferences {
        guard let stored = defaults.data(forKey: Self.storageKey) else { return Preferences() }
        do {
            return try Self.decodeMerged(stored, decoder: decoder, encoder: encoder)
        } catch {
            return Preferences()
        }
    }

    public func save(_ preferences: Preferences) {
        guard let data = try? encoder.encode(preferences) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }

    public func reset() {
        defaults.removeObject(forKey: Self.storageKey)
    }

    static func decodeMerged(_ stored: Data, decoder: JSONDecoder, encoder: JSONEncoder) throws -> Preferences {
        let defaultsData = try encoder.encode(Preferences())
        guard
            let base = try JSONSerialization.jsonObject(with: defaultsData) as? [String: Any],
            let overlay = try JSONSerialization.jsonObject(with: stored) as? [String: Any]
        else { return Preferences() }
        let merged = deepMerge(base, overlay)
        let mergedData = try JSONSerialization.data(withJSONObject: merged)
        return try decoder.decode(Preferences.self, from: mergedData)
    }

    /// Values from `overlay` win, except nested dictionaries are merged recursively.
    /// Keys absent from `base` are dropped so stale preferences don't break decoding.
    static func deepMerge(_ base: [String: Any], _ overlay: [String: Any]) -> [String: Any] {
        var result = base
        for (key, value) in overlay {
            if let baseChild = base[key] as? [String: Any], let overlayChild = value as? [String: Any] {
                result[key] = deepMerge(baseChild, overlayChild)
            } else if base.keys.contains(key) || isOptionalKey(key) {
                result[key] = value
            }
        }
        return result
    }

    /// Optional properties whose default is `nil` are omitted from the encoded defaults,
    /// so they must be allowed through explicitly. Prefer non-optional properties with a
    /// sentinel value: an optional set back to `nil` is omitted when saving, which is only
    /// correct if `nil` is also its default.
    private static func isOptionalKey(_ key: String) -> Bool {
        ["saveDirectory"].contains(key)
    }
}
