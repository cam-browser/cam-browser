// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Cam",
    platforms: [.macOS("26.0")],
    targets: [
        .executableTarget(
            name: "Cam",
            path: "Sources/Cam",
            // -Osize keeps the app small (about 0.5 MB less than -O); a browser shell has no hot loops to lose.
            swiftSettings: [.swiftLanguageMode(.v5), .unsafeFlags(["-Osize"], .when(configuration: .release))]
        ),
        // MCP server for AI agents; build.sh puts it in Cam.app/Contents/MacOS/cam-mcp.
        .executableTarget(
            name: "cam-mcp",
            path: "Sources/CamMCP",
            swiftSettings: [.swiftLanguageMode(.v5), .unsafeFlags(["-Osize"], .when(configuration: .release))]
        ),
    ]
)
