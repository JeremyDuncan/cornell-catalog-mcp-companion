import Foundation

/// Finds the AI agents and gives them a clean environment. Apps opened from Finder get a bare PATH,
/// so the usual install folders are searched first, then the PATH of the user's own shell.
public enum AgentEnvironment {
    static let home = FileManager.default.homeDirectoryForCurrentUser.path

    static var codexHome: String {
        ProcessInfo.processInfo.environment["CODEX_HOME"] ?? home + "/.codex"
    }

    /// The agents' empty working folders, and saved conversations, live here
    public static let supportDirectory: URL = {
        let url = URL.applicationSupportDirectory.appending(path: "edu.cornell.library.catalog-mcp", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return url
    }()

    private static let usualDirectories: [String] = {
        var list = ["\(home)/.local/bin", "\(home)/.claude/local", "/opt/homebrew/bin", "/usr/local/bin",
                    "\(home)/.npm-global/bin", "\(home)/.npm/bin", "\(home)/.volta/bin", "\(home)/.bun/bin"]
        let nvm = "\(home)/.nvm/versions/node"
        let versions = (try? FileManager.default.contentsOfDirectory(atPath: nvm)) ?? []
        list += versions.sorted { $0.compare($1, options: .numeric) == .orderedDescending }.map { "\(nvm)/\($0)/bin" }
        return list
    }()

    private static let shellPath = ShellPath()

    /// The full path of `name`, or nil if it isn't installed
    static func find(_ name: String) async -> String? {
        if let found = find(name, in: usualDirectories) { return found }
        return find(name, in: await shellPath.directories())
    }

    static func find(_ name: String, in directories: [String]) -> String? {
        directories.map { "\($0)/\(name)" }.first { path in
            var isDirectory: ObjCBool = false
            return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && !isDirectory.boolValue
                && FileManager.default.isExecutableFile(atPath: path)
        }
    }

    /// Only what the agents need. `executable`'s folder leads PATH, since npm installs find Node beside them.
    static func variables(for executable: String? = nil) -> [String: String] {
        let own = ProcessInfo.processInfo.environment
        let kept = ["HOME", "USER", "LOGNAME", "SHELL", "TMPDIR", "LANG", "LC_ALL", "CODEX_HOME", "CLAUDE_CONFIG_DIR",
                    "HTTP_PROXY", "HTTPS_PROXY", "NO_PROXY", "http_proxy", "https_proxy", "no_proxy",
                    "NODE_EXTRA_CA_CERTS", "SSL_CERT_FILE"]
        var result = own.filter { kept.contains($0.key) }
        result["HOME"] = result["HOME"] ?? home
        result["LANG"] = result["LANG"] ?? "en_US.UTF-8"
        let first = executable.map { [($0 as NSString).deletingLastPathComponent] } ?? []
        result["PATH"] = (first + usualDirectories + ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]).joined(separator: ":")
        return result
    }

    static func realPath(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}

/// PATH as the user's login shell sets it, asked for once
private actor ShellPath {
    private var task: Task<[String], Never>?

    func directories() async -> [String] {
        if let task { return await task.value }
        let task = Task { () -> [String] in
            let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
            let result = await CLIProcess.run(shell, ["-l", "-i", "-c", "printf '\\n@@%s@@\\n' \"$PATH\""],
                                              environment: AgentEnvironment.variables(), timeout: 5)
            let parts = result.stdout.components(separatedBy: "@@")
            return parts.count >= 3 ? parts[1].components(separatedBy: ":").filter { $0.hasPrefix("/") } : []
        }
        self.task = task
        return await task.value
    }
}
