import CoreGraphics
import Foundation
import OpenSnapCore

/// Cache key combining a file's standardized URL and its filesystem modification date.
public struct CaptureThumbnailCacheKey: Hashable, Sendable {
    public let fileURL: URL
    public let modificationDate: Date

    public init(fileURL: URL, modificationDate: Date) {
        self.fileURL = fileURL.standardizedFileURL
        self.modificationDate = modificationDate
    }
}

/// In-memory LRU cache of asynchronously loaded menu thumbnails, keyed by file URL and modification date.
public actor CaptureThumbnailCache {
    public typealias Loader = @Sendable (URL, CaptureKind, CGSize) async -> CGImage?
    public typealias ModificationDateProvider = @Sendable (URL) -> Date?

    public let pixelSize: CGSize
    public let maxEntries: Int

    private let loader: Loader
    private let modificationDateProvider: ModificationDateProvider
    private var entries: [CaptureThumbnailCacheKey: CGImage] = [:]
    private var accessOrder: [CaptureThumbnailCacheKey] = []
    private var inFlight: [CaptureThumbnailCacheKey: Task<CGImage?, Never>] = [:]
    private var generation: UInt64 = 0

    public init(
        pixelSize: CGSize = CGSize(width: 48, height: 36),
        maxEntries: Int = 64,
        modificationDateProvider: @escaping ModificationDateProvider = { CaptureThumbnailCache.fileModificationDate(for: $0) },
        loader: @escaping Loader = { await CaptureMediaLoader.loadThumbnail(for: $0, kind: $1, pixelSize: $2) }
    ) {
        self.pixelSize = pixelSize
        self.maxEntries = max(1, maxEntries)
        self.modificationDateProvider = modificationDateProvider
        self.loader = loader
    }

    /// Returns a cached thumbnail for `fileURL`, or loads and caches it asynchronously.
    ///
    /// Returns `nil` when the file is missing or unreadable (or when `modificationDateProvider` returns `nil`).
    public func thumbnail(for fileURL: URL, kind: CaptureKind) async -> CGImage? {
        let standardizedURL = fileURL.standardizedFileURL
        guard let modificationDate = modificationDateProvider(standardizedURL) else {
            invalidate(fileURL: standardizedURL)
            return nil
        }

        let key = CaptureThumbnailCacheKey(fileURL: standardizedURL, modificationDate: modificationDate)
        if let cached = entries[key] {
            touch(key)
            return cached
        }

        invalidateOtherVersions(for: standardizedURL, keeping: key)

        if let existingTask = inFlight[key] {
            return await existingTask.value
        }

        let loadGeneration = generation
        let pixelSize = self.pixelSize
        let loader = self.loader
        let task = Task<CGImage?, Never> {
            await loader(standardizedURL, kind, pixelSize)
        }
        inFlight[key] = task

        let image = await task.value
        if inFlight[key] == task {
            inFlight.removeValue(forKey: key)
        }

        guard generation == loadGeneration else { return nil }
        if let image {
            insert(image, for: key)
        }
        return image
    }

    /// Removes all cached entries for `fileURL` regardless of modification date.
    public func invalidate(fileURL: URL) {
        let standardizedURL = fileURL.standardizedFileURL
        let staleKeys = entries.keys.filter { $0.fileURL == standardizedURL }
        for key in staleKeys {
            entries.removeValue(forKey: key)
            accessOrder.removeAll { $0 == key }
        }
    }

    /// Drops all cached thumbnails and cancels in-flight loads.
    public func clear() {
        generation &+= 1
        for task in inFlight.values {
            task.cancel()
        }
        inFlight.removeAll()
        entries.removeAll()
        accessOrder.removeAll()
    }

    public var cachedCount: Int {
        entries.count
    }

    public static func fileModificationDate(for fileURL: URL) -> Date? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL.path(percentEncoded: false))
        return attributes?[.modificationDate] as? Date
    }

    // MARK: - LRU helpers

    private func touch(_ key: CaptureThumbnailCacheKey) {
        accessOrder.removeAll { $0 == key }
        accessOrder.append(key)
    }

    private func insert(_ image: CGImage, for key: CaptureThumbnailCacheKey) {
        entries[key] = image
        touch(key)
        while entries.count > maxEntries, let oldest = accessOrder.first {
            accessOrder.removeFirst()
            entries.removeValue(forKey: oldest)
        }
    }

    private func invalidateOtherVersions(for standardizedURL: URL, keeping currentKey: CaptureThumbnailCacheKey) {
        let staleKeys = entries.keys.filter { $0.fileURL == standardizedURL && $0 != currentKey }
        for key in staleKeys {
            entries.removeValue(forKey: key)
            accessOrder.removeAll { $0 == key }
        }
    }
}
