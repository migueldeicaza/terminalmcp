// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "TerminalMCP",
    platforms: [
        .macOS(.v13)
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.2.0"),
        .package(url: "https://github.com/modelcontextprotocol/swift-sdk.git", from: "0.8.2"),
        .package(url: "https://github.com/loopwork-ai/JSONSchema.git", "1.1.0"..<"1.1.1"),
        .package(path: "../SwiftTerm")
    ],
    targets: [
        .executableTarget(
            name: "terminalmcp",
            dependencies: [
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
                .product(name: "MCP", package: "swift-sdk"),
                .product(name: "JSONSchema", package: "JSONSchema"),
                "SwiftTerm"
            ]
        ),
        .testTarget(
            name: "TerminalCPTests",
            dependencies: ["terminalmcp"],
            path: "Tests/TerminalMCPTests")
    ]
)
