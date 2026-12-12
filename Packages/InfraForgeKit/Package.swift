// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "InfraForgeKit",
    platforms: [.iOS("26.0"), .macOS("15.0")],
    products: [
        .library(name: "InfraForgeKit", targets: ["InfraCore", "InfraTransport", "InfraStorage", "InfraIntegrations"]),
    ],
    dependencies: [
        // Exact pins: this code holds server access. Update deliberately.
        .package(url: "https://github.com/apple/swift-nio-ssh.git", exact: "0.15.3"),
        .package(url: "https://github.com/apple/swift-nio.git", exact: "2.105.3"),
        .package(url: "https://github.com/apple/swift-nio-transport-services.git", exact: "1.28.0"),
        .package(url: "https://github.com/apple/swift-crypto.git", "3.0.0"..<"6.0.0"),
    ],
    targets: [
        .target(name: "InfraCore"),
        .target(name: "InfraTransport", dependencies: [
            "InfraCore",
            .product(name: "NIOSSH", package: "swift-nio-ssh"),
            .product(name: "NIOCore", package: "swift-nio"),
            .product(name: "NIOHTTP1", package: "swift-nio"),
            .product(name: "NIOTransportServices", package: "swift-nio-transport-services"),
            .product(name: "Crypto", package: "swift-crypto"),
        ]),
        .target(name: "InfraStorage", dependencies: ["InfraCore", "InfraTransport"]),
        .target(name: "InfraIntegrations", dependencies: ["InfraCore", "InfraTransport"]),
        .testTarget(name: "InfraForgeKitTests", dependencies: [
            "InfraCore", "InfraTransport", "InfraStorage", "InfraIntegrations",
            .product(name: "NIOSSH", package: "swift-nio-ssh"),
        ]),
    ]
)
