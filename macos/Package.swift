// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "CaptureToDrive",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "CaptureToDrive", targets: ["CaptureToDrive"])],
    targets: [
        .target(name: "CaptureCore"),
        .executableTarget(name: "CaptureToDrive", dependencies: ["CaptureCore"]),
        .testTarget(name: "CaptureCoreTests", dependencies: ["CaptureCore"])
    ]
)
