// swift-tools-version: 6.2
import PackageDescription

// Move generation and PGN parsing run on the whole library in tests; unoptimised they starve every timing window.
let fast: [SwiftSetting] = [.unsafeFlags(["-O"], .when(configuration: .debug))]

let package = Package(
    name: "Bedford",
    platforms: [.macOS(.v26), .iOS(.v18)],
    products: [
        .executable(name: "Bedford", targets: ["Bedford"]),
        .library(name: "BedfordCore", targets: ["Rules", "Design", "FairPlay", "Lichess", "Game", "Review", "Journeys", "Telemetry"]),
    ],
    dependencies: [
        .package(url: "https://github.com/PostHog/posthog-ios.git", from: "3.59.3"),
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.10.1"),
    ],
    targets: [
        .target(name: "ChessCore", path: "Vendor/ChessCore/Sources", swiftSettings: fast),
        .target(name: "Rules", dependencies: ["ChessCore"], swiftSettings: fast),
        .target(name: "Design"),
        .target(name: "FairPlay", dependencies: ["Rules"]),
        .target(name: "Lichess"),
        .target(name: "Game", dependencies: ["Rules", "Lichess", "FairPlay"]),
        .target(name: "Review", dependencies: ["Rules", "FairPlay"], resources: [.copy("Resources/Library"), .copy("Resources/Puzzles"), .copy("Resources/Openings")]),
        .target(name: "Board", dependencies: ["Rules", "Design"]),
        .target(name: "Fathom", path: "Vendor/Fathom/Sources", exclude: ["tbchess.c"]),
        .target(name: "Journeys", dependencies: ["Review", "Rules", "Fathom"], resources: [.copy("Resources/Puzzles"), .copy("Resources/Tables")]),
        .target(name: "Telemetry", dependencies: ["Game", .product(name: "PostHog", package: "posthog-ios")]),
        .target(
            name: "BedfordApp",
            dependencies: [
                "Rules", "Design", "FairPlay", "Lichess", "Game", "Review", "Board", "Journeys", "Telemetry",
                .product(name: "Sparkle", package: "Sparkle", condition: .when(platforms: [.macOS])),
            ],
            path: "Sources/Bedford",
            resources: [.copy("Resources/Clips"), .copy("Resources/AppIcons"), .copy("Resources/Splash")]
        ),
        .executableTarget(name: "Bedford", dependencies: ["BedfordApp"], path: "Sources/BedfordMain"),
        .executableTarget(name: "BoardSnap", dependencies: ["Board", "Design", "Rules"]),
        .testTarget(name: "RulesTests", dependencies: ["Rules"]),
        .testTarget(name: "DesignTests", dependencies: ["Design"]),
        .testTarget(name: "FairPlayTests", dependencies: ["FairPlay", "Rules"]),
        .testTarget(name: "LichessTests", dependencies: ["Lichess"], exclude: ["Fixtures"]),
        .testTarget(name: "GameTests", dependencies: ["Game", "Rules", "Lichess", "FairPlay"], exclude: ["Fixtures"]),
        .testTarget(name: "ReviewTests", dependencies: ["Review", "FairPlay", "Rules"]),
        .testTarget(name: "BoardTests", dependencies: ["Board", "Rules"]),
        .testTarget(name: "JourneysTests", dependencies: ["Journeys", "Review", "Rules", "Fathom"]),
        .testTarget(
            name: "BedfordTests",
            dependencies: ["BedfordApp", "Rules", "Lichess", "Game", "FairPlay", "Review", "Board"],
            exclude: ["Fixtures"]
        ),
    ]
)
