// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "CommandSnap",
    platforms: [.macOS(.v14)],
    products: [
        // Reusable core: model, history and export, with no user interface.
        .library(name: "CommandSnapCore", targets: ["CommandSnapCore"]),
        .executable(name: "CommandSnap", targets: ["CommandSnap"]),
    ],
    dependencies: [
        // Automatic updates outside the App Store.
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.11.0"),
    ],
    targets: [
        .target(name: "CommandSnapCore"),
        .executableTarget(
            name: "CommandSnap",
            dependencies: ["CommandSnapCore", .product(name: "Sparkle", package: "Sparkle")],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        .testTarget(name: "CommandSnapCoreTests", dependencies: ["CommandSnapCore"]),
    ]
)
