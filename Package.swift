// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "ClipKeeper",
    platforms: [
        .macOS(.v14)
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.0.0"),
        .package(url: "https://github.com/sindresorhus/KeyboardShortcuts.git", from: "2.0.0"),
    ],
    targets: [
        .target(
            name: "ClipKeeperCore",
            dependencies: [.product(name: "GRDB", package: "GRDB.swift")],
            path: "Sources/ClipKeeperCore"
        ),
        .executableTarget(
            name: "ClipKeeper",
            dependencies: [
                "ClipKeeperCore",
                .product(name: "KeyboardShortcuts", package: "KeyboardShortcuts"),
            ],
            path: "Sources/ClipKeeper"
        ),
        .testTarget(
            name: "ClipKeeperCoreTests",
            dependencies: ["ClipKeeperCore"],
            path: "Tests/ClipKeeperCoreTests"
        ),
    ]
)
