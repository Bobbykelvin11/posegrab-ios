// swift-tools-version:5.9
// Lets CI run the scoring / pose / selection / rendering unit tests with `swift test` on macOS.
// The iOS app itself is built by XcodeGen + xcodebuild (Shared/Core is compiled straight into it).
import PackageDescription

let package = Package(
    name: "PoseGrabCore",
    platforms: [.macOS(.v13), .iOS(.v16)],
    targets: [
        .target(name: "PoseGrabCore", path: "Shared/Core"),
        .testTarget(name: "PoseGrabCoreTests", dependencies: ["PoseGrabCore"], path: "Tests/PoseGrabCoreTests"),
    ]
)
