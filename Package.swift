// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Cam",
    platforms: [.macOS("26.0")],
    targets: [
        .executableTarget(
            name: "Cam",
            path: "Sources/Cam",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // MCP server for AI agents; build.sh puts it in Cam.app/Contents/MacOS/cam-mcp.
        .executableTarget(
            name: "cam-mcp",
            path: "Sources/CamMCP",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
