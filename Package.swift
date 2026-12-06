// swift-tools-version: 6.4

import PackageDescription

let package = Package(
    name: "chart-kit",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "ChartKitCore", targets: ["ChartKitCore"]),
        .library(name: "ChartKit", targets: ["ChartKit"]),
        .library(name: "BinanceMarketData", targets: ["BinanceMarketData"]),
        .library(name: "CoinbaseMarketData", targets: ["CoinbaseMarketData"]),
    ],
    dependencies: [
        .package(url: "https://github.com/pointfreeco/swift-snapshot-testing", from: "1.18.0"),
    ],
    targets: [
        .target(
            name: "ChartKitCore",
            swiftSettings: swiftSettings(isolatedToMainActor: false)
        ),
        .target(
            name: "ChartKit",
            dependencies: ["ChartKitCore"],
            // Must not be named "Resources": codesign rejects that folder at an iOS bundle root.
            resources: [.copy("Engine/Vela/Web")],
            swiftSettings: swiftSettings(isolatedToMainActor: true)
        ),
        .target(
            name: "MarketData",
            dependencies: ["ChartKitCore"],
            swiftSettings: swiftSettings(isolatedToMainActor: false)
        ),
        .target(
            name: "BinanceMarketData",
            dependencies: ["ChartKitCore", "MarketData"],
            swiftSettings: swiftSettings(isolatedToMainActor: false)
        ),
        .target(
            name: "ChartKitTestSupport",
            dependencies: [
                "MarketData",
                .product(name: "InlineSnapshotTesting", package: "swift-snapshot-testing"),
            ],
            swiftSettings: swiftSettings(isolatedToMainActor: false)
        ),
        .target(
            name: "CoinbaseMarketData",
            dependencies: ["ChartKitCore", "MarketData"],
            swiftSettings: swiftSettings(isolatedToMainActor: false)
        ),
        .testTarget(
            name: "CoinbaseMarketDataTests",
            dependencies: ["CoinbaseMarketData", "ChartKitTestSupport"],
            resources: [.copy("Fixtures")],
            swiftSettings: swiftSettings(isolatedToMainActor: false)
        ),
        .testTarget(
            name: "ChartKitCoreTests",
            dependencies: ["ChartKitCore"],
            swiftSettings: swiftSettings(isolatedToMainActor: false)
        ),
        .testTarget(
            name: "MarketDataTests",
            dependencies: ["MarketData", "ChartKitTestSupport"],
            swiftSettings: swiftSettings(isolatedToMainActor: false)
        ),
        .testTarget(
            name: "BinanceMarketDataTests",
            dependencies: ["BinanceMarketData", "MarketData", "ChartKitTestSupport"],
            resources: [.copy("Fixtures")],
            swiftSettings: swiftSettings(isolatedToMainActor: false)
        ),
        .testTarget(
            name: "ChartKitTests",
            dependencies: ["ChartKit", "ChartKitTestSupport"],
            swiftSettings: swiftSettings(isolatedToMainActor: true)
        ),
    ]
)

func swiftSettings(isolatedToMainActor: Bool) -> [SwiftSetting] {
    var settings: [SwiftSetting] = [
        .enableUpcomingFeature("ApproachableConcurrency"),
        .enableUpcomingFeature("InternalImportsByDefault"),
        .enableUpcomingFeature("MemberImportVisibility"),
        .enableUpcomingFeature("ExistentialAny"),
    ]
    if isolatedToMainActor {
        settings.append(.defaultIsolation(MainActor.self))
    }
    return settings
}
