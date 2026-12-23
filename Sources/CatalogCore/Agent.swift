import Foundation

public enum AgentID: String, Codable, CaseIterable, Sendable, Identifiable {
    case claude, codex

    public var id: String { rawValue }
    public var name: String { self == .claude ? "Claude Code" : "Codex" }
    public var company: String { self == .claude ? "Anthropic" : "OpenAI" }
    public var accountName: String { self == .claude ? "Claude" : "ChatGPT" }

    public var accountNote: String {
        self == .claude ? "Uses your own Claude account and its usage limits. Claude Code usually needs a paid Claude plan."
            : "Uses your own ChatGPT account and its usage limits."
    }
    public var docs: URL {
        URL(string: self == .claude ? "https://code.claude.com/docs" : "https://developers.openai.com/codex/cli")!
    }
    /// The company's own installer: into the home folder, no administrator password
    public var installerURL: URL {
        URL(string: self == .claude ? "https://claude.ai/install.sh" : "https://chatgpt.com/codex/install.sh")!
    }
    public var installCommand: String {
        self == .claude ? "curl -fsSL https://claude.ai/install.sh | bash" : "curl -fsSL https://chatgpt.com/codex/install.sh | sh"
    }
    public var signInCommand: String { self == .claude ? "claude auth login" : "codex login" }
    var signInArguments: [String] { self == .claude ? ["auth", "login"] : ["login"] }
}

public struct AgentModel: Hashable, Sendable, Identifiable {
    public var id: String
    public var label: String
    public var detail: String
}

public struct AgentStatus: Equatable, Sendable {
    public enum State: Equatable, Sendable { case notInstalled, signedOut, ready }
    public var state: State
    public var version: String?
    public var models: [AgentModel] = []
    public var defaultModel: String?

    public init(state: State, version: String? = nil, models: [AgentModel] = [], defaultModel: String? = nil) {
        self.state = state
        self.version = version
        self.models = models
        self.defaultModel = defaultModel
    }

    public var label: String {
        switch state {
        case .notInstalled: "Not installed"
        case .signedOut: "Not signed in"
        case .ready: "Ready"
        }
    }
}

public extension AgentID {
    /// Whether the agent is installed and signed in, and the models it offers
    func status() async -> AgentStatus {
        guard let path = await AgentEnvironment.find(rawValue) else { return AgentStatus(state: .notInstalled) }
        let environment = AgentEnvironment.variables(for: path)
        async let versionRun = CLIProcess.run(path, ["--version"], environment: environment)
        async let loginRun = CLIProcess.run(path, self == .claude ? ["auth", "status"] : ["login", "status"], environment: environment)
        let (version, login) = await (versionRun, loginRun)

        let words = version.stdout.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ")
        let signedIn: Bool
        switch self {
        case .claude:
            let json = try? JSONSerialization.jsonObject(with: Data(login.stdout.utf8)) as? [String: Any]
            signedIn = json?["loggedIn"] as? Bool ?? login.ok
        case .codex:
            signedIn = login.ok && (login.stdout + login.stderr).localizedCaseInsensitiveContains("logged in")
        }
        let models = self == .claude ? ClaudeAgent.models : CodexAgent.models()
        return AgentStatus(state: signedIn ? .ready : .signedOut,
                           version: (self == .claude ? words.first : words.last).map(String.init),
                           models: models,
                           defaultModel: self == .claude ? "sonnet" : CodexAgent.defaultModel(models))
    }

    /// Runs the company's installer. The script is downloaded whole before any of it runs.
    func installer() -> CLIProcess {
        var environment = AgentEnvironment.variables()
        environment["CODEX_NON_INTERACTIVE"] = "1"
        let script = """
        set -e
        dir="$(mktemp -d)"
        trap 'rm -rf "$dir"' EXIT
        echo "Downloading the installer from \(installerURL.host() ?? "")…"
        /usr/bin/curl -fsSL --proto '=https' "\(installerURL.absoluteString)" -o "$dir/install.sh"
        /bin/\(self == .claude ? "bash" : "sh") "$dir/install.sh"
        """
        return CLIProcess("/bin/bash", ["-c", script], environment: environment)
    }

    /// The agent's own sign-in, which opens the browser and finishes when the user has signed in there
    func signIn() async -> CLIProcess? {
        guard let path = await AgentEnvironment.find(rawValue) else { return nil }
        return CLIProcess(path, signInArguments, environment: AgentEnvironment.variables(for: path))
    }
}

