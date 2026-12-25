// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FeedlyClassicCore",
    platforms: [
        .iOS(.v18),
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "FeedlyClassicCore",
            targets: ["FeedlyClassicCore"]
        )
    ],
    targets: [
        .target(
            name: "FeedlyClassicCore"
        ),
        .testTarget(
            name: "FeedlyClassicCoreTests",
            dependencies: ["FeedlyClassicCore"]
        )
    ],
    swiftLanguageModes: [.v6]
)
