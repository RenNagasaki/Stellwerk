// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Stellwerk",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "StellwerkCore", targets: ["StellwerkCore"]),
    ],
    targets: [
        .target(name: "StellwerkCore"),
        .testTarget(name: "StellwerkCoreTests", dependencies: ["StellwerkCore"]),
    ]
)
