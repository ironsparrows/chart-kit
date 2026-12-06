// swift-tools-version: 6.4

import PackageDescription

let package = Package(
    name: "chart-kit",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "ChartKitCore", targets: ["ChartKitCore"]),
        .library(name: "ChartKit", targets: ["ChartKit"]),
    ],
    targets: [
        .target(
            name: "ChartKitCore",
            swiftSettings: swiftSettings(isolatedToMainActor: false)
        ),
        .target(
            name: "ChartKit",
            dependencies: ["ChartKitCore"],
            swiftSettings: swiftSettings(isolatedToMainActor: true)
        ),
        .testTarget(
            name: "ChartKitCoreTests",
            dependencies: ["ChartKitCore"],
            swiftSettings: swiftSettings(isolatedToMainActor: false)
        ),
        .testTarget(
            name: "ChartKitTests",
            dependencies: ["ChartKit"],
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
