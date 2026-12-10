// swift-tools-version: 5.9

import PackageDescription

var products: [Product] = []
var targets: [Target] = [
    .target(name: "CaptureCore"),
    .testTarget(name: "CaptureCoreTests", dependencies: ["CaptureCore"])
]

#if os(macOS)
products.append(.executable(name: "CaptureToDrive", targets: ["CaptureToDrive"]))
targets.append(.executableTarget(name: "CaptureToDrive", dependencies: ["CaptureCore"]))
#endif

let package = Package(
    name: "CaptureToDrive",
    platforms: [.macOS(.v13)],
    products: products,
    targets: targets
)
