import Foundation

/// The catalog pages for a search a tool ran, when the catalog returns them
public struct SearchLinks: Codable, Equatable, Sendable {
    public var results: String
    public var edit: String?

    /// `content` is a tool result's content blocks; nil for anything that isn't a search with a page
    init?(toolResult content: Any?) {
        let texts = (content as? [[String: Any]])?.compactMap { $0["text"] as? String } ?? [content as? String].compactMap { $0 }
        for text in texts {
            guard let payload = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { continue }
            let search = payload["search"] as? [String: Any] ?? payload // `explain` puts them at the top level
            guard let results = (search["results_path"] ?? search["results_url"]) as? String else { continue }
            self.results = results
            edit = (search["edit_path"] ?? search["edit_url"]) as? String
            return
        }
        return nil
    }
}

/// One call to a catalog tool, kept with the answer for "Show tool usage"
public struct ToolCall: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var text: String
    public var links: SearchLinks?
    /// A search's own arguments (JSON), so it can be opened in the catalog
    public var arguments: String?

    init(id: String, tool: String, input: [String: Any]) {
        self.id = id
        name = tool.replacing(/^mcp__[^_]+__/, with: "") // "mcp__catalog__search" → "search"
        text = Self.describe(name, input)
        if ["search", "advanced_search"].contains(name), let data = try? JSONSerialization.data(withJSONObject: input, options: .sortedKeys) {
            arguments = String(decoding: data, as: UTF8.self)
        }
    }

    private static func list(_ value: Any?) -> String? {
        if let values = value as? [Any] { return values.isEmpty ? nil : values.map { "\($0)" }.joined(separator: ", ") }
        return value.map { "\($0)" }
    }

    private static func filters(_ input: [String: Any]) -> String {
        var parts = [list(input["formats"]), list(input["languages"])].compactMap { $0 }
        for (facet, values) in (input["filters"] as? [String: Any] ?? [:]).sorted(by: { $0.key < $1.key }) {
            parts.append("\(facet): \(list(values) ?? "")")
        }
        for (facet, range) in (input["ranges"] as? [String: [String: Any]] ?? [:]).sorted(by: { $0.key < $1.key }) {
            parts.append("\(facet): \(list(range["begin"]) ?? "")–\(list(range["end"]) ?? "")")
        }
        return parts.isEmpty ? "" : " (\(parts.joined(separator: "; ")))"
    }

    private static func field(_ value: Any?) -> String {
        guard let name = value as? String, name != "all_fields" else { return "" }
        return " in \(name)"
    }

    /// A short line for what a call does, shown while the agent works
    static func describe(_ tool: String, _ input: [String: Any]) -> String {
        switch tool {
        case "search":
            guard let query = input["query"] as? String, !query.isEmpty else { return "Browsing the catalog\(filters(input))" }
            return "Searching the catalog for “\(query)”\(field(input["search_field"]))\(filters(input))"
        case "advanced_search":
            let joins = input["booleans"] as? [String] ?? []
            let rows = (input["rows"] as? [[String: Any]] ?? []).enumerated().map { i, row in
                (i > 0 ? " \(joins.indices.contains(i - 1) ? joins[i - 1] : "AND") " : "") + "“\(row["query"] ?? "")”\(field(row["field"]))"
            }
            return "Advanced search: \(rows.isEmpty ? "…" : rows.joined())\(filters(input))"
        case "describe_search_options":
            return "Checking the catalog’s search options\(list(input["facet_fields"]).map { " (\($0))" } ?? "")"
        case "facet_values":
            return "Listing values of \(input["field"] ?? "a facet")\((input["query"] as? String).map { " for “\($0)”" } ?? "")"
        case "get_record", "fetch":
            return "Reading record \(input["id"] ?? "")"
        case "check_availability":
            let ids = input["ids"] as? [Any] ?? []
            return "Checking availability of \(ids.count == 1 ? "record \(ids[0])" : "\(ids.count) records")"
        case "browse_call_numbers":
            return "Browsing the shelf \(input["direction"] as? String == "backward" ? "before" : "from") \(input["call_number"] ?? "")"
        default:
            return "Using \(tool)"
        }
    }
}
