import Foundation

/// Claude Code (`claude -p`). Only the catalog's MCP tools are available: built-in tools are off (no
/// shell, no file access), and the user's settings, hooks and CLAUDE.md files aren't loaded.
enum ClaudeAgent {
    static let models = [
        AgentModel(id: "sonnet", label: "Sonnet", detail: "Fast and capable (recommended)"),
        AgentModel(id: "opus", label: "Opus", detail: "Most capable, slower"),
        AgentModel(id: "haiku", label: "Haiku", detail: "Fastest"),
    ]

    static func arguments(_ question: Question) throws -> [String] {
        let config = try JSONSerialization.data(withJSONObject: [
            "mcpServers": question.mcpURL.map { ["catalog": ["type": "http", "url": $0.absoluteString]] } ?? [:],
        ])
        return ["-p", "--output-format", "stream-json", "--verbose", "--include-partial-messages",
                "--model", question.model ?? "sonnet",
                "--tools", "",
                "--mcp-config", String(decoding: config, as: UTF8.self),
                "--strict-mcp-config",
                "--permission-mode", "dontAsk", // anything not allowed above is refused, never prompted
                "--setting-sources", "",
                "--system-prompt", question.instructions]
            + (question.mcpURL == nil ? [] : ["--allowedTools", "mcp__catalog"])
            + (question.sessionID.map { ["--resume", $0] } ?? [])
    }

    struct Parser: AgentParser {
        mutating func parse(_ json: [String: Any]) -> [AgentEvent] {
            let blocks = (json["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
            switch json["type"] as? String {
            case "system":
                guard json["subtype"] as? String == "init", let model = json["model"] as? String else { return [] }
                return [.model(model)]
            case "stream_event":
                let event = json["event"] as? [String: Any]
                if event?["type"] as? String == "message_start" { return [.turn] }
                guard let delta = event?["delta"] as? [String: Any], delta["type"] as? String == "text_delta",
                      let text = delta["text"] as? String else { return [] }
                return [.delta(text)]
            case "assistant":
                return blocks.filter { $0["type"] as? String == "tool_use" }.map {
                    .tool(ToolCall(id: $0["id"] as? String ?? UUID().uuidString, tool: $0["name"] as? String ?? "",
                                   input: $0["input"] as? [String: Any] ?? [:]))
                }
            case "user": // tool results go back to the model as a "user" turn
                return blocks.compactMap {
                    guard $0["type"] as? String == "tool_result", let id = $0["tool_use_id"] as? String,
                          let links = SearchLinks(toolResult: $0["content"]) else { return nil }
                    return .toolLinks(id: id, links)
                }
            case "result":
                let result = json["result"] as? String
                if json["subtype"] as? String == "success", json["is_error"] as? Bool != true {
                    return [.done(sessionID: json["session_id"] as? String, answer: result ?? "")]
                }
                return [.failed(result ?? "Claude Code stopped: \(json["subtype"] as? String ?? "unknown error")")]
            default:
                return []
            }
        }
    }
}
