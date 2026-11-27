import Foundation

/// Tracks pauses in a recording so media timestamps can be shifted to close the gaps.
///
/// Times are seconds on any monotonic clock (the recorder uses the host-time clock that
/// ScreenCaptureKit stamps its samples with; the HUD timer uses wall-clock seconds).
public struct PauseTimeline: Equatable, Sendable {
    private struct Pause: Equatable, Sendable {
        var start: Double
        var end: Double
    }

    private var pauses: [Pause] = []
    private var pausedSince: Double?

    public init() {}

    public var isPaused: Bool { pausedSince != nil }

    public mutating func pause(at time: Double) {
        guard pausedSince == nil else { return }
        pausedSince = time
    }

    public mutating func resume(at time: Double) {
        guard let start = pausedSince else { return }
        pausedSince = nil
        if time > start { pauses.append(Pause(start: start, end: time)) }
    }

    /// `time` with every earlier pause removed, or `nil` if `time` falls inside a pause (the
    /// sample should be dropped).
    public func adjustedTime(_ time: Double) -> Double? {
        if let pausedSince, time >= pausedSince { return nil }
        var offset = 0.0
        for pause in pauses {
            if time >= pause.end {
                offset += pause.end - pause.start
            } else if time >= pause.start {
                return nil
            }
        }
        return time - offset
    }

    /// Total paused time up to `now`, including a pause still in progress.
    public func pausedDuration(at now: Double) -> Double {
        let finished = pauses.reduce(0) { $0 + ($1.end - $1.start) }
        let current = pausedSince.map { max(0, now - $0) } ?? 0
        return finished + current
    }

    /// Recorded (unpaused) time between `start` and `now`.
    public func elapsed(since start: Double, at now: Double) -> Double {
        max(0, now - start - pausedDuration(at: now))
    }

    /// "m:ss", or "h:mm:ss" from an hour, for a recording timer.
    public static func formatted(_ seconds: Double) -> String {
        let total = Int(max(0, seconds).rounded(.down))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }
}
