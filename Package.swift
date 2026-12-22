// swift-tools-version: 6.2
import PackageDescription
let v5: [SwiftSetting] = [.swiftLanguageMode(.v5)]
let package = Package(
    name: "SayPill", platforms: [.macOS(.v14)],
    // traits: [] leaves out the text-to-speech, speaker and prebuilt number-formatting parts.
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.8", traits: []),
        .package(url: "https://github.com/sparkle-project/Sparkle.git", exact: "2.11.0"),
    ],
    targets: [
        .target(name: "InputLink", swiftSettings: v5),
        .executableTarget(name: "SayPillInput", dependencies: ["InputLink"], swiftSettings: v5),
        .target(name: "SayPillKit", dependencies: ["InputLink", .product(name: "FluidAudio", package: "FluidAudio"), .product(name: "Sparkle", package: "Sparkle")], swiftSettings: v5),
        .executableTarget(name: "SayPill", dependencies: ["SayPillKit"], swiftSettings: v5),
        .executableTarget(name: "saypill-dev", dependencies: ["SayPillKit"], swiftSettings: v5),
        .testTarget(name: "SayPillKitTests", dependencies: ["SayPillKit", "InputLink"], swiftSettings: v5),
    ]
)
