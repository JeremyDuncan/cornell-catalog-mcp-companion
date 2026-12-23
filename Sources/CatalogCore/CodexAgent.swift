import Foundation

/// Codex (`codex exec`). Codex comes with a shell and other tools that can't all be switched off, so
/// it's locked down in layers:
///   1. A macOS sandbox (sandbox-exec): Codex can't read or write the home folder, except its own
///      ~/.codex, the chat's empty working folder, and (read-only) the folder it's installed in.
///   2. Codex's read-only sandbox, approvals off, web search off.
///   3. Apps, plugins, sub-agents, browser and computer use off.
///   4. The user's config.toml and rules aren't loaded; the catalog is the only MCP server.
enum CodexAgent {
    static let disabledFeatures = [
        "apps", "plugins", "remote_plugin", "image_generation", "multi_agent", "computer_use", "browser_use",
        "browser_use_external", "in_app_browser", "view_image", "goals", "skill_search", "tool_suggest", "hooks",
        "skill_mcp_dependency_install",
    ]

    /// The models Codex offers this account, from its own cache
    static func models() -> [AgentModel] {
        guard let data = FileManager.default.contents(atPath: AgentEnvironment.codexHome + "/models_cache.json"),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        return (json["models"] as? [[String: Any]] ?? []).compactMap { model in
            guard model["visibility"] as? String == "list", let id = model["slug"] as? String else { return nil }
            return AgentModel(id: id, label: model["display_name"] as? String ?? id, detail: model["description"] as? String ?? "")
        }
    }

    /// The model set in the user's config.toml if there is one, else the first Codex lists
    static func defaultModel(_ models: [AgentModel]) -> String? {
        let config = try? String(contentsOfFile: AgentEnvironment.codexHome + "/config.toml", encoding: .utf8)
        // Only the top of the file: a [profile] further down has its own model
        let top = config?.components(separatedBy: "\n[").first ?? ""
        let configured = top.firstMatch(of: /(?m)^model\s*=\s*"([^"]+)"/).map { String($0.1) }
        return configured.flatMap { id in models.contains { $0.id == id } ? id : nil } ?? models.first?.id
    }

    static func arguments(_ question: Question, executable: String, directory: URL) throws -> [String] {
        let binary = AgentEnvironment.realPath(executable) // the link on PATH may sit in the hidden home folder
        let profile = directory.appending(path: "codex-sandbox.sb")
        try sandboxProfile(directory: directory.path, readable: installFolders(executable: executable, binary: binary))
            .write(to: profile, atomically: true, encoding: .utf8)
        let config = ["approval_policy=\"never\"", "sandbox_mode=\"read-only\"", "web_search=\"disabled\""]
            + (question.mcpURL.map { ["mcp_servers.catalog.url=\(quoted($0.absoluteString))"] } ?? [])
            + disabledFeatures.map { "features.\($0)=false" }
        let common = ["--json", "--skip-git-repo-check", "--ignore-user-config", "--ignore-rules"]
            + config.flatMap { ["-c", $0] } + (question.model.map { ["-m", $0] } ?? [])
        return ["-f", profile.path, binary, "exec"]
            + (question.sessionID.map { ["resume"] + common + [$0, "-"] } ?? common)
    }

    /// Codex has no separate system prompt here, so the instructions lead the first message
    static func input(_ question: Question) -> String {
        question.sessionID == nil ? "\(question.instructions)\n\n---\n\nQuestion: \(question.text)" : question.text
    }

    /// What Codex needs to read to start: its own program, and for an npm install, its package and Node
    static func installFolders(executable: String, binary: String) -> [String] {
        guard let range = binary.range(of: "/lib/node_modules/") else { return [(binary as NSString).deletingLastPathComponent] }
        let prefix = binary[..<range.lowerBound]
        return ["\(prefix)/lib/node_modules", "\(prefix)/bin", (executable as NSString).deletingLastPathComponent]
    }

    static func sandboxProfile(directory: String, readable: [String]) -> String {
        let home = AgentEnvironment.realPath(AgentEnvironment.home)
        // Never the home folder itself, however Codex was installed
        let folders = readable.map(AgentEnvironment.realPath).filter { $0 != home && !home.hasPrefix($0 + "/") }
        // File details (exists, size, date) stay readable so Codex can resolve its own paths
        return """
        (version 1)
        (allow default)
        (deny file-read* file-write* (subpath \(quoted(home))))
        (allow file-read-metadata)
        \(folders.map { "(allow file-read* (subpath \(quoted($0))))" }.joined(separator: "\n"))
        (allow file-read* file-write* (subpath \(quoted(AgentEnvironment.realPath(AgentEnvironment.codexHome)))))
        (allow file-read* file-write* (subpath \(quoted(AgentEnvironment.realPath(directory)))))

        """
    }

    private static func quoted(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    struct Parser: AgentParser {
        var sessionID: String?
        var answer = ""

        init(sessionID: String?) { self.sessionID = sessionID }

        mutating func parse(_ json: [String: Any]) -> [AgentEvent] {
            let item = json["item"] as? [String: Any] ?? [:]
            let id = item["id"] as? String ?? ""
            switch (json["type"] as? String, item["type"] as? String) {
            case ("thread.started", _):
                sessionID = json["thread_id"] as? String ?? sessionID
            case ("item.started", "mcp_tool_call"):
                return [.tool(ToolCall(id: id, tool: item["tool"] as? String ?? "", input: item["arguments"] as? [String: Any] ?? [:]))]
            case ("item.completed", "mcp_tool_call"):
                if let links = SearchLinks(toolResult: (item["result"] as? [String: Any])?["content"]) { return [.toolLinks(id: id, links)] }
            case ("item.completed", "agent_message"):
                answer = item["text"] as? String ?? ""
                return [.turn, .delta(answer)]
            case ("turn.completed", _):
                return [.done(sessionID: sessionID, answer: answer)]
            case ("turn.failed", _), ("error", _):
                let message = (json["error"] as? [String: Any])?["message"] as? String ?? json["message"] as? String
                // Codex reports a dropped connection it is about to retry as an error too
                if json["type"] as? String == "error", message?.hasPrefix("Reconnecting") == true { return [] }
                return [.failed(message ?? "Codex stopped with an error")]
            default:
                break
            }
            return []
        }
    }
}
