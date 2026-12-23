import Foundation
import Testing
@testable import CatalogCore

private let links = LinkPolicy(site: URL(string: "https://catalog.example.edu"))

private func json(_ text: String) -> [String: Any] {
    try! JSONSerialization.jsonObject(with: Data(text.utf8)) as! [String: Any]
}

@Suite struct EndpointTests {
    @Test(arguments: [
        ("https://catalog.example.edu/mcp", "https://catalog.example.edu/mcp"),
        ("  catalog.library.cornell.edu ", "https://catalog.library.cornell.edu/mcp"),
        ("https://example.edu/", "https://example.edu/mcp"),
        ("https://example.edu/api/v2/mcp?x=1", "https://example.edu/api/v2/mcp?x=1"),
        ("http://localhost:3000", "http://localhost:3000/mcp"),
        ("http://127.0.0.1:3000/mcp", "http://127.0.0.1:3000/mcp"),
    ]) func accepts(_ typed: String, _ expected: String) throws {
        #expect(try CatalogEndpoint(typed).url.absoluteString == expected)
    }

    @Test(arguments: ["", "http://catalog.library.cornell.edu/mcp", "ftp://example.edu", "file:///etc/passwd", "not a url"])
    func rejects(_ typed: String) {
        #expect(throws: CatalogEndpoint.Problem.self) { try CatalogEndpoint(typed) }
    }

    /// The user gives the address: nothing in the app may lead to a server by itself
    @Test func shipsWithoutAServer() {
        #expect(CatalogEndpoint.unset.url.host()?.hasSuffix(".invalid") == true)
        #expect(CatalogEndpoint.example.contains("example.edu"))
    }

    @Test func siteKeepsPort() throws {
        #expect(try CatalogEndpoint("http://localhost:3000/mcp").site.absoluteString == "http://localhost:3000")
    }

    @Test func readsJSONAndServerSentEvents() throws {
        #expect(try CatalogEndpoint.result(Data(#"{"result":{"a":1}}"#.utf8))["a"] as? Int == 1)
        #expect(try CatalogEndpoint.result(Data("event: message\ndata: {\"result\":{\"a\":2}}\n\n".utf8))["a"] as? Int == 2)
        #expect(throws: CatalogEndpoint.Problem.self) { try CatalogEndpoint.result(Data("<html>".utf8)) }
    }
}

@Suite struct LinkTests {
    @Test func movesCatalogLinksOnly() {
        #expect(links.resolve("https://catalog.library.cornell.edu/catalog/1?a=b")?.absoluteString == "https://catalog.example.edu/catalog/1?a=b")
        #expect(links.resolve("https://example.com/x")?.absoluteString == "https://example.com/x")
        #expect(links.resolve("/?q=bees")?.absoluteString == "https://catalog.example.edu/?q=bees")
        #expect(LinkPolicy(site: nil).resolve("https://catalog.library.cornell.edu/catalog/1")?.host() == "catalog.library.cornell.edu")
    }

    @Test(arguments: ["javascript:alert(1)", "file:///etc/passwd", "x-apple.systempreferences:"])
    func refusesOtherSchemes(_ href: String) {
        #expect(links.resolve(href) == nil)
        #expect(InlineMarkdown.attributed("[x](\(href))", links: links).runs.allSatisfy { $0.link == nil })
    }
}

