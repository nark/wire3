// swift-tools-version:5.4

import PackageDescription

let package = Package(
    name: "wire3",
    platforms: [.macOS("13.0")],
    products: [
        .executable(name: "wire", targets: ["wire"])
    ],
    dependencies: [
        .package(url: "https://github.com/nark/WiredSwift", .branch("main"))
    ],
    targets: [
        // Everything that needs neither a terminal nor a network: parsing, editing,
        // text measurement, screen layout, configuration files, client state.
        .target(
            name: "WireCore",
            dependencies: [],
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
            dependencies: ["WireCore"],
            path: "Tests/WireCoreTests"
        )
    ]
)
