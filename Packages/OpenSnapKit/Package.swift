// swift-tools-version: 5.10
import PackageDescription

// OpenSnapCore is plain Foundation and also builds on Linux, so the model/logic layer can be
// tested anywhere. Everything else depends on macOS frameworks (AppKit, ScreenCaptureKit, ...).

var products: [Product] = [
    .library(name: "OpenSnapCore", targets: ["OpenSnapCore"]),
]

var targets: [Target] = [
    .target(name: "OpenSnapCore"),
    .testTarget(name: "OpenSnapCoreTests", dependencies: ["OpenSnapCore"]),
]

#if os(macOS)
products += [
    .library(name: "OpenSnapPlatform", targets: ["OpenSnapPlatform"]),
    .library(name: "OpenSnapCapture", targets: ["OpenSnapCapture"]),
    .library(name: "OpenSnapRecording", targets: ["OpenSnapRecording"]),
    .library(name: "OpenSnapAnnotation", targets: ["OpenSnapAnnotation"]),
]

targets += [
    .target(name: "OpenSnapPlatform", dependencies: ["OpenSnapCore"]),
    .target(name: "OpenSnapCapture", dependencies: ["OpenSnapCore", "OpenSnapPlatform"]),
    .target(name: "OpenSnapRecording", dependencies: ["OpenSnapCore"]),
    .target(name: "OpenSnapAnnotation", dependencies: ["OpenSnapCore", "OpenSnapPlatform"]),
    .testTarget(name: "OpenSnapAnnotationTests", dependencies: ["OpenSnapAnnotation", "OpenSnapPlatform"]),
    .testTarget(name: "OpenSnapPlatformTests", dependencies: ["OpenSnapPlatform"]),
]
#endif

let package = Package(
    name: "OpenSnapKit",
    platforms: [.macOS(.v14)],
    products: products,
    targets: targets
)
