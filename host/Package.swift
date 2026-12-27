// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PersonalSummaryHost",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "PersonalSummaryCard", targets: ["PersonalSummaryCard"]),
        .executable(name: "personal-summary-extension", targets: ["PersonalSummaryExtension"])
    ],
    targets: [
        .target(
            name: "PersonalSummaryCard",
            path: "Sources/PersonalSummaryCard"
        ),
        .executableTarget(
            name: "PersonalSummaryExtension",
            dependencies: ["PersonalSummaryCard"],
            path: "Sources/PersonalSummaryExtension"
        ),
        .testTarget(
            name: "PersonalSummaryCardTests",
            dependencies: ["PersonalSummaryCard"],
            path: "Tests/PersonalSummaryCardTests"
        )
    ]
)
