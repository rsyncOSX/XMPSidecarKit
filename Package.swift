// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "XMPSidecarKit",
    platforms: [
        .macOS(.v26),
    ],
    products: [
        .library(name: "XMPSidecarKit", targets: ["XMPSidecarKit"]),
        .library(name: "XMPSidecarUI", targets: ["XMPSidecarUI"]),
    ],
    targets: [
        .target(
            name: "XMPSidecarKit",
            swiftSettings: [
                .enableUpcomingFeature("InferIsolatedConformances"),
                .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
            ],
        ),
        .target(
            name: "XMPSidecarUI",
            dependencies: ["XMPSidecarKit"],
            swiftSettings: [
                .enableUpcomingFeature("InferIsolatedConformances"),
                .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
            ],
        ),
        .testTarget(
            name: "XMPSidecarKitTests",
            dependencies: ["XMPSidecarKit"],
            resources: [.copy("Fixtures")],
        ),
    ],
    swiftLanguageModes: [.v6],
)
