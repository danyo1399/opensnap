import Foundation
#if canImport(CoreGraphics)
import CoreGraphics // CGSize/CGFloat on Darwin (Foundation provides them on Linux)
#endif

/// How the editor scales the image. `1` shows the image at its point size (100%).
public enum ZoomLevel: Equatable, Sendable {
    /// Fit the window, but never enlarge past 100%.
    case fit
    case fixed(Double)

    /// The fixed levels offered by the zoom menu and stepped through by zoom in / out.
    public static let steps: [Double] = [0.25, 0.33, 0.5, 0.67, 0.75, 1, 1.25, 1.5, 2, 3, 4, 6, 8]

    /// Scale that fits `content` (points) inside `available` (points), capped at 100%.
    public static func fitScale(content: CGSize, available: CGSize) -> Double {
        guard content.width > 0, content.height > 0, available.width > 0, available.height > 0 else { return 1 }
        return min(1, Double(min(available.width / content.width, available.height / content.height)))
    }

    /// The scale to use, given what `.fit` would resolve to.
    public func scale(fitScale: Double) -> Double {
        switch self {
        case .fit: fitScale
        case let .fixed(value): value
        }
    }

    /// The next step above `current`.
    public static func zoomedIn(from current: Double) -> ZoomLevel {
        .fixed(steps.first { $0 > current + 0.001 } ?? steps.last!)
    }

    /// The next step below `current`.
    public static func zoomedOut(from current: Double) -> ZoomLevel {
        .fixed(steps.last { $0 < current - 0.001 } ?? steps.first!)
    }

    /// "68%"-style label.
    public static func percentLabel(_ scale: Double) -> String {
        "\(Int((scale * 100).rounded()))%"
    }
}
