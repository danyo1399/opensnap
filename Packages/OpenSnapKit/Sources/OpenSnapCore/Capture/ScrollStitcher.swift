import Foundation

/// A bitmap with 4 bytes per pixel and rows packed top to bottom (no row padding).
///
/// The stitcher only compares and copies whole pixels, so the channel order doesn't matter to it.
/// ScreenCaptureKit delivers BGRA.
public struct PixelImage: Equatable, Sendable {
    public static let bytesPerPixel = 4

    public let width: Int
    public let height: Int
    public let pixels: [UInt8]

    public init(width: Int, height: Int, pixels: [UInt8]) {
        precondition(width >= 0 && height >= 0 && pixels.count == width * height * Self.bytesPerPixel, "pixel count must match the size")
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    public var bytesPerRow: Int { width * Self.bytesPerPixel }

    /// The given rows as a new image.
    public func rows(_ range: Range<Int>) -> PixelImage {
        let range = range.clamped(to: 0..<height)
        return PixelImage(
            width: width,
            height: range.count,
            pixels: Array(pixels[range.lowerBound * bytesPerRow ..< range.upperBound * bytesPerRow])
        )
    }

    /// A nearest-neighbour copy scaled down to fit `maxWidth` × `maxHeight` (never scaled up).
    /// Cheap enough to call on a very tall image, since it only reads the pixels it keeps.
    public func downsampled(toFitWidth maxWidth: Int, height maxHeight: Int) -> PixelImage {
        guard width > 0, height > 0, maxWidth > 0, maxHeight > 0 else {
            return PixelImage(width: 0, height: 0, pixels: [])
        }
        let scale = min(1, Double(maxWidth) / Double(width), Double(maxHeight) / Double(height))
        let outWidth = max(1, min(maxWidth, Int((Double(width) * scale).rounded())))
        let outHeight = max(1, min(maxHeight, Int((Double(height) * scale).rounded())))
        if outWidth == width, outHeight == height { return self }

        let bpp = Self.bytesPerPixel
        var out = [UInt8](repeating: 0, count: outWidth * outHeight * bpp)
        let columns = (0..<outWidth).map { min(width - 1, ($0 * width + width / 2) / outWidth) }
        for y in 0..<outHeight {
            let sourceRow = min(height - 1, (y * height + height / 2) / outHeight) * bytesPerRow
            let destinationRow = y * outWidth * bpp
            for (x, column) in columns.enumerated() {
                let source = sourceRow + column * bpp
                let destination = destinationRow + x * bpp
                out[destination] = pixels[source]
                out[destination + 1] = pixels[source + 1]
                out[destination + 2] = pixels[source + 2]
                out[destination + 3] = pixels[source + 3]
            }
        }
        return PixelImage(width: outWidth, height: outHeight, pixels: out)
    }
}

/// What `ScrollStitcher.add(_:)` did with a frame.
public enum ScrollFrameResult: Equatable, Sendable {
    /// The first frame; it starts the image.
    case started
    /// Nothing moved (the frame may still differ, e.g. a blinking caret or an animation).
    case unchanged
    /// The content moved by this many pixel rows: positive when scrolling down the page (content
    /// moves up), negative when scrolling back up. New rows were added if the frame showed any.
    case scrolled(Int)
    /// The frame couldn't be lined up with the previous one (scrolled too far between frames, or
    /// the content changed too much). It was ignored; the next frame is compared with the same
    /// reference, so scrolling back a little recovers.
    case lost
    /// The image reached `Configuration.maximumHeight`; later frames are ignored.
    case limitReached
    /// The frame's size differs from the first frame's. It was ignored.
    case sizeMismatch
}

/// Builds one tall image from frames of a fixed screen region while its content scrolls.
///
/// Each frame is compared with the previous one to find how far the content moved. Rows are cut
/// into vertical bands and each band is hashed, so a scroll bar or a hover effect in one band
/// doesn't stop a row from matching. Rows that stay put at the top and bottom of the region
/// (sticky headers, toolbars, cookie bars, chat input fields) are treated as fixed: the header
/// appears once at the top of the image and the latest footer once at the bottom.
///
/// The image only grows downward. Scrolling back up over content that was already captured is
/// fine; content above the first frame is not added.
public struct ScrollStitcher: Sendable {
    public struct Configuration: Equatable, Sendable {
        /// Vertical bands each row is split into for matching.
        public var bandCount: Int = 8
        /// Fewest overlapping rows (in pixels) two frames need to be lined up.
        public var minimumOverlap: Int = 16
        /// Share of a row's bands that must match for the row to count as matching.
        public var rowMatchFraction: Double = 0.7
        /// Share of the overlapping rows that must match to accept a shift.
        public var overlapMatchFraction: Double = 0.85
        /// The image stops growing at this height, in pixels.
        public var maximumHeight: Int = 50_000
        /// Band hashes seen more often than this in a frame (repeated content like table stripes)
        /// don't vote for a shift; they would match almost anywhere.
        public var maximumRepeats: Int = 12

