// swift-tools-version:5.4

import PackageDescription

// WireCore needs nothing but Swift, except on Windows: protecting a file takes more there than a mode,
// and the library knows how.
#if os(Windows)
let fileProtection: [Target.Dependency] = [.product(name: "WiredSwift", package: "WiredSwift")]
#else
let fileProtection: [Target.Dependency] = []
#endif

let package = Package(
    name: "wire3",
    platforms: [.macOS("13.0")],
    products: [
        .executable(name: "wire", targets: ["wire"])
    ],
    dependencies: [
        // Local checkout of feat/shared-links, for WiredLink: put back the GitHub main branch before a release.
        .package(path: "../WiredSwift")
    ],
    targets: [
        // Everything that needs neither a terminal nor a network: parsing, editing,
        // text measurement, screen layout, configuration files, client state.
        .target(
            name: "WireCore",
            dependencies: fileProtection,
            path: "Sources/WireCore"
        ),
        .executableTarget(
            name: "wire",
            dependencies: [
                "WireCore",
                .product(name: "WiredSwift", package: "WiredSwift")
            ],
            path: "Sources/wire"
        ),
        .testTarget(
            name: "WireCoreTests",
            // The library too, to hold the shared rule of links (WiredLink) to its own cases.
            dependencies: ["WireCore", .product(name: "WiredSwift", package: "WiredSwift")],
            path: "Tests/WireCoreTests",
            resources: [.copy("Fixtures")]
        )
    ]
)
