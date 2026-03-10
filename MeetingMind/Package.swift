// swift-tools-version: 5.9
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "MeetingMind",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(
            name: "MeetingMindCore",
            targets: ["MeetingMindCore"]
        ),
        .executable(
            name: "MeetingMind",
            targets: ["MeetingMindCore"]
        ),
    ],
    dependencies: [
        // GRDB for SQLite database with full-text search
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "6.24.0"),
    ],
    targets: [
        .target(
            name: "MeetingMindCore",
            dependencies: [
                .product(name: "GRDB", package: "GRDB.swift"),
            ],
            path: "Sources/MeetingMindCore",
            swiftSettings: [
                .define("DEBUG", .when(configuration: .debug)),
            ]
        ),
        .testTarget(
            name: "MeetingMindTests",
            dependencies: ["MeetingMindCore"],
            path: "Tests/MeetingMindTests"
        ),
    ]
)
