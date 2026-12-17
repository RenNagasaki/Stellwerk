// swift-tools-version: 6.0
import Foundation
import PackageDescription

let infoPlistPath = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("Support/Info.plist")
    .path

let package = Package(
    name: "Stellwerk",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "StellwerkCore", targets: ["StellwerkCore"]),
        .executable(name: "Stellwerk", targets: ["Stellwerk"]),
        .executable(name: "stellwerk-bridge", targets: ["stellwerk-bridge"]),
    ],
    dependencies: [
        .package(url: "https://github.com/migueldeicaza/SwiftTerm", from: "1.99.5"),
    ],
    targets: [
        .target(name: "StellwerkCore"),
        .executableTarget(
            name: "Stellwerk",
            dependencies: [
                "StellwerkCore",
                .product(name: "SwiftTerm", package: "SwiftTerm"),
            ],
            path: "Sources/StellwerkApp",
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", infoPlistPath,
                ]),
            ]
        ),
        .executableTarget(
            name: "stellwerk-bridge",
            dependencies: ["StellwerkCore"],
            path: "Sources/StellwerkBridge"
        ),
        .testTarget(name: "StellwerkCoreTests", dependencies: ["StellwerkCore"]),
        .testTarget(name: "StellwerkAppTests", dependencies: ["Stellwerk", "StellwerkCore", "stellwerk-bridge"]),
    ]
)
