import Foundation

extension SearchLinks {
    /// The catalog's own names for what the tools call facets and sorts
    private static let facets = [
        "Access": "online", "Format": "format", "Library Location": "location", "Author, etc.": "author_facet", "Language": "language_facet",
        "Subject": "fast_topic_facet", "Subject: Region": "fast_geo_facet", "Subject: Era": "fast_era_facet", "Genre": "fast_genre_facet",
        "Fiction/Non-Fiction": "subject_content_facet", "Hierarchy Facet": "hierarchy_facet", "Call Number": "lc_callnum_facet",
    ]
    private static let sorts = [
        "relevance": "score desc, pub_date_sort desc, title_sort asc", "year descending": "pub_date_sort desc, title_sort asc",
        "year ascending": "pub_date_sort asc, title_sort asc", "author A-Z": "author_sort asc, title_sort asc", "author Z-A": "author_sort desc, title_sort asc",
        "title A-Z": "title_sort asc, pub_date_sort desc", "title Z-A": "title_sort desc, pub_date_sort desc",
        "call number": "callnum_sort asc, pub_date_sort desc", "date acquired": "acquired_dt desc, title_sort asc",
    ]

    /// The catalog's results page and advanced search form for a search tool's arguments. Nil when
    /// the search has a filter that can't be put in a link, since the page would show something else.
    init?(tool: String, input: [String: Any]) {
        guard ["search", "advanced_search"].contains(tool), input["explain"] as? Bool != true else { return nil }
        var limits: [(String, String)] = []
        for (group, name) in [("filters", "f_inclusive"), ("filters_all", "f")] {
            for (facet, values) in (input[group] as? [String: Any] ?? [:]).sorted(by: { $0.key < $1.key }) {
                guard let field = Self.facets[facet], let values = values as? [String] else { return nil }
                limits += values.map { ("\(name)[\(field)][]", $0) }
            }
        }
        for (key, field) in [("formats", "format"), ("languages", "language_facet")] {
            limits += (input[key] as? [String] ?? []).map { ("f_inclusive[\(field)][]", $0) }
        }
        var ranges = input["ranges"] as? [String: [String: Any]] ?? [:]
        if let years = input["date_range"] as? [String: Any] { ranges["Publication Year"] = years }
        for (facet, range) in ranges {
            guard facet == "Publication Year", let begin = range["begin"], let end = range["end"] else { return nil }
            limits += [("range[pub_date_facet][begin]", "\(begin)"), ("range[pub_date_facet][end]", "\(end)")]
        }
        if let sort = input["sort"] as? String { limits.append(("sort", Self.sorts[sort] ?? sort)) }

        var rows: [(String, String)] = [], simple: [(String, String)] = []
        if tool == "search" {
            let query = input["query"] as? String ?? "", field = input["search_field"] as? String ?? "all_fields"
            simple = [("q", query), ("search_field", field)]
            if !query.isEmpty { rows = [("q_row[]", query), ("op_row[]", "AND"), ("search_field_row[]", field)] }
        } else {
            let joins = input["booleans"] as? [String] ?? []
            for (i, row) in (input["rows"] as? [[String: Any]] ?? []).enumerated() {
                if i > 0 { rows.append(("boolean_row[\(i)]", joins.indices.contains(i - 1) ? joins[i - 1] : "AND")) }
                rows += [("q_row[]", row["query"] as? String ?? ""), ("op_row[]", row["op"] as? String ?? "AND"), ("search_field_row[]", row["field"] as? String ?? "all_fields")]
            }
            guard !rows.isEmpty else { return nil }
            simple = rows + [("advanced_query", "yes"), ("search_field", "advanced")]
        }
        results = "/?" + Self.encode(simple + limits)
        edit = "/edit?" + Self.encode(rows + limits)
    }

    private static func encode(_ items: [(String, String)]) -> String {
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return items.map { "\($0.addingPercentEncoding(withAllowedCharacters: plain)!)=\($1.addingPercentEncoding(withAllowedCharacters: plain)!)" }.joined(separator: "&")
    }
}

public extension ToolCall {
    /// What was searched for, as a heading: “bees” in subject (Book)
    var title: String { text.replacing(/^Searching the catalog for\s/, with: "") }

    /// The catalog's pages for this search: the server's own links, or ones made from its arguments
    var pages: SearchLinks? {
        if let links { return links }
        guard let arguments, let input = try? JSONSerialization.jsonObject(with: Data(arguments.utf8)) as? [String: Any] else { return nil }
        return SearchLinks(tool: name, input: input)
    }
}

public extension Conversation {
    /// The catalog searches the agent made here, newest first, each once
    var searches: [ToolCall] {
        var seen: Set<String> = []
        return messages.flatMap(\.tools).reversed().filter { $0.pages.map { seen.insert($0.results).inserted } ?? false }
    }
}
