import AppKit
import CatalogCore
import Observation

@MainActor @Observable
final class AppModel {
    static let title = "Ask the Cornell Catalog"

    // Conversations. `selectedID` nil is a new, still empty chat.
    private(set) var conversations: [Conversation]
    var selectedID: UUID?
    /// A page shown in place of the chat
    var page: Page?
    let library = Library()
    static let librarianForm = URL(string: "https://cornell.libwizard.com/f/ask-a-librarian")!
    /// Asks before going to the library's form in the browser
    var confirmsLibrarian = false
    /// Brings the main window back once it has been closed
    @ObservationIgnored var showWindow: () -> Void = {}
    private(set) var answeringID: UUID?
    var draft = ""
    private(set) var saveError: String?

    // The agents and the catalog's MCP server, as last checked
    private(set) var statuses: [AgentID: AgentStatus] = [:]
    private(set) var endpointStatus: CatalogEndpoint.Status?
    private(set) var isChecking = false
    private(set) var setups: [AgentID: SetupRun] = [:]

    private(set) var agent: AgentID
    private var pickedModels: [String: String]
    private(set) var address: String
    var opensRecordsOnServerSite: Bool { didSet { defaults.set(opensRecordsOnServerSite, forKey: "recordsOnServerSite") } }

    private let defaults = UserDefaults.standard
    private let history = HistoryStore()
    private let notifier = Notifier()
    private var answer: Task<Void, Never>?
    private var lastCheck = Date.distantPast

    init() {
        defaults.register(defaults: ["recordsOnServerSite": true])
        conversations = history.load()
        agent = defaults.string(forKey: "agent").flatMap(AgentID.init) ?? .claude
        pickedModels = defaults.dictionary(forKey: "models") as? [String: String] ?? [:]
        address = defaults.string(forKey: "mcpAddress") ?? ""
        opensRecordsOnServerSite = defaults.bool(forKey: "recordsOnServerSite")
    }

    // MARK: Agents

    var status: AgentStatus? { statuses[agent] }
    var isReady: Bool { status?.state == .ready }
    var anyAgentReady: Bool { statuses.values.contains { $0.state == .ready } }

    var modelID: String? {
        let picked = pickedModels[agent.rawValue]
        return status?.models.contains { $0.id == picked } == true ? picked : status?.defaultModel
    }

    func pick(agent: AgentID) {
        self.agent = agent
        defaults.set(agent.rawValue, forKey: "agent")
    }

    func pick(model: String) {
        pickedModels[agent.rawValue] = model
        defaults.set(pickedModels, forKey: "models")
    }

    /// Looks for the agents and the MCP server again
    func check() async {
        guard !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        let hadReady = anyAgentReady, firstCheck = statuses.isEmpty
        async let claude = AgentID.claude.status()
        async let codex = AgentID.codex.status()
        async let server = hasServer ? endpoint.status() : nil
        let checked = endpoint
        statuses = await [.claude: claude, .codex: codex]
        let result = await server
        if checked == endpoint { endpointStatus = result }
        lastCheck = Date()

        // Connect to whichever agent is ready, unless the user picked one
        if !isReady, defaults.string(forKey: "agent") == nil, let ready = AgentID.allCases.first(where: { statuses[$0]?.state == .ready }) {
            agent = ready
        }
        if !anyAgentReady, firstCheck || hadReady {
            let installed = AgentID.allCases.first { statuses[$0]?.state == .signedOut }
            notifier.post(title: installed.map { "\($0.name) isn’t signed in" } ?? "No AI agent is available",
                          body: installed == nil ? "Install Claude Code or Codex to ask the catalog questions. The app will guide you."
                              : "Sign in to start asking the catalog questions.")
        } else if anyAgentReady, !hadReady, !firstCheck {
            notifier.post(title: "\(agent.name) is ready", body: "You can now ask the Cornell catalog questions.")
        }
    }

    /// When the app comes to the front: quietly notice an agent installed or signed in elsewhere
    func checkIfNeeded() async {
        let working = isReady && endpointStatus?.isUp == true
        if Date().timeIntervalSince(lastCheck) > (working ? 600 : 3) { await check() }
    }

    // MARK: Installing and signing in

    struct SetupRun {
        enum Step { case install, signIn }
        var step: Step
        var log = ""
        var failed: String?
        var process: CLIProcess?

        var isRunning: Bool { process != nil }
        /// The sign-in page, in case the browser didn't open
        var page: URL? {
            log.matches(of: /https:\/\/[^\s]+/).lazy.compactMap { URL(string: String($0.0)) }
                .first { $0.host()?.hasPrefix("localhost") == false }
        }
    }

    func install(_ agent: AgentID) {
        run(.install, agent) { agent.installer() }
    }

    func signIn(_ agent: AgentID) {
        run(.signIn, agent) { await agent.signIn() }
    }

