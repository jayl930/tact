// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TactKit",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "TactCore", targets: ["TactCore"]),
        .library(name: "TactAudio", targets: ["TactAudio"]),
        .library(name: "TactEngineKit", targets: ["TactEngineKit"]),
        .library(name: "DesignSystem", targets: ["DesignSystem"]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift", exact: "7.12.1"),
    ],
    targets: [
        // Shared with the XPC helper: job/result types, engine protocols, pure pipeline, XPC client.
        .target(name: "TactEngineKit"),
        // Library, queue policy, recording flow, transcript rendering. No audio, no UI.
        .target(
            name: "TactCore",
            dependencies: ["TactEngineKit", .product(name: "GRDB", package: "GRDB.swift")]
        ),
        // Mic + system audio capture, track writing and playback. Does not know about TactCore.
        .target(name: "TactAudio", dependencies: ["TactAudioObjC"]),
        // The one audio call that has to be made in Objective-C, where its exception can be caught.
        .target(name: "TactAudioObjC"),
        // Colors, spacing, motion and small views shared by popover and window.
        .target(name: "DesignSystem"),
        // QA harness (scripts/qa): queue files into a scratch library and dump the results.
        .executableTarget(
            name: "tact-qa",
            dependencies: ["TactCore", .product(name: "GRDB", package: "GRDB.swift")]
        ),
        .testTarget(name: "TactEngineKitTests", dependencies: ["TactEngineKit"]),
        .testTarget(name: "TactCoreTests", dependencies: ["TactCore"]),
        .testTarget(name: "TactAudioTests", dependencies: ["TactAudio", "TactAudioObjC"]),
        .testTarget(name: "DesignSystemTests", dependencies: ["DesignSystem"]),
    ]
)
