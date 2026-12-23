import Foundation

public struct SavedItem: Codable, Hashable, Sendable, Identifiable {
    public var record: Record
    public var source: CitationSource?
    public var availability: Availability?
    public var addedAt = Date()

    public var id: String { record.id }
    public init(_ record: Record) { self.record = record }
}

public extension [SavedItem] {
    /// For a spreadsheet, header first
    func rows(links: LinkPolicy) -> [[String]] {
        [["Title", "Author", "Year", "Format", "Library", "Call number", "Availability", "Online link", "Record"]] + map { item in
            [item.source?.fullTitle ?? item.record.title, item.record.author ?? "", item.record.yearNumber.map(String.init) ?? item.record.year ?? "", item.record.format ?? "",
             unique(item.availability?.copies.map(\.library) ?? []), unique(item.availability?.copies.map(\.callNumber) ?? []),
             item.availability?.summary ?? "Not checked", item.availability?.online.first ?? "", links.resolve(item.record.address)?.absoluteString ?? item.record.address]
        }
    }

    private func unique(_ values: [String]) -> String {
        values.reduce(into: [String]()) { if !$1.isEmpty, !$0.contains($1) { $0.append($1) } }.joined(separator: "; ")
    }
}

/// Library of Congress shelf order: "QA76 .A" comes before "QA100", and ".B53" before ".B6"
public struct CallNumber: Comparable, Sendable {
    let prefix: String      // "Asia Rare" and the like, shelved apart
    let letters: String
    let number: Double
    let rest: [Part]

    enum Part: Comparable, Sendable {
        case number(Double)     // a year or volume, by value
        case cutter(String)     // a letter, then digits read as a decimal

        static func < (a: Part, b: Part) -> Bool {
            switch (a, b) {
            case (.number(let x), .number(let y)): x < y
            case (.cutter(let x), .cutter(let y)): x < y
            case (.number, .cutter): true
            case (.cutter, .number): false
            }
        }
    }

    public init(_ text: String) {
        let upper = text.uppercased()
        guard let match = upper.firstMatch(of: /(?:^|\s)([A-Z]{1,3})\s*(\d{1,4}(?:\.\d+)?)(?=[\s.]|$)/) else {
            prefix = upper; letters = ""; number = 0; rest = []
            return
        }
        prefix = upper[..<match.range.lowerBound].trimmingCharacters(in: .whitespaces)
        letters = String(match.1)
        number = Double(match.2) ?? 0
        rest = upper[match.range.upperBound...].matches(of: /[A-Z]+\d*|\d+/).map { part in
            part.0.first!.isNumber ? .number(Double(part.0) ?? 0) : .cutter(String(part.0))
        }
    }

    public static func < (a: CallNumber, b: CallNumber) -> Bool {
        if a.prefix != b.prefix { return a.prefix < b.prefix }
        if a.letters != b.letters { return a.letters < b.letters }
        if a.number != b.number { return a.number < b.number }
        return a.rest.lexicographicallyPrecedes(b.rest)
    }
}

public enum ShelfSlip {
    struct Line { var title: String; var author: String; var copy: Availability.Copy }

    /// Each library's copies in shelf order. Copies all checked out come with a note.
    static func libraries(_ items: [SavedItem]) -> [(name: String, lines: [Line])] {
        let lines = items.flatMap { item in
            let names = (item.source.map { $0.authors + $0.editors } ?? []).map(\.inverted).joined(separator: "; ")
            return (item.availability?.copies ?? []).filter { !$0.callNumber.isEmpty }.map {
                Line(title: item.source?.fullTitle ?? item.record.title, author: names.isEmpty ? item.record.author ?? "" : names, copy: $0)
            }
        }
        return Dictionary(grouping: lines) { $0.copy.library }.sorted { $0.key < $1.key }.map { name, lines in
            (name, lines.sorted { CallNumber($0.copy.callNumber) < CallNumber($1.copy.callNumber) })
        }
    }

    public static func hasCopies(_ items: [SavedItem]) -> Bool { !libraries(items).isEmpty }

    public static func html(_ items: [SavedItem], date: Date = Date()) -> String {
        var body = "<h1>Shelf slip</h1><p class=\"meta\">Cornell University Library · \(date.formatted(date: .long, time: .shortened).escapedForXML)</p>"
        for library in libraries(items) {
            body += "<h2>\(library.name.escapedForXML)</h2><table>" + library.lines.map { line in
                let out = line.copy.available > 0 ? "" : "<br><em>Not on the shelf when checked</em>"
                let place = line.copy.location == library.name ? "" : "<br>\(line.copy.location.escapedForXML)"
                return "<tr><td class=\"box\">☐</td><td class=\"call\">\(line.copy.callNumber.escapedForXML)</td><td><strong>\(line.title.escapedForXML)</strong><br>\(line.author.escapedForXML)\(place)\(out)</td></tr>"
            }.joined() + "</table>"
        }
        let elsewhere = items.filter { ($0.availability?.copies ?? []).allSatisfy(\.callNumber.isEmpty) }
        if !elsewhere.isEmpty {
            body += "<h2>Not on a shelf</h2><ul>" + elsewhere.map { "<li>\(($0.source?.fullTitle ?? $0.record.title).escapedForXML) (\(($0.availability?.summary ?? "availability not checked").escapedForXML))</li>" }.joined() + "</ul>"
        }
        return """
        <!doctype html><html lang="en"><head><meta charset="utf-8"><title>Shelf slip</title><style>
        body{font:10.5pt/1.3 Helvetica,Arial,sans-serif;color:#000;margin:0}h1{font-size:15pt;margin:0}.meta{color:#555;margin:.1rem 0 .6rem}
        h2{font-size:12pt;margin:.8rem 0 .2rem}table{width:100%;border-collapse:collapse}td{border-bottom:1px solid #bbb;padding:.25rem .4rem;vertical-align:top}
        .box{width:1rem;font-size:13pt}.call{width:32%;font-weight:bold;font-size:11.5pt}tr{break-inside:avoid}ul{margin:.2rem 0;padding-left:1.2rem}
        </style></head><body>\(body)</body></html>
        """
    }
}
