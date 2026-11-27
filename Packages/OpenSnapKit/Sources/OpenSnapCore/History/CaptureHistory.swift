import Foundation

public struct CaptureRecord: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var date: Date
    public var kind: CaptureKind
    public var fileURL: URL

    public init(id: UUID = UUID(), date: Date = Date(), kind: CaptureKind, fileURL: URL) {
        self.id = id
        self.date = date
        self.kind = kind
        self.fileURL = fileURL
    }
}

/// Recently saved captures, newest first, persisted as JSON.
///
/// Not thread-safe; use it from one actor (the app uses the main actor).
public final class CaptureHistoryStore {
    public private(set) var records: [CaptureRecord] = []
    public var limit: Int {
        didSet { trim(); persist() }
    }

    private let fileURL: URL

    public init(fileURL: URL, limit: Int = 100) {
        self.fileURL = fileURL
        self.limit = limit
        load()
    }

    /// `~/Library/Application Support/OpenSnap/history.json`
    public static var defaultFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("OpenSnap", isDirectory: true).appendingPathComponent("history.json")
    }

    public func add(_ record: CaptureRecord) {
        records.removeAll { $0.fileURL == record.fileURL }
        records.insert(record, at: 0)
        trim()
        persist()
    }

    public func remove(id: UUID) {
        records.removeAll { $0.id == id }
        persist()
    }

    /// Drops entries whose files were deleted or moved.
    public func pruneMissingFiles(fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) {
        let before = records.count
        records.removeAll { !fileExists($0.fileURL) }
        if records.count != before { persist() }
    }

    public func clear() {
        records.removeAll()
        persist()
    }

    private func trim() {
        if records.count > max(limit, 0) {
            records.removeLast(records.count - max(limit, 0))
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        records = (try? decoder.decode([CaptureRecord].self, from: data)) ?? []
        trim()
    }

    private func persist() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try encoder.encode(records).write(to: fileURL, options: .atomic)
        } catch {
            // History is a convenience; failing to persist it must never break a capture.
        }
    }
}
