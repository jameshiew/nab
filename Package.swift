// swift-tools-version: 6.2

import PackageDescription

let approachableConcurrency: [SwiftSetting] = [
    .enableUpcomingFeature("InferIsolatedConformances"),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
]

let package = Package(
    name: "Nab",
    platforms: [.macOS("27.3.1")],
    products: [
        .executable(name: "Nab", targets: ["Nab"])
    ],
    targets: [
        .executableTarget(
            name: "Nab",
            exclude: ["Resources"],
            swiftSettings: [
                .defaultIsolation(MainActor.self)
            ] + approachableConcurrency
        ),
        .testTarget(
            name: "NabTests",
            dependencies: ["Nab"],
            swiftSettings: approachableConcurrency
        ),
    ],
    swiftLanguageModes: [.v6]
)
