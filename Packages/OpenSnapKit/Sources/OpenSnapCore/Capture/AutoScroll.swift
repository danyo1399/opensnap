import Foundation

/// Decides how a scrolling capture auto-scrolls, and when it has reached the end.
///
/// The capture posts a scroll-wheel event every `tickInterval` and reports each frame's
/// `ScrollFrameResult` here. If the first movement goes up the page, the wheel direction is
/// reversed once (scroll-direction utilities can flip synthetic events). Auto-scroll ends when the
/// image hasn't grown for `idleTimeout` seconds: the bottom of the page, or content that won't move.
public struct AutoScroll: Equatable, Sendable {
    /// Seconds between scroll-wheel events.
    public static let tickInterval: TimeInterval = 1.0 / 30
    public static let defaultIdleTimeout: TimeInterval = 1.5

    /// Wheel delta per tick, in points, for a region `viewportHeight` points tall: about 0.9 region
    /// heights per second, which leaves plenty of overlap between frames.
    public static func step(forViewportHeight viewportHeight: Double) -> Int {
        min(40, max(4, Int((viewportHeight * 0.03).rounded())))
    }

    public let idleTimeout: TimeInterval
    /// Sign of the wheel delta that scrolls down the page. Negative is the macOS convention.
    public private(set) var direction: Int = -1
    private var lastProgress: TimeInterval
    /// Whether auto-scroll has moved the content down the page at all (some apps ignore synthetic
    /// scroll events).
    public private(set) var hasMovedDown = false
    private var hasReversed = false
    private var reachedLimit = false

    public init(startedAt time: TimeInterval, idleTimeout: TimeInterval = AutoScroll.defaultIdleTimeout) {
        lastProgress = time
        self.idleTimeout = idleTimeout
    }

    /// The wheel delta to post this tick.
    public func wheelDelta(forViewportHeight viewportHeight: Double) -> Int {
        direction * Self.step(forViewportHeight: viewportHeight)
    }

    public mutating func record(_ result: ScrollFrameResult, at time: TimeInterval) {
        switch result {
        case .started:
            lastProgress = time
        case let .scrolled(shift) where shift > 0:
            hasMovedDown = true
            lastProgress = time
        case let .scrolled(shift) where shift < 0:
            if !hasMovedDown, !hasReversed {
                hasReversed = true
                direction = -direction
                lastProgress = time
            }
        case .limitReached:
            reachedLimit = true
        case .scrolled, .unchanged, .lost, .sizeMismatch:
            break
        }
    }

    public func isFinished(at time: TimeInterval) -> Bool {
        reachedLimit || time - lastProgress >= idleTimeout
    }
}