    private func run(_ step: SetupRun.Step, _ agent: AgentID, _ make: @escaping () async -> CLIProcess?) {
        guard setups[agent]?.isRunning != true else { return }
        Task {
            guard let process = await make() else { return await check() }
            var run = SetupRun(step: step, process: process)
            do {
                let output = try process.start(keepInputOpen: step == .signIn)
                setups[agent] = run
                for await event in output {
                    switch event {
                    case .stdout(let data), .stderr(let data):
                        let text = String(decoding: data, as: UTF8.self).replacing(/\u{1B}\[[0-9;?]*[A-Za-z]/, with: "")
                        // Read first, then written: doing both in one statement is an exclusivity crash
                        let log = (setups[agent]?.log ?? "") + text
                        setups[agent]?.log = String(log.suffix(8000))
                    case .exit(let code):
                        guard setups[agent]?.process === process else { return } // cancelled
                        setups[agent]?.process = nil
                        if code != 0 {
                            setups[agent]?.failed = step == .install ? "The installer didn’t finish." : "Sign-in didn’t finish."
                        }
                    }
                }
            } catch {
                run.process = nil
                run.failed = error.localizedDescription
                setups[agent] = run
            }
            while isChecking { try? await Task.sleep(for: .milliseconds(100)) } // that check began before this finished
            await check()
            let state = statuses[agent]?.state
            if setups[agent] != nil, setups[agent]?.failed == nil, step == .install ? state == .notInstalled : state != .ready {
                setups[agent]?.failed = step == .install ? "The installer finished, but \(agent.name) can’t be found." : "\(agent.name) still isn’t signed in."
            }
            if setups[agent]?.failed == nil {
                setups[agent] = nil
                if step == .signIn, statuses[agent]?.state == .ready { pick(agent: agent) }
            }
        }
    }

    func cancelSetup(_ agent: AgentID) {
        let process = setups[agent]?.process
        setups[agent] = nil
        process?.stop()
    }

    func sendSignInCode(_ code: String, to agent: AgentID) {
        setups[agent]?.process?.send(code.trimmingCharacters(in: .whitespacesAndNewlines) + "\n")
    }

    // MARK: The catalog

    /// False until the user has said where the catalog's MCP server is
    var hasServer: Bool { (try? CatalogEndpoint(address)) != nil }
    var endpoint: CatalogEndpoint { (try? CatalogEndpoint(address)) ?? .unset }
    var links: LinkPolicy { LinkPolicy(site: opensRecordsOnServerSite ? endpoint.site : nil) }

    /// The first MCP server: kept only once it has answered as a catalog
    func connect(to text: String) async throws {
        let new = try CatalogEndpoint(text)
        let status = await new.status()
        switch status {
        case .down(let reason): throw CatalogEndpoint.Problem(message: "Couldn’t connect. \(reason)")
        case .up(_, let tools):
            guard tools.contains("search") else { throw CatalogEndpoint.Problem(message: "This is an MCP server, but not a library catalog’s: it has no search tool.") }
        }
        defaults.set(new.url.absoluteString, forKey: "mcpAddress")
        endpointStatus = status
        address = new.url.absoluteString
    }

    /// Saves another MCP server. The next question starts a new chat with it.
    func setAddress(_ text: String) async throws {
        let new = try CatalogEndpoint(text)
        if new != endpoint {
            stop()
            newChat()
            endpointStatus = nil
        }
        address = new.url.absoluteString
        defaults.set(address, forKey: "mcpAddress")
        await checkEndpoint()
    }

    func checkEndpoint() async {
        guard hasServer else { return endpointStatus = nil }
        let checked = endpoint
        let result = await checked.status()
        if checked == endpoint { endpointStatus = result }
    }

    // MARK: Conversations

    var current: Conversation? { conversations.first { $0.id == selectedID } }
    var isAnswering: Bool { answeringID != nil }

    /// Goes up with each new chat, so the question box takes the cursor even if an empty chat was showing
    private(set) var newChats = 0

    func newChat() {
        page = nil
        selectedID = nil
        newChats += 1
    }

    func askLibrarian() {
        showWindow()
        confirmsLibrarian = true
    }

    func delete(_ id: UUID) {
        if answeringID == id { stop() }
        history.remove(id)
        conversations.removeAll { $0.id == id }
        if selectedID == id { selectedID = nil }
    }

    func deleteAll() {
        stop()
        conversations.forEach { history.remove($0.id) }
        conversations = []
        selectedID = nil
    }

    func stop() {
        answer?.cancel()
    }

    /// Asks in a new chat from outside the window: the question box, or another app's Services menu.
    /// When it can't be asked now, it waits in the question field.
    func askFromElsewhere(_ text: String) {
        NSApp.activate()
        showWindow()
        newChat()
        draft = text
        Task {
            if statuses.isEmpty || isChecking {
                await check()
                while isChecking { try? await Task.sleep(for: .milliseconds(100)) }
            }
            if draft == text, selectedID == nil { ask(text) }
        }
    }

    /// Has the agent read titles out of a document, with no tools at all
    func readTitles(in document: String) async throws -> (entries: [ListEntry], dropped: Int) {
        guard isReady else { throw CatalogEndpoint.Problem(message: "\(agent.name) isn’t ready, and it’s needed to read titles out of ordinary text. Use a spreadsheet, or list one title per line.") }
        let question = Question(text: "<document>\n\(document)\n</document>", agent: agent, model: modelID, sessionID: nil, mcpURL: nil, instructions: ListReader.instructions)
        for await event in AgentRunner.ask(question) {
            switch event {
            case .failed(let message): throw CatalogEndpoint.Problem(message: message)
            case .done(_, let answer):
                guard let reply = ListReader.reply(answer, document: document) else { throw CatalogEndpoint.Problem(message: "\(agent.name) couldn’t list the titles in this document.") }
                return reply
            default: break
            }
        }
        throw CancellationError()
    }

    func ask(_ text: String) {
        let text = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(4000))
        guard !text.isEmpty, !isAnswering, isReady, hasServer else { return }
        let agent = agent, modelID = modelID
        var chat = current ?? Conversation()
        // A session belongs to one agent: switching agent starts a new one (switching model doesn't)
        if let previous = chat.sessionAgent, previous != agent {
            chat.messages.append(Message(role: .divider, text: "Switched to \(agent.name), which hasn’t seen the messages above"))
            chat.sessionID = nil
            chat.sessionAgent = nil
        }
        let question = Question(text: text, agent: agent, model: modelID, sessionID: chat.sessionID, mcpURL: endpoint.url)
        chat.messages.append(Message(role: .user, text: text))
        chat.messages.append(Message(role: .assistant, text: "", agent: agent,
                                     model: status?.models.first { $0.id == modelID }?.label ?? modelID, status: "Thinking…"))
        chat.updatedAt = Date()
        conversations.removeAll { $0.id == chat.id }
        conversations.insert(chat, at: 0)
        selectedID = chat.id
        page = nil
        answeringID = chat.id
        draft = ""
        let id = chat.id
        answer = Task {
            await receive(question, into: id)
            finish(id)
        }
    }

