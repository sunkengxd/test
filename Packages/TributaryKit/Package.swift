// swift-tools-version: 6.2
import PackageDescription

// Swift 5 language mode is used for targets that touch TDLibKit (whose generated
// types are not Sendable) and for UI targets; the pure domain module is Swift 6.
let lenient: [SwiftSetting] = [.swiftLanguageMode(.v5)]

let package = Package(
    name: "TributaryKit",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "TributaryModel", targets: ["TributaryModel"]),
        .library(name: "TributaryTelegram", targets: ["TributaryTelegram"]),
        .library(name: "TributaryData", targets: ["TributaryData"]),
        .library(name: "TributaryDesignSystem", targets: ["TributaryDesignSystem"]),
        .library(name: "TributaryUI", targets: ["TributaryUI"]),
        .library(name: "FeatureAuth", targets: ["FeatureAuth"]),
        .library(name: "FeatureSources", targets: ["FeatureSources"]),
        .library(name: "FeatureFeed", targets: ["FeatureFeed"]),
        .library(name: "FeatureComments", targets: ["FeatureComments"]),
        .library(name: "FeatureSettings", targets: ["FeatureSettings"]),
    ],
    dependencies: [
        .package(url: "https://github.com/Swiftgram/TDLibKit", exact: "1.5.2-tdlib-1.8.71-18f0716b"),
        // Animated (.tgs) stickers.
        .package(url: "https://github.com/airbnb/lottie-spm", from: "4.5.0"),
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
        .target(
            name: "TributaryUI",
            dependencies: ["TributaryModel", "TributaryDesignSystem", .product(name: "Lottie", package: "lottie-spm")],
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
    ]
)
