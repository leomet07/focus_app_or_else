// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AppBlocker",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "AppBlocker", targets: ["AppBlocker"]),
    ],
    targets: [
        // Pure logic: models, persistence, policy. No AppKit, fully unit-testable.
        .target(name: "AppBlockerCore"),
        // The menu bar app: UI, enforcement, login item.
        .executableTarget(name: "AppBlocker", dependencies: ["AppBlockerCore"]),
        .testTarget(name: "AppBlockerCoreTests", dependencies: ["AppBlockerCore"]),
    ]
)
