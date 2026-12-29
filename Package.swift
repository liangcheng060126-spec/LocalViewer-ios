// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "LocalViewerReaderCore",
    platforms: [.macOS(.v12)],
    products: [.library(name: "ReaderCore", targets: ["ReaderCore"])],
    targets: [
        .target(name: "CBackupCrypto", path: "Support/CBackupCrypto", linkerSettings: [.linkedLibrary("crypto", .when(platforms: [.linux]))]),
        .target(name: "ReaderCore", dependencies: [.target(name: "CBackupCrypto", condition: .when(platforms: [.linux]))], path: "Core"),
        .testTarget(name: "ReaderCoreTests", dependencies: ["ReaderCore"], path: "Tests/ReaderCoreTests", resources: [.copy("Fixtures")])
    ],
    swiftLanguageVersions: [.v5]
)
