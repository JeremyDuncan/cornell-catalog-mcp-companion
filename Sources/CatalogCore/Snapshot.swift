import Foundation

/// How many records a topic has by year, format, language and library
public struct Snapshot: Codable, Hashable, Sendable {
    public struct Bar: Codable, Hashable, Sendable, Identifiable {
        public var label: String
        public var count: Int
        public var id: String { label }
    }

    public struct Chart: Codable, Hashable, Sendable, Identifiable {
        public var title: String
        public var bars: [Bar]
        public var note: String?
        public var id: String { title }
    }

    public static let fields = [("subject", "Subject"), ("all_fields", "Keyword"), ("title", "Title"), ("author", "Author"), ("lc_callnum", "Call number"), ("publisher", "Publisher")]

    public var topic: String
    public var field: String
    public var total: Int
    public var charts: [Chart] = []
    public var date = Date()

    /// Decades, with everything before the last eight together
    static func spans(_ years: ClosedRange<Int>) -> [(label: String, years: ClosedRange<Int>)] {
        let last = years.upperBound / 10 * 10, first = max(years.lowerBound / 10 * 10, last - 70)
        var spans = stride(from: first, through: last, by: 10).map { ("\($0)s", $0...min($0 + 9, max(years.upperBound, $0))) }
        if years.lowerBound < first { spans.insert(("Before \(first)", years.lowerBound...(first - 1)), at: 0) }
        return spans
    }

    /// Fills in chart by chart; `progress` gets each stage
    public static func take(_ topic: String, field: String, at endpoint: CatalogEndpoint, progress: @MainActor (Snapshot, String) -> Void) async throws -> Snapshot {
        let query: [String: Any] = ["query": topic, "search_field": field]
        let page = try await endpoint.search(query.merging(["per_page": 1, "sort": "year descending"]) { $1 })
        var snapshot = Snapshot(topic: topic, field: field, total: page.total)
        guard page.total > 0 else { return snapshot }

        for (facet, title, note) in [("Format", "By format", "A record can have more than one format."), ("Language", "By language", nil),
                                     ("Library Location", "By library", "Records with copies in several libraries count in each. Online-only records aren’t here.")] as [(String, String, String?)] {
            await progress(snapshot, title)
            var bars: [Bar] = [], number = 1, more = true
            while more, number <= 5 {
                let json = try await endpoint.call("facet_values", query.merging(["field": facet, "sort": "count", "page": number]) { $1 })
                bars += (json["values"] as? [[String: Any]] ?? []).compactMap { value in
                    guard let label = value["value"] as? String, let count = value["count"] as? Int, !label.contains(" > ") else { return nil } // "Olin > Maps" is counted in Olin
                    return Bar(label: label, count: count)
                }
                more = json["has_more"] as? Bool ?? false
                number += 1
            }
            snapshot.charts.append(Chart(title: title, bars: bars, note: note))
        }
        if let years = page.years {
            var bars: [Bar] = []
            for span in spans(years) {
                await progress(snapshot, "By year: \(span.label)")
                let range = ["begin": span.years.lowerBound, "end": span.years.upperBound]
                bars.append(Bar(label: span.label, count: try await endpoint.search(query.merging(["per_page": 1, "sort": "year descending", "date_range": range]) { $1 }).total))
            }
            snapshot.charts.insert(Chart(title: "By year published", bars: bars, note: nil), at: 0)
        }
        return snapshot
    }

    public var rows: [[String]] {
        [["Topic", "Chart", "Group", "Records"], [topic, "All", "Total", String(total)]] + charts.flatMap { chart in chart.bars.map { [topic, chart.title, $0.label, String($0.count)] } }
    }
}
