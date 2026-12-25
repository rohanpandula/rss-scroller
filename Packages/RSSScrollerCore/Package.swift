// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RSSScrollerCore",
    platforms: [
        .iOS(.v18),
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "RSSScrollerCore",
            targets: ["RSSScrollerCore"]
        )
    ],
    targets: [
        .target(
            name: "RSSScrollerCore"
        ),
        .testTarget(
            name: "RSSScrollerCoreTests",
            dependencies: ["RSSScrollerCore"]
        )
    ],
    swiftLanguageModes: [.v6]
)
