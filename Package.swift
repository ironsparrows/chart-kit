// swift-tools-version: 6.4

import PackageDescription

let package = Package(
    name: "chart-kit",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "ChartKit", targets: ["ChartKit"]),
    ],
    dependencies: [
        .package(url: "https://github.com/pointfreeco/swift-snapshot-testing", from: "1.18.0"),
    ],
    targets: [
        .target(
            name: "ChartKit",
            // Must not be named "Resources": codesign rejects that folder at an iOS bundle root.
            resources: [.copy("Engine/Vela/Web")],
            swiftSettings: [
                .enableUpcomingFeature("ApproachableConcurrency"),
                .enableUpcomingFeature("InternalImportsByDefault"),
                .enableUpcomingFeature("MemberImportVisibility"),
                .enableUpcomingFeature("ExistentialAny"),
            ]
        ),
        .testTarget(
            name: "ChartKitTests",
            dependencies: [
                "ChartKit",
                .product(name: "InlineSnapshotTesting", package: "swift-snapshot-testing"),
            ],
            swiftSettings: [
                .enableUpcomingFeature("ApproachableConcurrency"),
                .enableUpcomingFeature("InternalImportsByDefault"),
                .enableUpcomingFeature("MemberImportVisibility"),
                .enableUpcomingFeature("ExistentialAny"),
            ]
        ),
    ]
)