@Suite struct ParserTests {
    @Test func claude() {
        var parser = ClaudeAgent.Parser()
        #expect(parser.parse(json(#"{"type":"system","subtype":"init","model":"claude-haiku-5-5"}"#)) == [.model("claude-haiku-5-5")])
        #expect(parser.parse(json(#"{"type":"stream_event","event":{"type":"message_start"}}"#)) == [.turn])
        #expect(parser.parse(json(#"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"Hi"}}}"#)) == [.delta("Hi")])
        #expect(parser.parse(json(#"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"input_json_delta","partial_json":"{"}}}"#)) == [])
        let tool = parser.parse(json(#"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t1","name":"mcp__catalog__search","input":{"query":"bees","formats":["Book"]}}]}}"#))
        guard case .tool(let call) = tool.first else { Issue.record("no tool"); return }
        #expect(call.name == "search" && call.text == "Searching the catalog for “bees” (Book)")
        let result = parser.parse(json(#"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t1","content":[{"type":"text","text":"{\"search\":{\"results_path\":\"/?q=bees\"}}"}]}]}}"#))
        guard case .toolLinks("t1", let found) = result.first else { Issue.record("no links"); return }
        #expect(found.results == "/?q=bees")
        #expect(parser.parse(json(#"{"type":"result","subtype":"success","is_error":false,"session_id":"s","result":"A"}"#)) == [.done(sessionID: "s", answer: "A")])
        #expect(parser.parse(json(#"{"type":"result","subtype":"success","is_error":true,"result":"Usage limit reached"}"#)) == [.failed("Usage limit reached")])
    }

    @Test func codex() {
        var parser = CodexAgent.Parser(sessionID: nil)
        #expect(parser.parse(json(#"{"type":"thread.started","thread_id":"T"}"#)) == [])
        #expect(parser.parse(json(#"{"type":"item.completed","item":{"id":"1","type":"agent_message","text":"Answer"}}"#)) == [.turn, .delta("Answer")])
        #expect(parser.parse(json(#"{"type":"turn.completed"}"#)) == [.done(sessionID: "T", answer: "Answer")])
        #expect(parser.parse(json(#"{"type":"turn.failed","error":{"message":"No"}}"#)) == [.failed("No")])
    }

    @Test func linesAcrossChunks() {
        var buffer = LineBuffer()
        #expect(buffer.append(Data("ab".utf8)).isEmpty)
        #expect(buffer.append(Data("c\nd\ne".utf8)).map { String(decoding: $0, as: UTF8.self) } == ["abc", "d"])
    }
}

@Suite struct LockdownTests {
    let question = Question(text: "q", agent: .claude, model: "sonnet", sessionID: "s1", mcpURL: URL(string: "https://x.edu/mcp")!)

    @Test func claudeHasNoToolsButTheCatalog() throws {
        let args = try ClaudeAgent.arguments(question)
        #expect(args[args.firstIndex(of: "--tools")! + 1] == "")
        #expect(args[args.firstIndex(of: "--allowedTools")! + 1] == "mcp__catalog")
        #expect(args.contains("--strict-mcp-config") && !args.contains("q"))
        #expect(args.suffix(2) == ["--resume", "s1"])
    }

    @Test func sandboxNeverOpensHome() {
        let profile = CodexAgent.sandboxProfile(directory: "/tmp", readable: [AgentEnvironment.home, "/Users", "/opt/homebrew/bin"])
        #expect(!profile.contains("(allow file-read* (subpath \"\(AgentEnvironment.home)\"))"))
        #expect(!profile.contains("(allow file-read* (subpath \"/Users\"))"))
        #expect(CodexAgent.installFolders(executable: "/h/.nvm/v22/bin/codex", binary: "/h/.nvm/v22/lib/node_modules/@openai/codex/bin/codex.js").contains("/h/.nvm/v22/lib/node_modules"))
    }
}

@Suite struct MarkdownTests {
    @Test func blocks() {
        let text = "Intro\nmore\n\n## Head\n- one\n  - two\n3. three\n\n| A | B |\n|---|---|\n| x \\| y | [z](https://a.b/) | extra |\n| only |\n\n```file:list.csv\nA,B\n1,2\n```\n---\n```\ncode"
        #expect(MarkdownBlock.parse(text) == [
            .paragraph("Intro more"), .heading(level: 2, "Head"),
            .list([.init(marker: "•", nested: false, text: "one"), .init(marker: "•", nested: true, text: "two"), .init(marker: "3.", nested: false, text: "three")]),
            .table(header: ["A", "B"], rows: [["x | y", "[z](https://a.b/)"], ["only", ""]]),
            .file(name: "list.csv", content: "A,B\n1,2", complete: true), .rule, .code("code"),
        ])
    }

    @Test func unfinishedFile() {
        #expect(MarkdownBlock.parse("```file:a.csv\nA") == [.file(name: "a.csv", content: "A", complete: false)])
    }

    @Test func strayPipesDoNotHang() {
        #expect(MarkdownBlock.parse("| a |\n| b |\n|").count == 1)
    }

    @Test func inline() {
        #expect(InlineMarkdown.html("**b** `c<` [t](https://catalog.library.cornell.edu/catalog/9) & <script>", links: links)
            == "<strong>b</strong> <code>c&lt;</code> <a href=\"https://catalog.example.edu/catalog/9\">t</a> &amp; &lt;script&gt;")
        #expect(InlineMarkdown.attributed("See https://example.com/a.", links: links).runs.compactMap(\.link).map(\.absoluteString) == ["https://example.com/a"])
    }
}

@Suite struct ExportTests {
    @Test func csvRoundTrip() {
        let rows = [["Title", "N"], ["a, \"b\"\nc", "1"], ["", "é"]]
        #expect(Spreadsheet.parse(Spreadsheet.csv(rows)) == rows)
        #expect(Spreadsheet.parse("a\tb\n1\t2") == [["a", "b"], ["1", "2"]])
    }

    @Test func columns() {
        #expect([0, 25, 26, 701, 702].map(Spreadsheet.column) == ["A", "Z", "AA", "ZZ", "AAA"])
    }

