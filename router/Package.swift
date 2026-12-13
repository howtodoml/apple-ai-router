// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AIRouter",
    platforms: [.macOS("27.0")],
    products: [
        .executable(name: "airouter", targets: ["airouter"]),
        .executable(name: "airouter-mcp", targets: ["airouter-mcp"]),
        .library(name: "RouterCore", targets: ["RouterCore"]),
        // For the AIRouterApp Xcode project, which wraps the router in App Intents.
        .library(name: "Backends", targets: ["Backends"]),
    ],
    targets: [
        // Pure routing logic. No Apple-only frameworks, so it can be tested anywhere.
        .target(name: "RouterCore"),
        // The three ways to reach a model: on-device (Foundation Models), PCC (fm serve), Azure.
        .target(name: "Backends", dependencies: ["RouterCore"]),
        .executableTarget(name: "airouter", dependencies: ["RouterCore", "Backends"]),
        // The same router as an MCP server over stdio.
        .executableTarget(name: "airouter-mcp", dependencies: ["RouterCore", "Backends"]),
        .testTarget(name: "RouterCoreTests", dependencies: ["RouterCore"]),
    ],
    swiftLanguageModes: [.v5]
)
