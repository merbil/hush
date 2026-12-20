// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Hush",
    platforms: [.macOS(.v14)],
    targets: [
        // Display on/off, primary display and arrangement. Shared by the app and the CLI.
        .target(name: "HushCore", path: "Sources/HushCore"),
        .executableTarget(name: "Hush", dependencies: ["HushCore"], path: "Sources/Hush"),
        // Test tool: list displays, turn them off and on, set a monitor's volume.
        .executableTarget(name: "hushctl", dependencies: ["HushCore"], path: "Sources/hushctl"),
        // Runs against made-up displays, so it never touches the real ones.
        .testTarget(name: "HushCoreTests", dependencies: ["HushCore"], path: "Tests/HushCoreTests"),
        .testTarget(name: "HushTests", dependencies: ["Hush"], path: "Tests/HushTests"),
    ]
)
