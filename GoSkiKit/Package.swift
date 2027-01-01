// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "GoSkiKit",
    platforms: [.iOS(.v17), .watchOS(.v10), .macOS(.v14)],
    products: [.library(name: "GoSkiKit", targets: ["GoSkiKit"])],
    targets: [
        .target(name: "GoSkiKit"),
        .testTarget(name: "GoSkiKitTests", dependencies: ["GoSkiKit"]),
    ]
)
