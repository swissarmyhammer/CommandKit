// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "CommandKit",
    platforms: [.macOS("27.3"), .iOS("27.3"), .tvOS("27.3"), .watchOS("27.3")],
    products: [
        .library(name: "CommandKit", targets: ["CommandKit"]),
    ],
    dependencies: [
        .package(url: "https://github.com/pointfreeco/swift-tagged", from: "0.10.0"),
    ],
    targets: [
        .target(
            name: "CommandKit",
            dependencies: [
                .product(name: "Tagged", package: "swift-tagged"),
            ]
        ),
        .testTarget(
            name: "CommandKitTests",
            dependencies: ["CommandKit"]
        ),
    ]
)
