// swift-tools-version: 6.0
import PackageDescription

// Version metadata: the app version lives in LastTrackVersion.current (Sources/LastTrackCore/Basics.swift)
// and nowhere else; scripts/version.sh and scripts/check-version.sh read it from there. The minimum
// macOS below is copied into the app bundle by scripts/build-app.sh.

let package = Package(
    name: "LastTrack",
    platforms: [.macOS("14.0")],
    products: [
        .executable(name: "LastTrackApp", targets: ["LastTrackApp"]),
        .executable(name: "lasttrack", targets: ["lasttrack"]),
    ],
    targets: [
        .target(name: "LastTrackCore"),
        .target(name: "LastTrackScan", dependencies: ["LastTrackCore"]),
        .target(name: "LastTrackPolicy", dependencies: ["LastTrackCore"]),
        .target(name: "LastTrackPower", dependencies: ["LastTrackCore"]),
        .target(name: "LastTrackControl", dependencies: ["LastTrackCore"]),
        .target(name: "LastTrackUI", dependencies: ["LastTrackCore"]),
        .executableTarget(
            name: "LastTrackApp",
            dependencies: [
                "LastTrackCore", "LastTrackScan", "LastTrackPolicy",
                "LastTrackPower", "LastTrackControl", "LastTrackUI",
            ]
        ),
        .executableTarget(
            name: "lasttrack",
            dependencies: [
                "LastTrackCore", "LastTrackScan", "LastTrackPower", "LastTrackControl",
            ]
        ),
        .testTarget(name: "LastTrackCoreTests", dependencies: ["LastTrackCore"]),
        .testTarget(name: "LastTrackScanTests", dependencies: ["LastTrackScan", "LastTrackCore"]),
        .testTarget(name: "LastTrackPolicyTests", dependencies: ["LastTrackPolicy", "LastTrackCore"]),
        .testTarget(name: "LastTrackPowerTests", dependencies: ["LastTrackPower", "LastTrackCore"]),
        .testTarget(name: "LastTrackControlTests", dependencies: ["LastTrackControl", "LastTrackCore"]),
        .testTarget(name: "LastTrackUITests", dependencies: ["LastTrackUI", "LastTrackCore"]),
        .testTarget(name: "LastTrackAppTests", dependencies: ["LastTrackApp", "LastTrackCore", "LastTrackPower", "LastTrackControl"]),
    ],
    swiftLanguageModes: [.v6]
)
