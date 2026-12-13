// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Videoferry",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Videoferry", path: "Sources/Videoferry",
            linkerSettings: [.linkedFramework("AVKit"), .linkedFramework("Photos")]),
        .testTarget(name: "VideoferryTests", dependencies: ["Videoferry"], path: "Tests/VideoferryTests"),
    ]
)
