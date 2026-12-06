// swift-tools-version: 6.0
import PackageDescription

// Version metadata: the app version lives in AgentWakeVersion.current (Sources/AgentWakeCore/Basics.swift)
// and nowhere else; scripts/version.sh and scripts/check-version.sh read it from there. The minimum
// macOS below is copied into the app bundle by scripts/build-app.sh.

let package = Package(
    name: "AgentWake",
    platforms: [.macOS("26.0")],
    products: [
        .executable(name: "AgentWakeApp", targets: ["AgentWakeApp"]),
        .executable(name: "agentwake", targets: ["agentwake"]),
    ],
    targets: [
        .target(name: "AgentWakeCore"),
        .target(name: "AgentWakeScan", dependencies: ["AgentWakeCore"]),
        .target(name: "AgentWakePolicy", dependencies: ["AgentWakeCore"]),
        .target(name: "AgentWakePower", dependencies: ["AgentWakeCore"]),
        .target(name: "AgentWakeControl", dependencies: ["AgentWakeCore"]),
        .target(name: "AgentWakeUI", dependencies: ["AgentWakeCore"]),
        .executableTarget(
            name: "AgentWakeApp",
            dependencies: [
                "AgentWakeCore", "AgentWakeScan", "AgentWakePolicy",
                "AgentWakePower", "AgentWakeControl", "AgentWakeUI",
            ]
        ),
        .executableTarget(
            name: "agentwake",
            dependencies: [
                "AgentWakeCore", "AgentWakeScan", "AgentWakePower", "AgentWakeControl",
            ]
        ),
        .testTarget(name: "AgentWakeCoreTests", dependencies: ["AgentWakeCore"]),
        .testTarget(name: "AgentWakeScanTests", dependencies: ["AgentWakeScan", "AgentWakeCore"]),
        .testTarget(name: "AgentWakePolicyTests", dependencies: ["AgentWakePolicy", "AgentWakeCore"]),
        .testTarget(name: "AgentWakePowerTests", dependencies: ["AgentWakePower", "AgentWakeCore"]),
        .testTarget(name: "AgentWakeControlTests", dependencies: ["AgentWakeControl", "AgentWakeCore"]),
        .testTarget(name: "AgentWakeUITests", dependencies: ["AgentWakeUI", "AgentWakeCore"]),
        .testTarget(name: "AgentWakeAppTests", dependencies: ["AgentWakeApp", "AgentWakeCore", "AgentWakePower", "AgentWakeControl"]),
    ],
    swiftLanguageModes: [.v6]
)
