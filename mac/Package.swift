// swift-tools-version: 6.2
import PackageDescription

let settings: [SwiftSetting] = [
    .defaultIsolation(MainActor.self),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("InferIsolatedConformances"),
]

let package = Package(
    name: "GrosView",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "GrosView", swiftSettings: settings),
        .testTarget(name: "GrosViewTests", dependencies: ["GrosView"], swiftSettings: settings),
    ]
)
