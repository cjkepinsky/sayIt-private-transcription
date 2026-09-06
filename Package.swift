// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "SayIt",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "SayIt", targets: ["SayIt"])
    ],
    targets: [
        .executableTarget(
            name: "SayIt",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "SayItTests",
            dependencies: ["SayIt"]
        )
    ]
)
