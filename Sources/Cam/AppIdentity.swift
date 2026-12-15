import Foundation

/// Everything that must differ between Cam builds that live side by side on one Mac
/// (folder names, Keychain items, the control port, the MCP server name). Change these in
/// one place if you fork Cam, so your build never reads another build's data.
enum AppIdentity {
    /// Folder under ~/Library/Application Support.
    static let supportFolderName = "Cam Browser"
    /// Prefix for Keychain item service names.
    static let keychainPrefix = "Cam Browser"
    /// Loopback control port (an agent drives Cam through it).
    static let controlPort: UInt16 = 47810
    /// Name of the MCP server in agent configs.
    static let mcpServerName = "cam-browser"
    /// GitHub "owner/repo" for update checks and the install command. Forks: change it, or start it with
    /// "OWNER/" to keep update checks off.
    static let githubRepo = "cam-browser/cam-browser"
    static var isPublished: Bool { !githubRepo.hasPrefix("OWNER/") }
    static var installCommand: String {
        "curl -fsSL https://raw.githubusercontent.com/\(githubRepo)/main/install.sh | bash"
    }

    static var supportDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(supportFolderName, isDirectory: true)
    }

    /// A private scratch folder for CLI runs (temp dir is per user, not per app).
    static var tempDir: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("cam-browser", isDirectory: true)
    }
}
