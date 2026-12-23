import Foundation

public struct Message: Codable, Equatable, Sendable, Identifiable {
    public enum Role: String, Codable, Sendable { case user, assistant, divider }

    public var id = UUID()
    public var role: Role
    public var text: String
    public var agent: AgentID?
    public var model: String?       // as picked, e.g. "Sonnet"
    public var modelID: String?     // the exact model that answered
    public var tools: [ToolCall] = []
    public var error: String?
    /// What the agent is doing right now. Not saved.
    public var status: String?

    public init(role: Role, text: String, agent: AgentID? = nil, model: String? = nil, status: String? = nil) {
        self.role = role
        self.text = text
        self.agent = agent
        self.model = model
        self.status = status
    }

    private enum CodingKeys: String, CodingKey { case id, role, text, agent, model, modelID, tools, error }

    public var byline: String { [agent?.name ?? "Assistant", model].compactMap { $0 }.joined(separator: " · ") }
}

public struct Conversation: Codable, Equatable, Sendable, Identifiable {
    public var id = UUID()
    public var createdAt = Date()
    public var updatedAt = Date()
    public var messages: [Message] = []
    /// The agent's own session, which follow-up questions continue
    public var sessionID: String?
    public var sessionAgent: AgentID?

    public init() {}

    public var title: String {
        let first = messages.first { $0.role == .user }?.text.replacing(/\s+/, with: " ") ?? "New chat"
        return first.count > 90 ? first.prefix(89) + "…" : first
    }

    public var questionCount: Int { messages.count { $0.role == .user } }

    public func matches(_ query: String) -> Bool {
        query.isEmpty || messages.contains { $0.text.localizedCaseInsensitiveContains(query) }
    }

    /// "Today", "Yesterday", "Last 7 days", "Older"
    public static func groupedByDay(_ list: [Conversation], now: Date = Date(), calendar: Calendar = .current) -> [(label: String, items: [Conversation])] {
        let today = calendar.startOfDay(for: now)
        func label(_ date: Date) -> String {
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: today).day ?? 0
            return days <= 0 ? "Today" : days == 1 ? "Yesterday" : days <= 7 ? "Last 7 days" : "Older"
        }
        let groups = Dictionary(grouping: list) { label($0.updatedAt) }
        return ["Today", "Yesterday", "Last 7 days", "Older"].compactMap { name in
            groups[name].map { (name, $0.sorted { $0.updatedAt > $1.updatedAt }) }
        }
    }
}

/// Past conversations, one JSON file each. They stay on this Mac: a reader's questions are a search history.
public struct HistoryStore: Sendable {
    private let directory: URL

    public init(directory: URL = AgentEnvironment.supportDirectory.appending(path: "Conversations", directoryHint: .isDirectory)) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    private func file(_ id: UUID) -> URL { directory.appending(path: "\(id.uuidString).json") }

    public func load() -> [Conversation] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { try? JSONDecoder().decode(Conversation.self, from: Data(contentsOf: $0)) }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    public func save(_ conversation: Conversation) throws {
        try JSONEncoder().encode(conversation).write(to: file(conversation.id), options: .atomic)
    }

    public func remove(_ id: UUID) {
        try? FileManager.default.removeItem(at: file(id))
    }
}
