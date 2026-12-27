// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Solv3D",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "solv3d", targets: ["Solv3D"])
    ],
    targets: [
        .target(name: "CTess", path: "Vendor/CTess", sources: ["Source"], publicHeadersPath: "Include"),
        .executableTarget(
            name: "Solv3D",
            dependencies: ["CTess"],
            path: "Sources/Solv3D",
            swiftSettings: [
                .unsafeFlags(["-O"], .when(configuration: .release))
            ],
            linkerSettings: [
                .linkedFramework("Metal", .when(platforms: [.macOS])),
                .linkedFramework("Foundation", .when(platforms: [.macOS])),
                .linkedLibrary("compression", .when(platforms: [.macOS]))
            ]
        )
    ]
)
