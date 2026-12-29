// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Bivouac",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "BivouacCore"),
        .executableTarget(name: "Bivouac", dependencies: ["BivouacCore"]),
        .testTarget(name: "BivouacCoreTests", dependencies: ["BivouacCore"]),
    ]
)
