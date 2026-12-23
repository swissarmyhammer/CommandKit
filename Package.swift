// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "CommandKit",
    platforms: [.macOS(.v26), .iOS(.v26), .tvOS(.v26), .watchOS(.v26)],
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
