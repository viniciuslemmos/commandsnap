// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "CommandSnap",
    platforms: [.macOS(.v14)],
    products: [
        // Núcleo reutilizável: modelo, histórico e exportação, sem interface.
        .library(name: "CommandSnapCore", targets: ["CommandSnapCore"]),
        .executable(name: "CommandSnap", targets: ["CommandSnap"]),
    ],
    targets: [
        .target(name: "CommandSnapCore"),
        .executableTarget(
            name: "CommandSnap",
            dependencies: ["CommandSnapCore"],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        .testTarget(name: "CommandSnapCoreTests", dependencies: ["CommandSnapCore"]),
    ]
)