/// What an agent reports while it answers
public enum AgentEvent: Equatable, Sendable {
    case model(String)              // the exact model answering
    case turn                       // a new message starts: text so far was a step towards the answer
    case delta(String)
    case tool(ToolCall)
    case toolLinks(id: String, SearchLinks)
    case done(sessionID: String?, answer: String)
    case failed(String)
}

public struct Question: Sendable {
    public var text: String
    public var agent: AgentID
    public var model: String?
    public var sessionID: String?
    /// The MCP server to give the agent, or nil for no tools at all
    public var mcpURL: URL?
    public var instructions: String

    public init(text: String, agent: AgentID, model: String?, sessionID: String?, mcpURL: URL?, instructions: String? = nil) {
        self.instructions = instructions ?? systemPrompt
        self.text = text
        self.agent = agent
        self.model = model
        self.sessionID = sessionID
        self.mcpURL = mcpURL
    }
}

public enum AgentRunner {
    static let timeout: TimeInterval = 5 * 60

    /// Asks one question. Cancelling the task that reads the stream stops the agent.
    public static func ask(_ question: Question) -> AsyncStream<AgentEvent> {
        AsyncStream { continuation in
            let task = Task.detached {
                await run(question) { continuation.yield($0) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func run(_ question: Question, emit: (AgentEvent) -> Void) async {
        let agent = question.agent
        guard let path = await AgentEnvironment.find(agent.rawValue) else {
            return emit(.failed("\(agent.name) isn't installed yet."))
        }
        let directory = AgentEnvironment.supportDirectory.appending(path: "Agents/\(agent.rawValue)", directoryHint: .isDirectory)
        let process: CLIProcess
        let stream: AsyncStream<CLIProcess.Output>
        var parser: any AgentParser
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            switch agent {
            case .claude:
                process = CLIProcess(path, try ClaudeAgent.arguments(question), environment: AgentEnvironment.variables(for: path), directory: directory)
                parser = ClaudeAgent.Parser()
                stream = try process.start(input: question.text)
            case .codex:
                process = CLIProcess("/usr/bin/sandbox-exec", try CodexAgent.arguments(question, executable: path, directory: directory),
                                     environment: AgentEnvironment.variables(for: path), directory: directory)
                parser = CodexAgent.Parser(sessionID: question.sessionID)
                stream = try process.start(input: CodexAgent.input(question))
                if let model = question.model { emit(.model(model)) }
            }
        } catch {
            return emit(.failed("\(agent.name) couldn't start: \(error.localizedDescription)"))
        }

        let started = Date()
        let timer = Task {
            try await Task.sleep(for: .seconds(timeout))
            process.stop()
        }
        defer { timer.cancel() }
        var lines = LineBuffer(), errors = Data(), finished = false
        for await output in stream {
            switch output {
            case .stdout(let data):
                for line in lines.append(data) {
                    guard let json = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
                    for event in parser.parse(json) where !finished {
                        switch event {
                        case .done, .failed: finished = true
                        default: break
                        }
                        emit(event)
                    }
                }
            case .stderr(let data):
                errors.append(data)
            case .exit(let status):
                if finished { break }
                if Date().timeIntervalSince(started) >= timeout {
                    emit(.failed("\(agent.name) took longer than \(Int(timeout / 60)) minutes, so it was stopped."))
                } else {
                    emit(.failed(exitMessage(agent, status, stderr: String(decoding: errors, as: UTF8.self), resumed: question.sessionID != nil)))
                }
            }
        }
    }

    static func exitMessage(_ agent: AgentID, _ status: Int32, stderr: String, resumed: Bool) -> String {
        if resumed, stderr.range(of: "no conversation|session.*not found|no rollout", options: [.regularExpression, .caseInsensitive]) != nil {
            return "\(agent.name) no longer has this conversation. Start a new chat to ask again."
        }
        if stderr.range(of: "log ?in|401|unauthorized|authenticat", options: [.regularExpression, .caseInsensitive]) != nil {
            return "\(agent.name) needs you to sign in again. Open Settings and choose Sign In."
        }
        let detail = stderr.trimmingCharacters(in: .whitespacesAndNewlines).suffix(300)
        return "\(agent.name) stopped before answering (exit \(status))." + (detail.isEmpty ? "" : " \(detail)")
    }
}

protocol AgentParser {
    mutating func parse(_ json: [String: Any]) -> [AgentEvent]
}