    private func update(_ id: UUID, _ change: (inout Message) -> Void) {
        guard let i = conversations.firstIndex(where: { $0.id == id }), let last = conversations[i].messages.indices.last else { return }
        change(&conversations[i].messages[last])
    }

    private func receive(_ question: Question, into id: UUID) async {
        // Without its tools an agent would answer from memory; say so instead
        await checkEndpoint()
        if Task.isCancelled { return }
        if case .down(let reason) = endpointStatus {
            return update(id) { $0.error = "The catalog’s MCP server isn’t answering at \(address). \(reason)" }
        }

        // Words arrive faster than they need drawing, so they're added a few at a time
        var pending = "", drawn = Date.distantPast
        func flush() {
            guard !pending.isEmpty else { return }
            update(id) { $0.text += pending }
            pending = ""
            drawn = Date()
        }
        for await event in AgentRunner.ask(question) {
            if case .delta(let text) = event {
                pending += text
                if Date().timeIntervalSince(drawn) > 0.08 { flush() }
                continue
            }
            flush()
            switch event {
            case .delta: break
            case .model(let model): update(id) { $0.modelID = model }
            case .turn: update(id) { $0.text = "" }
            case .tool(let call):
                update(id) {
                    $0.tools.append(call)
                    $0.status = call.text
                }
            case .toolLinks(let call, let links):
                update(id) { message in
                    if let i = message.tools.firstIndex(where: { $0.id == call }) { message.tools[i].links = links }
                }
            case .done(let session, let answer):
                update(id) {
                    if !answer.isEmpty { $0.text = answer }
                    $0.status = nil
                }
                if let i = conversations.firstIndex(where: { $0.id == id }) {
                    conversations[i].sessionID = session
                    conversations[i].sessionAgent = question.agent
                }
            case .failed(let message): update(id) { $0.error = message }
            }
        }
        flush()
    }

    private func finish(_ id: UUID) {
        update(id) {
            $0.status = nil
            if $0.text.isEmpty, $0.error == nil { $0.error = "Stopped before an answer." }
        }
        answeringID = nil
        answer = nil
        guard let i = conversations.firstIndex(where: { $0.id == id }) else { return } // deleted meanwhile
        conversations[i].updatedAt = Date()
        do {
            try history.save(conversations[i])
            saveError = nil
        } catch {
            saveError = "This conversation couldn’t be saved: \(error.localizedDescription)"
        }
    }
}
