// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "novrin-redact",
    platforms: [.macOS(.v14)],
    dependencies: [.package(path: "../../novrin-kit")],
    targets: [
        // Fast also in a debug build: it goes through millions of dots
        .target(name: "RedactCore", swiftSettings: [.unsafeFlags(["-O"], .when(configuration: .debug))]),
        .executableTarget(name: "NovrinRedact", dependencies: [
            "RedactCore",
            .product(name: "NovrinKit", package: "novrin-kit"), .product(name: "NovrinUI", package: "novrin-kit"),
        ]),
        .testTarget(name: "RedactCoreTests", dependencies: ["RedactCore"]),
        .testTarget(name: "NovrinRedactTests", dependencies: ["NovrinRedact", "RedactCore"]),
    ],
    swiftLanguageModes: [.v6]
)
