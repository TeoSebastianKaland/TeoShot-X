// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TeoShotKit",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "TeoShotKit", targets: ["TeoShotKit"])
    ],
    targets: [
        .target(name: "TeoShotKit"),
        .testTarget(name: "TeoShotKitTests", dependencies: ["TeoShotKit"])
    ]
)
