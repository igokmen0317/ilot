// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Ilot",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Ilot", dependencies: ["PiloteCore"]),
        // Lancé par Claude Code à chaque événement.
        .executableTarget(name: "pilote-hook", dependencies: ["PiloteCore"], path: "Sources/PiloteHook"),
        // Pilote : tout ce qui se teste sans interface.
        .target(name: "PiloteCore"),
        .testTarget(name: "PiloteCoreTests", dependencies: ["PiloteCore"]),
    ]
)
