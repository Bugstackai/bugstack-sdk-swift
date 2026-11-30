// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "bugstack-swift",
    platforms: [.macOS(.v13)],
    products: [
        // The core: Foundation only.
        .library(name: "Bugstack", targets: ["Bugstack"]),
        // Vapor: a middleware that reports failed requests with their route.
        .library(name: "BugstackVapor", targets: ["BugstackVapor"]),
    ],
    dependencies: [
        .package(url: "https://github.com/vapor/vapor.git", from: "4.99.0"),
    ],
    targets: [
        .target(name: "Bugstack"),
        .target(name: "BugstackVapor", dependencies: ["Bugstack", .product(name: "Vapor", package: "vapor")]),
        .testTarget(name: "BugstackTests", dependencies: ["Bugstack"]),
        .testTarget(name: "BugstackVaporTests", dependencies: ["BugstackVapor", .product(name: "XCTVapor", package: "vapor")]),
    ]
)
