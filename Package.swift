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
        .executableTarget(
            name: "Solv3D",
            path: "Sources/Solv3D",
            swiftSettings: [
                .unsafeFlags(["-O"], .when(configuration: .release))
            ],
            linkerSettings: [
                .linkedFramework("Metal"),
                .linkedFramework("Foundation"),
                .linkedLibrary("compression")
            ]
        )
    ]
)
