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
        .target(name: "Surface", path: "Vendor/Surface", sources: ["src"], publicHeadersPath: "include",
                cxxSettings: [.define("XA_MULTITHREADED", to: "0"), .define("NOMINMAX")]),
        .executableTarget(
            name: "Solv3D",
            dependencies: ["CTess", "Surface"],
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
    ],
    cxxLanguageStandard: .cxx17
)
