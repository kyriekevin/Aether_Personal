// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PersonalSpacesBridge",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "PersonalSpacesBridge", targets: ["PersonalSpacesBridge"]),
        .executable(name: "pa-bridge", targets: ["pa-bridge"])
    ],
    targets: [
        .target(
            name: "PersonalSpacesBridge",
            path: "Sources/PersonalSpacesBridge"
        ),
        .executableTarget(
            name: "pa-bridge",
            dependencies: ["PersonalSpacesBridge"],
            path: "Sources/pa-bridge"
        ),
        .testTarget(
            name: "PersonalSpacesBridgeTests",
            dependencies: ["PersonalSpacesBridge"],
            path: "Tests/PersonalSpacesBridgeTests"
        )
    ]
)
