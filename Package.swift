// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Alfred",
    platforms: [.macOS(.v14)],
    // Only for the voice. Fixed version: LiveVoice.swift relies on where it keeps its models.
    dependencies: [.package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.8")],
    targets: [
        .target(name: "AlfredCore"),
        .executableTarget(name: "Alfred", dependencies: ["AlfredCore", .product(name: "FluidAudio", package: "FluidAudio")]),
        // Plain executable: XCTest is not available with Command Line Tools only.
        .executableTarget(name: "alfred-checks", dependencies: ["AlfredCore"]),
    ]
)