        public init() {}
    }

    public let configuration: Configuration
    public private(set) var width = 0
    /// Height of the frames, in pixels.
    public private(set) var frameHeight = 0
    /// Total shift since the first frame, in pixels (where the latest frame sits in the image).
    public private(set) var offset = 0
    public private(set) var hasReachedLimit = false

    private var canvas: [UInt8] = []
    private var reference: RowSignatures?
    /// Image rows above this are scrolled content; the rows below it are the latest fixed footer,
    /// which is replaced whenever new content is added.
    private var contentEnd = 0

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
    }

    /// Height of the stitched image so far, in pixels.
    public var height: Int {
        width == 0 ? 0 : canvas.count / (width * PixelImage.bytesPerPixel)
    }

    /// The stitched image, or `nil` before the first frame.
    public var image: PixelImage? {
        guard width > 0 else { return nil }
        return PixelImage(width: width, height: height, pixels: canvas)
    }

    @discardableResult
    public mutating func add(_ frame: PixelImage) -> ScrollFrameResult {
        guard frame.width > 0, frame.height > 0 else { return .sizeMismatch }
        guard let previous = reference else {
            start(with: frame)
            return .started
        }
        guard frame.width == width, frame.height == frameHeight else { return .sizeMismatch }
        guard !hasReachedLimit else { return .limitReached }

        let current = RowSignatures(frame, bandCount: configuration.bandCount)
        let rows = frame.height

        // Rows that didn't change at all, from the top and from the bottom: fixed header and footer.
        var header = 0
        while header < rows, current.rowEquals(header, previous, header) { header += 1 }
        if header == rows {
            reference = current
            return .unchanged
        }
        var footer = 0
        while footer < rows - header, current.rowEquals(rows - 1 - footer, previous, rows - 1 - footer) { footer += 1 }

        guard let shift = findShift(current, previous, content: header ..< rows - footer) else { return .lost }
        reference = current
        guard shift != 0 else { return .unchanged }

        append(frame, shift: shift, footer: footer)
        return hasReachedLimit ? .limitReached : .scrolled(shift)
    }

    // MARK: Stitching

    private mutating func start(with frame: PixelImage) {
        width = frame.width
        frameHeight = frame.height
        offset = 0
        canvas = []
        canvas.reserveCapacity(frame.pixels.count * 4)
        reference = RowSignatures(frame, bandCount: configuration.bandCount)
        appendRows(of: frame, from: 0)
        contentEnd = height
    }

    private mutating func append(_ frame: PixelImage, shift: Int, footer: Int) {
        // The footer rows didn't change between the two frames, so they were fixed in the
        // previous frame too. If that frame ends the image, its footer isn't content either (this
        // matters for the first frame, and for a footer that has just appeared).
        if offset + frame.height == height {
            contentEnd = min(contentEnd, height - footer)
        }
        let newOffset = offset + shift
        offset = newOffset
        let newContentEnd = newOffset + frame.height - footer
        // Only frames that reveal content below what's been captured add anything.
        guard newContentEnd > contentEnd else { return }

        // Drop the old footer, then add the newly revealed rows and this frame's footer.
        let bytesPerRow = width * PixelImage.bytesPerPixel
        canvas.removeSubrange(contentEnd * bytesPerRow ..< canvas.count)
        let firstNewRow = contentEnd - newOffset
        if firstNewRow < 0 {
            // A gap the frames never showed (only possible when the footer grew a lot between
            // frames). Butt the frame up against what's there and carry on from it.
            offset = contentEnd
        }
        appendRows(of: frame, from: max(0, firstNewRow))
        contentEnd = min(offset + frame.height - footer, height)
    }

    private mutating func appendRows(of frame: PixelImage, from firstRow: Int) {
        let available = max(0, configuration.maximumHeight - height)
        let rowCount = min(frame.height - firstRow, available)
        if rowCount < frame.height - firstRow { hasReachedLimit = true }
        guard rowCount > 0 else { return }
        let bytesPerRow = frame.bytesPerRow
        canvas.append(contentsOf: frame.pixels[firstRow * bytesPerRow ..< (firstRow + rowCount) * bytesPerRow])
    }

    // MARK: Matching