    @Test func workbookIsAValidZip() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).xlsx")
        defer { try? FileManager.default.removeItem(at: file) }
        try Spreadsheet.xlsx([["ID", "T"], ["007", "a & <b>"], ["12", "x"]]).write(to: file)
        let test = await CLIProcess.run("/usr/bin/unzip", ["-t", file.path], environment: [:])
        #expect(test.ok, "\(test.stdout)")
        let sheet = await CLIProcess.run("/usr/bin/unzip", ["-p", file.path, "xl/worksheets/sheet1.xml"], environment: [:])
        #expect(sheet.stdout.contains(">007</t>") && sheet.stdout.contains("<v>12</v>") && sheet.stdout.contains("a &amp; &lt;b&gt;"))
    }

    @Test func tableGainsLinks() {
        let table = "| Title |\n|---|\n| [Bees](https://catalog.library.cornell.edu/catalog/1) |"
        #expect(Export.sheet(table + "\n\ntext\n\n" + table, links: links) ==
            [["Title", "Link"], ["Bees", "https://catalog.example.edu/catalog/1"], [], ["Title", "Link"], ["Bees", "https://catalog.example.edu/catalog/1"]])
    }

    @Test(arguments: [("../../etc/x.csv", "x.csv"), ("list.exe", "list.exe.txt"), (".hidden", "hidden.txt"), ("Livres été.xlsx", "Livres été.xlsx")])
    func names(_ raw: String, _ expected: String) {
        #expect(Export.fileName(raw).name == expected)
    }
}

@Suite struct HistoryTests {
    @Test func savesWithoutStatus() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = HistoryStore(directory: folder)
        var chat = Conversation()
        chat.messages = [Message(role: .user, text: "Bees?"), Message(role: .assistant, text: "Yes", agent: .codex, status: "Thinking…")]
        try store.save(chat)
        let loaded = try #require(store.load().first)
        #expect(loaded.title == "Bees?" && loaded.messages[1].status == nil && loaded.messages[1].agent == .codex)
        store.remove(chat.id)
        #expect(store.load().isEmpty)
    }
}

@Suite struct ProcessTests {
    @Test func outputInputAndStatus() async {
        let result = await CLIProcess.run("/bin/sh", ["-c", "echo out; echo err >&2; exit 3"], environment: [:])
        #expect(!result.ok && result.stdout == "out\n" && result.stderr == "err\n")
        #expect(await !CLIProcess.run("/no/such/program", [], environment: [:]).ok)
    }

    @Test func stoppingStopsItsChildrenToo() async throws {
        let marker = "3\(Int.random(in: 1000...9999))" // a sleep nobody else is running
        #expect(await !CLIProcess.run("/bin/sh", ["-c", "sleep \(marker); true"], environment: [:], timeout: 0.5).ok)
        #expect(await !CLIProcess.run("/usr/bin/pgrep", ["-f", "sleep \(marker)"], environment: [:]).ok)
    }

    @Test func timeoutStopsIt() async {
        let start = Date()
        #expect(await !CLIProcess.run("/bin/sleep", ["30"], environment: [:], timeout: 0.5).ok)
        #expect(Date().timeIntervalSince(start) < 10)
    }
}

/// The server the live tests ask, given when running them so that none is written here
let liveAddress = ProcessInfo.processInfo.environment["CATALOG_LIVE"] ?? CatalogEndpoint.example

/// Real questions through the installed agents: `CATALOG_LIVE=<MCP address> swift test --filter LiveTests`
@Suite(.enabled(if: ProcessInfo.processInfo.environment["CATALOG_LIVE"] != nil)) struct LiveTests {
    @Test func endpoint() async throws {
        #expect(try await CatalogEndpoint(liveAddress).status().isUp)
    }

    @Test(arguments: AgentID.allCases) func answersAndFollowsUp(_ agent: AgentID) async throws {
        let status = await agent.status()
        try #require(status.state == .ready)
        let model = agent == .claude ? "haiku" : status.defaultModel
        let url = try CatalogEndpoint(liveAddress).url
        var session: String?
        for text in ["Find one book about beekeeping. One sentence, with its link.", "Repeat its title only."] {
            var tools = 0, answer = ""
            for await event in AgentRunner.ask(Question(text: text, agent: agent, model: model, sessionID: session, mcpURL: url)) {
                switch event {
                case .tool: tools += 1
                case .done(let id, let final): session = id; answer = final
                case .failed(let message): Issue.record("\(agent.name): \(message)")
                default: break
                }
            }
            print("[\(agent.name)] tools: \(tools) answer: \(answer)")
            #expect(!answer.isEmpty)
        }
    }
}
