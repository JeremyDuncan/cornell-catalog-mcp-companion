import Foundation

/// The catalog's MCP server. The user says where it is when the app first opens; no address ships with the app.
public struct CatalogEndpoint: Equatable, Sendable {
    /// What an address looks like, for hints. Not a real server.
    public static let example = "https://catalog.example.edu/mcp"
    /// Stands in until there's an address. Names ending in .invalid never lead anywhere.
    public static let unset = try! CatalogEndpoint("https://not-set.invalid/mcp")
    /// The library's public website, where record links in tool results point, whichever server answered
    static let production = URL(string: "https://catalog.library.cornell.edu")!

    public var url: URL

    /// Accepts "catalog.example.edu", with or without https:// and /mcp. Plain http only for this computer.
    public init(_ address: String) throws {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") { text = "https://" + text }
        guard var parts = URLComponents(string: text), let host = parts.host, !host.isEmpty, !host.contains(" ") else {
            throw Problem(message: "That isn’t a web address. It should look like \(Self.example)")
        }
        parts.scheme = parts.scheme?.lowercased()
        let local = ["localhost", "127.0.0.1", "[::1]", "::1"].contains(host) || host.hasSuffix(".localhost") || host.hasSuffix(".local")
        guard parts.scheme == "https" || (parts.scheme == "http" && local) else {
            throw Problem(message: "The address must start with https:// (http:// works only for a server on this computer).")
        }
        if parts.path.isEmpty || parts.path == "/" { parts.path = "/mcp" }
        parts.fragment = nil
        guard let url = parts.url else { throw Problem(message: "That isn’t a web address.") }
        self.url = url
    }

    public struct Problem: LocalizedError, Equatable {
        public var message: String
        public init(message: String) { self.message = message }
        public var errorDescription: String? { message }
    }

    /// The server takes only so many requests a minute (120, when this was written)
    struct Busy: LocalizedError {
        var wait: Double
        var errorDescription: String? { "The catalog is getting too many requests. Wait a minute and try again." }
    }

    /// The server's own site, e.g. https://catalog.example.edu
    public var site: URL {
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        parts.path = ""
        parts.query = nil
        return parts.url!
    }

    public enum Status: Equatable, Sendable {
        case up(server: String, tools: [String])
        case down(String)

        public var isUp: Bool { if case .up = self { true } else { false } }
    }

    /// Connects as an MCP client would (initialize, then tools/list) to see whether the server answers
    public func status() async -> Status {
        do {
            let (hello, response) = try await send(id: 1, "initialize", [
                "protocolVersion": "2025-06-18", "capabilities": [:] as [String: Any],
                "clientInfo": ["name": "catalog-mcp-macos", "version": "1.0"],
            ])
            let session = response.value(forHTTPHeaderField: "Mcp-Session-Id")
            if session != nil { _ = try? await send(id: nil, "notifications/initialized", nil, session: session) }
            let (listing, _) = try await send(id: 2, "tools/list", [:], session: session)
            let tools = (listing["tools"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
            guard !tools.isEmpty else { return .down("The server answered but offers no tools.") }
            let info = hello["serverInfo"] as? [String: Any]
            return .up(server: (info?["title"] ?? info?["name"]) as? String ?? url.host() ?? "MCP server", tools: tools)
        } catch {
            return .down(error.localizedDescription)
        }
    }

    /// Calls one catalog tool and returns its JSON. Calls go one at a time, since the server slows down
    /// under several at once, and a call it says took too long is tried again.
    public func call(_ tool: String, _ arguments: [String: Any]) async throws -> [String: Any] {
        await Self.gate.acquire()
        do {
            let result = try await callWithRetries(tool, arguments)
            await Self.gate.release()
            return result
        } catch {
            await Self.gate.release()
            throw error
        }
    }

    private static let gate = Gate()

    private func callWithRetries(_ tool: String, _ arguments: [String: Any]) async throws -> [String: Any] {
        for pause in [2.0, 5.0, 10.0, nil] {
            try Task.checkCancellation()
            let result: [String: Any]
            do {
                (result, _) = try await send(id: 1, "tools/call", ["name": tool, "arguments": arguments], patience: 30)
            } catch let busy as Busy where pause != nil {
                try await Task.sleep(for: .seconds(min(busy.wait, 60) + 1))
                continue
            }
            let text = (result["content"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined() ?? ""
            if result["isError"] as? Bool != true {
                guard let json = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else {
                    throw Problem(message: "The catalog sent an answer this app can’t read.")
                }
                return json
            }
            guard text.contains("too long"), let pause else { throw Problem(message: text.isEmpty ? "The catalog reported an error." : text) }
            try await Task.sleep(for: .seconds(pause))
        }
        throw Problem(message: "The catalog took too long to answer.")
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 40
        return URLSession(configuration: configuration)
    }()

    private func send(id: Int?, _ method: String, _ params: [String: Any]?, session: String? = nil, patience: TimeInterval = 8) async throws -> ([String: Any], HTTPURLResponse) {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = patience
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        if let session { request.setValue(session, forHTTPHeaderField: "Mcp-Session-Id") }
        var body: [String: Any] = ["jsonrpc": "2.0", "method": method]
        body["id"] = id
        body["params"] = params
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await Self.session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw Problem(message: "The server didn’t answer over HTTP.") }
        if http.statusCode == 429 { throw Busy(wait: http.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) ?? 60) }
        guard (200..<300).contains(http.statusCode) else { throw Problem(message: "The server answered with HTTP error \(http.statusCode).") }
        if id == nil { return ([:], http) }
        return (try Self.result(data), http)
    }

    /// The `result` of a JSON-RPC reply, sent as JSON or as server-sent events
    static func result(_ data: Data) throws -> [String: Any] {
        let text = String(decoding: data, as: UTF8.self)
        let candidates = [text] + text.split(whereSeparator: \.isNewline).filter { $0.hasPrefix("data:") }.map { String($0.dropFirst(5)) }
        for candidate in candidates {
            guard let json = try? JSONSerialization.jsonObject(with: Data(candidate.utf8)) as? [String: Any] else { continue }
            if let result = json["result"] as? [String: Any] { return result }
            if let message = (json["error"] as? [String: Any])?["message"] as? String { throw Problem(message: message) }
        }
        throw Problem(message: "The address answers, but not as an MCP server.")
    }
}

/// Lets one caller through at a time
private actor Gate {
    private var isBusy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func acquire() async {
        guard isBusy else { return isBusy = true }
        await withCheckedContinuation { waiting.append($0) }
    }

    func release() {
        if waiting.isEmpty { isBusy = false } else { waiting.removeFirst().resume() }
    }
}

/// Where links in answers go. Record links always point at the production catalog; with a `site` they
/// go to that catalog instead.
public struct LinkPolicy: Equatable, Sendable {
    public var site: URL?

    public init(site: URL?) { self.site = site }

    /// http(s) links only, with catalog links moved to the chosen site
    public func resolve(_ href: String) -> URL? {
        let base = site ?? CatalogEndpoint.production
        guard let url = URL(string: href, relativeTo: base)?.absoluteURL, ["http", "https"].contains(url.scheme?.lowercased()) else { return nil }
        guard let site, url.host() == CatalogEndpoint.production.host(), var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        parts.scheme = site.scheme
        parts.host = site.host()
        parts.port = site.port
        return parts.url
    }
}
