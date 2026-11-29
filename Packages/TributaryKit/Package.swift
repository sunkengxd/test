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
        // libvpx's VP9 decoder (portable C, generated generic config) plus a tiny C facade. See
        // Vendor/libvpx/VENDORED.md; scripts/update-libvpx.sh regenerates it for a new libvpx release.
        .target(
            name: "CVPX",
            path: "Vendor/libvpx",
            exclude: ["LICENSE", "PATENTS", "AUTHORS", "VENDORED.md"],
            publicHeadersPath: "shim/include",
            cSettings: [
                .headerSearchPath("."),
                .headerSearchPath("config"),
                .define("NDEBUG", .when(configuration: .release)),
                .unsafeFlags(["-w"]), // third-party code: don't flood the build log with its warnings
            ]
        ),
        .target(name: "TributaryAnimation", dependencies: ["TributaryModel", "RLottie", "CVPX"], swiftSettings: lenient),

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
        .testTarget(name: "TributaryAnimationTests", dependencies: ["TributaryAnimation"], resources: [.copy("Fixtures")]),
    ],
    cxxLanguageStandard: .cxx14
)
