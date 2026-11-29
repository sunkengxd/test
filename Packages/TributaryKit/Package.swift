// swift-tools-version: 6.2
import Foundation
import PackageDescription

// Swift 5 language mode is used for targets that touch TDLibKit (whose generated
// types are not Sendable) and for UI targets; the pure domain module is Swift 6.
let lenient: [SwiftSetting] = [.swiftLanguageMode(.v5)]

// libvpx (VP9 video stickers) is a prebuilt XCFramework made by scripts/build-libvpx.sh. When it
// hasn't been built yet, everything still compiles and video stickers fall back to stills.
let packageDirectory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let hasVPX = FileManager.default.fileExists(
    atPath: packageDirectory.appendingPathComponent("Vendor/VPX.xcframework").path
)

var animationDependencies: [Target.Dependency] = ["TributaryModel", "RLottie"]
var animationSettings = lenient
var vpxTargets: [Target] = []
if hasVPX {
    animationDependencies.append("CVPXShim")
    animationSettings.append(.define("TRIBUTARY_VPX"))
    vpxTargets = [
        .binaryTarget(name: "VPX", path: "Vendor/VPX.xcframework"),
        .target(name: "CVPXShim", dependencies: ["VPX"]),
    ]
}

let package = Package(
    name: "TributaryKit",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "TributaryModel", targets: ["TributaryModel"]),
        .library(name: "TributaryTelegram", targets: ["TributaryTelegram"]),
        .library(name: "TributaryData", targets: ["TributaryData"]),
        .library(name: "TributaryDesignSystem", targets: ["TributaryDesignSystem"]),
        .library(name: "TributaryAnimation", targets: ["TributaryAnimation"]),
        .library(name: "TributaryUI", targets: ["TributaryUI"]),
        .library(name: "FeatureAuth", targets: ["FeatureAuth"]),
        .library(name: "FeatureSources", targets: ["FeatureSources"]),
        .library(name: "FeatureFeed", targets: ["FeatureFeed"]),
        .library(name: "FeatureComments", targets: ["FeatureComments"]),
        .library(name: "FeatureSettings", targets: ["FeatureSettings"]),
    ],
    dependencies: [
        .package(url: "https://github.com/Swiftgram/TDLibKit", exact: "1.5.2-tdlib-1.8.71-18f0716b"),
    ],
    targets: [
        // Core
        .target(name: "TributaryModel"),
        .target(
            name: "TributaryTelegram",
            dependencies: ["TributaryModel", .product(name: "TDLibKit", package: "TDLibKit")],
            swiftSettings: lenient
        ),
        .target(
            name: "TributaryData",
            dependencies: ["TributaryModel", "TributaryTelegram", .product(name: "TDLibKit", package: "TDLibKit")],
            swiftSettings: lenient
        ),
        .target(name: "TributaryDesignSystem", swiftSettings: lenient),

        // Animated stickers & emoji: decoders, frame cache, display-link driven layers.
        .target(
            name: "RLottie",
            path: "Vendor/rlottie",
            exclude: ["COPYING", "licenses", "VENDORED.md"],
            sources: ["src"],
            publicHeadersPath: "inc",
            cxxSettings: [
                .headerSearchPath("config"),
                .headerSearchPath("inc"),
                .headerSearchPath("src/vector"),
                .headerSearchPath("src/vector/freetype"),
                .headerSearchPath("src/vector/pixman"),
                .headerSearchPath("src/vector/stb"),
                .headerSearchPath("src/lottie"),
                .headerSearchPath("src/lottie/zip"),
                .headerSearchPath("src/binding/c"),
                .define("RLOTTIE_BUILD"),
            ]
        ),
        .target(name: "TributaryAnimation", dependencies: animationDependencies, swiftSettings: animationSettings),

        .target(
            name: "TributaryUI",
            dependencies: ["TributaryModel", "TributaryDesignSystem", "TributaryAnimation"],
            swiftSettings: lenient
        ),

        // Features
        .target(name: "FeatureAuth", dependencies: ["TributaryData", "TributaryUI", "TributaryDesignSystem"], swiftSettings: lenient),
        .target(name: "FeatureSources", dependencies: ["TributaryData", "TributaryUI", "TributaryDesignSystem"], swiftSettings: lenient),
        .target(name: "FeatureFeed", dependencies: ["TributaryData", "TributaryUI", "TributaryDesignSystem"], swiftSettings: lenient),
        .target(name: "FeatureComments", dependencies: ["TributaryData", "TributaryUI", "TributaryDesignSystem"], swiftSettings: lenient),
        .target(name: "FeatureSettings", dependencies: ["TributaryUI", "TributaryDesignSystem"], swiftSettings: lenient),

        // Tests
        .testTarget(name: "TributaryDataTests", dependencies: ["TributaryData", "TributaryModel"]),
        .testTarget(name: "TributaryAnimationTests", dependencies: ["TributaryAnimation"]),
    ] + vpxTargets,
    cxxLanguageStandard: .cxx14
)