    /// How far `current` moved relative to `previous`, judged on the rows in `content`: a shift
    /// `d` means row `r` of `current` shows what row `r + d` of `previous` showed.
    private func findShift(_ current: RowSignatures, _ previous: RowSignatures, content: Range<Int>) -> Int? {
        let span = content.count
        let minimumOverlap = min(configuration.minimumOverlap, max(1, span / 2))
        guard span >= minimumOverlap else { return nil }
        let bands = current.bandCount

        // Index the previous frame's distinctive band hashes by row.
        var index: [UInt64: [Int]] = [:]
        index.reserveCapacity(span * bands)
        for row in content {
            for band in 0..<bands where !previous.isUniform(row, band) {
                index[previous.key(row, band), default: []].append(row)
            }
        }

        // Each matching band votes for the shift that lines it up.
        var votes = [Int](repeating: 0, count: 2 * span + 1)
        for row in content {
            for band in 0..<bands where !current.isUniform(row, band) {
                guard let rows = index[current.key(row, band)], rows.count <= configuration.maximumRepeats else { continue }
                for match in rows { votes[match - row + span] += 1 }
            }
        }

        let candidates = votes.indices
            .filter { votes[$0] > 0 }
            .sorted { votes[$0] > votes[$1] }
            .prefix(4)
            .map { $0 - span }

        var best: (shift: Int, score: Int)?
        for shift in candidates {
            guard let score = overlapScore(current, previous, content: content, shift: shift, minimumOverlap: minimumOverlap) else { continue }
            if best == nil || score > best!.score { best = (shift, score) }
        }
        return best?.shift
    }

    /// Matching rows if `shift` lines the frames up well enough, else `nil`.
    private func overlapScore(
        _ current: RowSignatures,
        _ previous: RowSignatures,
        content: Range<Int>,
        shift: Int,
        minimumOverlap: Int
    ) -> Int? {
        let overlap = max(content.lowerBound, content.lowerBound - shift) ..< min(content.upperBound, content.upperBound - shift)
        guard overlap.count >= minimumOverlap else { return nil }

        let bands = current.bandCount
        let bandsNeeded = Int((Double(bands) * configuration.rowMatchFraction).rounded(.up))
        var matchingRows = 0
        var distinctiveMatches = 0
        for row in overlap {
            var matching = 0
            for band in 0..<bands where current.hash(row, band) == previous.hash(row + shift, band) {
                matching += 1
                if !current.isUniform(row, band) { distinctiveMatches += 1 }
            }
            if matching >= bandsNeeded { matchingRows += 1 }
        }
        // Blank areas match at any shift, so some real content has to line up too.
        guard distinctiveMatches >= min(8, overlap.count),
              Double(matchingRows) >= Double(overlap.count) * configuration.overlapMatchFraction
        else { return nil }
        return matchingRows
    }
}

// MARK: - Row signatures

/// A hash per row and vertical band of a frame, plus whether the band is a single colour.
struct RowSignatures: Sendable {
    let height: Int
    let bandCount: Int
    private var hashes: [UInt64]
    private var uniform: [Bool]

    init(_ image: PixelImage, bandCount requested: Int) {
        let width = image.width
        let bands = max(1, min(requested, width))
        height = image.height
        bandCount = bands
        var hashes = [UInt64](repeating: 0, count: image.height * bands)
        var uniform = [Bool](repeating: false, count: image.height * bands)
        let bounds = (0...bands).map { $0 * width / bands }
        let bytesPerRow = image.bytesPerRow

        image.pixels.withUnsafeBytes { raw in
            for row in 0..<image.height {
                let rowStart = row * bytesPerRow
                for band in 0..<bands {
                    let start = rowStart + bounds[band] * PixelImage.bytesPerPixel
                    let end = rowStart + bounds[band + 1] * PixelImage.bytesPerPixel
                    let first = raw.loadUnaligned(fromByteOffset: start, as: UInt32.self)
                    var hash: UInt64 = 0xCBF2_9CE4_8422_2325 ^ UInt64(band)
                    var same = true
                    var byte = start
                    while byte < end {
                        let pixel = raw.loadUnaligned(fromByteOffset: byte, as: UInt32.self)
                        same = same && pixel == first
                        hash = (hash ^ UInt64(pixel)) &* 0x0000_0100_0000_01B3
                        byte += PixelImage.bytesPerPixel
                    }
                    hashes[row * bands + band] = Self.mix(hash)
                    uniform[row * bands + band] = same
                }
            }
        }
        self.hashes = hashes
        self.uniform = uniform
    }

    func hash(_ row: Int, _ band: Int) -> UInt64 { hashes[row * bandCount + band] }

    func isUniform(_ row: Int, _ band: Int) -> Bool { uniform[row * bandCount + band] }

    /// A dictionary key for a band's content that also tells bands apart.
    func key(_ row: Int, _ band: Int) -> UInt64 { hash(row, band) &+ UInt64(band) &* 0x9E37_79B9_7F4A_7C15 }

    func rowEquals(_ row: Int, _ other: RowSignatures, _ otherRow: Int) -> Bool {
        let a = row * bandCount
        let b = otherRow * other.bandCount
        for band in 0..<bandCount where hashes[a + band] != other.hashes[b + band] { return false }
        return true
    }

    /// SplitMix64 finaliser, so similar rows get unrelated keys.
    private static func mix(_ value: UInt64) -> UInt64 {
        var z = value &+ 0x9E37_79B9_7F4A_7C15
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
