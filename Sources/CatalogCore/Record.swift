import Foundation

/// A catalog record, as searches return it
public struct Record: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var author: String?
    public var format: String?
    public var year: String?
    public var publication: String?
    public var edition: String?

    public init(id: String, title: String, author: String? = nil, format: String? = nil, year: String? = nil) {
        self.id = id
        self.title = title
        self.author = author
        self.format = format
        self.year = year
    }

    init?(_ json: [String: Any]) {
        guard let id = json["id"] as? String else { return nil }
        self.id = id
        title = json["title"] as? String ?? "Untitled"
        author = json["author"] as? String
        format = json["format"] as? String ?? (json["format"] as? [String])?.first
        year = json["publication_year"] as? String
        publication = json["publication"] as? String
        edition = json["edition"] as? String
    }

    /// Where the record is, before `LinkPolicy` moves it to the chosen site
    public var address: String { CatalogEndpoint.production.absoluteString + "/catalog/" + id }

    /// What the agent is asked about this one item. The record's number lets it look up the right one.
    public func question(_ text: String, callNumber: String? = nil) -> String {
        let details = [author, year, callNumber, "catalog record \(id)"].compactMap { $0 }.joined(separator: "; ")
        return "About “\(title.prefix(200))” (\(details)): \(text)"
    }

    /// "[2017]" and "c2010" as 2017 and 2010
    public var yearNumber: Int? { Self.year(in: year) }

    static func year(in text: String?) -> Int? {
        text?.firstMatch(of: /(?:^|\D)(1[4-9]\d\d|20\d\d)(?:\D|$)/).flatMap { Int($0.1) }
    }

    /// The records an answer links to, in order, each once
    public static func linked(in markdown: String, links: LinkPolicy) -> [Record] {
        let hosts = [CatalogEndpoint.production.host(), links.site?.host()].compactMap { $0 }
        var found: [Record] = []
        // A file the agent wrote repeats records already listed
        let text = markdown.replacing(/(?s)```.*?(```|$)/, with: "")
        for match in text.matches(of: /\[([^\]]+)\]\((https?:\/\/[^)\s]+)\)/) {
            guard let url = URL(string: String(match.2)), hosts.contains(url.host() ?? ""),
                  let id = url.path().wholeMatch(of: /\/catalog\/(\d+)\/?/)?.1, !found.contains(where: { $0.id == id }) else { continue }
            found.append(Record(id: String(id), title: InlineMarkdown.plain(String(match.1), links: links).text))
        }
        return found
    }
}

/// Where a record can be had, as the catalog last indexed it
public struct Availability: Codable, Hashable, Sendable {
    public struct Copy: Codable, Hashable, Sendable {
        public var library: String
        public var location: String
        public var callNumber: String
        public var available: Int
        public var total: Int
    }

    public var isAvailable: Bool
    public var summary: String
    public var online: [String]
    public var copies: [Copy]
    public var checkedAt = Date()

    init(_ json: [String: Any]) {
        isAvailable = json["available_now"] as? Bool ?? false
        func text(_ value: Any?) -> String? { // some locations and statuses have HTML line breaks in them
            (value as? String)?.replacing(/\s*<br\s*\/?>\s*/.ignoresCase(), with: ", ").replacing(/<[^>]+>/, with: "").trimmingCharacters(in: .whitespaces)
        }
        summary = text(json["summary"]) ?? "Unknown"
        online = (json["online_access"] as? [[String: Any]] ?? []).compactMap { $0["url"] as? String }
        copies = (json["copies"] as? [[String: Any]] ?? []).map { copy in
            Copy(library: text(copy["library"]) ?? text(copy["location"]) ?? "Library",
                 location: text(copy["location"]) ?? "", callNumber: text(copy["call_number"]) ?? "",
                 available: copy["available_items"] as? Int ?? 0, total: copy["total_items"] as? Int ?? 0)
        }
    }
}

public struct SearchPage: Sendable {
    public var total: Int
    public var records: [Record]
    /// First and last publication year among the results
    public var years: ClosedRange<Int>?

    init(_ json: [String: Any]) {
        total = json["total"] as? Int ?? 0
        records = (json["documents"] as? [[String: Any]] ?? []).compactMap(Record.init)
        let range = (json["facets"] as? [String: [String: Any]])?["Publication Year"]
        if let low = range?["min"] as? Int, let high = range?["max"] as? Int, low <= high { years = low...high }
    }
}

public extension CatalogEndpoint {
    func search(_ arguments: [String: Any], tool: String = "search") async throws -> SearchPage {
        SearchPage(try await call(tool, arguments))
    }

    /// Any number of records, ten to a call, which is the most the tool takes
    func availability(_ ids: [String]) async throws -> [String: Availability] {
        var found: [String: Availability] = [:]
        for start in stride(from: 0, to: ids.count, by: 10) {
            let json = try await call("check_availability", ["ids": Array(ids[start..<min(start + 10, ids.count)])])
            for record in json["records"] as? [[String: Any]] ?? [] {
                if let id = record["id"] as? String { found[id] = Availability(record) }
            }
        }
        return found
    }

    /// A record with what a citation needs
    func detail(_ id: String) async throws -> (Record, CitationSource) {
        let json = try await call("get_record", ["id": id, "fields": CitationSource.fields])
        guard let record = Record(json) else { throw Problem(message: "The catalog has no record \(id).") }
        return (record, CitationSource(json["record"] as? [String: Any] ?? [:], record: record))
    }
}

/// One value, or a list of them, kept in a JSON file in the app's support folder
public struct JSONFile<Value: Codable> {
    let url: URL

    public init(_ name: String, directory: URL = AgentEnvironment.supportDirectory) { url = directory.appending(path: name) }

    public func load() -> Value? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let value = try? JSONDecoder().decode(Value.self, from: data) { return value }
        // Unreadable: set aside, so that saving doesn't destroy it
        try? FileManager.default.moveItem(at: url, to: url.appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970))"))
        return nil
    }

    public func save(_ value: Value) throws {
        try JSONEncoder().encode(value).write(to: url, options: .atomic)
    }
}
