import Foundation

/// One item on the shelf, as the catalog's shelf browse lists it
public struct ShelfItem: Hashable, Sendable, Identifiable {
    public enum Place: String, CaseIterable, Sendable {
        case shelf = "On the shelf", out = "Not on the shelf", online = "Online", unknown = "Status not reported"
    }

    public var record: Record
    public var callNumber: String
    public var citation: String
    public var library: String?
    /// The libraries that have a copy, by name alone, and "Online"
    public var libraries: [String]
    public var place: Place

    public static let online = "Online"

    public var id: String { [record.id, callNumber, library ?? ""].joined(separator: "|") }

    init?(_ json: [String: Any]) {
        guard var record = Record(json), let callNumber = json["call_number"] as? String else { return nil }
        // Titles come with their statement of responsibility's punctuation
        record.title = record.title.trimmingCharacters(in: CharacterSet(charactersIn: " /:,;"))
        self.record = record
        self.callNumber = callNumber
        citation = json["citation"] as? String ?? record.title
        library = (json["library"] as? String)?.replacing(/\s*<br\s*\/?>\s*/.ignoresCase(), with: ", ")
        let status = json["status"] as? String ?? ""
        let isOnline = json["online"] as? Bool == true || status == "Online"
        // "Rare and Manuscript Collections (Non-Circulating) <br /> Library Annex" is two of them
        libraries = Self.names(json["library"] as? String ?? "")
        if isOnline { libraries.append(Self.online) } else if libraries.isEmpty { libraries = ["No library given"] }
        place = isOnline ? .online : status == "On the shelf" ? .shelf : .out
    }

    /// "Rare and Manuscript Collections (Non-Circulating) <br /> Library Annex" is two libraries. A reserve
    /// or reference shelf counts as the library it's in.
    static func names(_ text: String) -> [String] {
        text.replacing(/<br\s*\/?>|, (?=Library Annex|[A-Z][^,]*(?:Library|Collections))/.ignoresCase(), with: "\n").split(separator: "\n").map {
            $0.replacing(/\s*\([^)]*\)|\s+(?:Core Resource|Reserve|Reference|Special Collections)\s*$/, with: "").trimmingCharacters(in: .whitespaces)
        }.filter { !$0.isEmpty }.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    /// The call number as a spine label has it: "PR6019.O9 U4 1990" on four lines
    public var label: [String] {
        callNumber.replacing(/\.(?=[A-Za-z])/, with: " .").split(separator: " ").map(String.init)
    }
}

/// A stretch of the shelves that grows at either end
public struct Shelf: Sendable {
    public private(set) var items: [ShelfItem] = []
    public private(set) var atStart = false
    public private(set) var atEnd = false
    /// Call numbers with more books than the catalog lists at once, so some are missing here
    public private(set) var cutShort: [String] = []

    static let page = 40

    public init() {}

    public mutating func start(at callNumber: String, endpoint: CatalogEndpoint) async throws {
        self = Shelf()
        extend(try await Self.fetch(callNumber, "forward", at: endpoint), limit: Self.page)
        let after = items.count
        let before = try await Self.fetch(callNumber, "backward", at: endpoint)
        extendBack(before, limit: Self.page)
        landing = min(before.isEmpty ? 0 : items.count - after, max(0, items.count - 1))
    }

    public mutating func more(at endpoint: CatalogEndpoint) async throws {
        guard !atEnd, let last = items.last?.callNumber else { return }
        // The catalog starts at a call number, not at a book, so the last ones come again
        let known = items.count
        extend(try await Self.fetch(last, "forward", at: endpoint), limit: Self.page)
        if items.count == known, !atEnd {
            // More books share this call number than fit in one reply: go on after them
            cutShort.append(last)
            extend(try await Self.fetch(last + " 1", "forward", at: endpoint), limit: Self.page)
            if items.count == known { atEnd = true }
        }
    }

    public mutating func earlier(at endpoint: CatalogEndpoint) async throws {
        guard !atStart, let first = items.first?.callNumber else { return }
        extendBack(try await Self.fetch(first, "backward", at: endpoint), limit: Self.page)
    }

    private static func fetch(_ callNumber: String, _ direction: String, at endpoint: CatalogEndpoint) async throws -> [ShelfItem] {
        let json = try await endpoint.call("browse_call_numbers", ["call_number": callNumber, "direction": direction, "limit": page])
        return (json["entries"] as? [[String: Any]] ?? []).compactMap(ShelfItem.init)
    }

    mutating func extend(_ found: [ShelfItem], limit: Int) {
        if found.count < limit { atEnd = true }
        items += new(found)
    }

    /// `found` runs away from the shelf's start, nearest first
    mutating func extendBack(_ found: [ShelfItem], limit: Int) {
        var found = found
        if found.count < limit {
            atStart = true
        } else if let far = found.last?.callNumber {
            // Going back starts before a call number, so one that may be only partly here is left for next time
            let whole = found.prefix { $0.callNumber != far }
            if whole.isEmpty { cutShort.append(far) } else { found = Array(whole) }
        }
        items = new(found).reversed() + items
    }

    private func new(_ found: [ShelfItem]) -> [ShelfItem] {
        var known = Set(items.map(\.id))
        return found.filter { known.insert($0.id).inserted }
    }

    /// Where the call number asked for is, between what came before it and what's at and after it
    public private(set) var landing = 0

    public struct LibraryShelf: Sendable, Identifiable {
        public var name: String
        public var items: [ShelfItem]
        public var id: String { name }
    }

    /// The same stretch, library by library: the largest first, and what's online after the buildings
    public var libraries: [LibraryShelf] {
        var found: [String: [ShelfItem]] = [:]
        for item in items { for name in item.libraries { found[name, default: []].append(item) } }
        return found.map { LibraryShelf(name: $0.key, items: $0.value) }.sorted {
            ($0.name == ShelfItem.online ? 1 : 0, -$0.items.count, $0.name) < ($1.name == ShelfItem.online ? 1 : 0, -$1.items.count, $1.name)
        }
    }

    /// What the agent is asked about the books in view
    public static func question(about items: [ShelfItem]) -> String {
        guard let first = items.first, let last = items.last else { return "" }
        let books = items.map { "- \($0.callNumber): \($0.record.title.prefix(90)) (record \($0.record.id), \($0.place.rawValue.lowercased()))" }
        return "What does this part of the library’s shelves cover, in a sentence or two? Then suggest three to five of these to start with, linked, and say why. From \(first.callNumber) to \(last.callNumber):\n\n" + books.joined(separator: "\n")
    }
}

public extension CatalogEndpoint {
    /// The first call number on a record, including one that's only online
    func callNumber(of id: String) async throws -> String? {
        let json = try await call("get_record", ["id": id, "fields": ["callnumber_display"]])
        let value = (json["record"] as? [String: Any])?["callnumber_display"]
        return ((value as? [String])?.first ?? value as? String).flatMap { $0.isEmpty ? nil : $0 }
    }
}

public extension CallNumber {
    /// Whether someone typing this means a call number, and not an author, a title or a subject
    static func isLikely(_ text: String) -> Bool {
        let text = text.trimmingCharacters(in: .whitespaces).uppercased()
        // The Library of Congress has no classes I, O, W, X or Y, and three letters only under D and K
        let shelves = /^(?:(?:ASIA RARE|RARE BOOKS?|WILLIS ROOM|OVERSIZE|\+{1,2})\s+)/
        if text.wholeMatch(of: /(?:[A-HJ-NP-VZ][A-Z]?|[DK][A-Z]{2})/) != nil { return true }
        if text.firstMatch(of: /^(?:THESIS|ARCHIVES|DVD|CD|VIDEODISC|VIDEO|MICROFILM|FILM|FICHE)\s+(?:[A-Z]{1,3}\s*)?\d/) != nil { return true }
        let rest = text.replacing(shelves, with: "")
        return rest.firstMatch(of: /^(?:[DK][A-Z]{2}|[A-HJ-NP-VZ][A-Z]?)\s*\d{1,4}(?:\.\d+)?(?:[\s.]|$)/) != nil
    }
}

/// What the words in the shelf's search box are
public enum ShelfField: String, CaseIterable, Sendable {
    case any = "Any field", author = "Author", title = "Title", subject = "Subject", callNumber = "Call number"
}

/// Books to choose from when what was typed isn't a call number
public struct ShelfMatches: Sendable, Identifiable {
    public var title: String
    public var records: [Record]
    /// How many the catalog has, other editions included
    public var total: Int
    public var id: String { title }

    /// The heading for a person among the catalog's authors: "Stephen King" is "King, Stephen, 1947-"
    static func heading(for name: String, among headings: [String]) -> String? {
        func words(_ text: String) -> [String] {
            text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).split { !$0.isLetter }.map(String.init)
        }
        let wanted = words(name)
        guard !wanted.isEmpty else { return nil }
        return headings.first { heading in
            // One word has to be a whole surname, or "beekeeping" would find the American Beekeeping Federation
            wanted.count == 1 ? words(String(heading.prefix { $0 != "," })) == wanted : Set(wanted).isSubset(of: words(heading))
        }
    }

    /// Books that match in the chosen field, or in each of them. `progress` gets each group as it comes.
    public static func find(_ text: String, in field: ShelfField = .any, at endpoint: CatalogEndpoint, progress: @MainActor ([ShelfMatches]) -> Void) async throws {
        guard field == .any else {
            var groups: [ShelfMatches] = []
            if field == .author, let own = try await works(by: text, limit: 40, at: endpoint) { groups.append(own) }
            await progress(groups)
            let shown = Set(groups.flatMap(\.records).map(\.id))
            if let rest = try await matches(text, in: field, limit: 40, without: shown, at: endpoint) { groups.append(rest) }
            return await progress(groups)
        }
        // "Stephen King" is most likely a person, and "Games" most likely isn't, though there's an author of that name
        let order: [ShelfField] = text.contains(" ") ? [.author, .title, .subject] : [.title, .subject, .author]
        var groups: [ShelfMatches] = [], shown: Set<String> = [], problem: Error?
        for field in order {
            do {
                // The catalog can take too long over one of these, which shouldn't lose the others
                let found = field == .author ? try await works(by: text, limit: 8, at: endpoint) : try await matches(text, in: field, limit: 8, without: shown, at: endpoint)
                guard let found else { continue }
                groups.append(found)
                shown.formUnion(found.records.map(\.id))
                await progress(groups)
            } catch {
                try Task.checkCancellation()
                problem = error
            }
        }
        if groups.isEmpty, let problem { throw problem }
    }

    /// Works by the author of that name, if there is one
    private static func works(by name: String, limit: Int, at endpoint: CatalogEndpoint) async throws -> ShelfMatches? {
        let authors = try await endpoint.call("search", ["query": name, "search_field": "author", "per_page": 1])
        let facet = (authors["facets"] as? [String: [String: Any]])?["Author, etc."]?["values"] as? [[String: Any]] ?? []
        guard let heading = heading(for: name, among: facet.compactMap { $0["value"] as? String }) else { return nil }
        let page = try await endpoint.search(["query": name, "search_field": "author", "filters": ["Author, etc.": [heading]], "per_page": 50])
        // Works by someone come before those they only had a hand in
        let own = page.records.filter { $0.author?.hasPrefix(heading) == true }
        let records = distinct(own.isEmpty ? page.records : own, limit: limit)
        return records.isEmpty ? nil : ShelfMatches(title: "By \(heading)", records: records, total: page.total)
    }

    private static func matches(_ text: String, in field: ShelfField, limit: Int, without shown: Set<String>, at endpoint: CatalogEndpoint) async throws -> ShelfMatches? {
        var search: [String: Any] = ["query": text, "search_field": field.rawValue.lowercased(), "per_page": 50]
        // By subject, video games and websites can come first, and they have no place on a shelf
        if field == .subject { search["filters"] = ["Format": ["Book"]] }
        let page = try await endpoint.search(search)
        let records = distinct(page.records.filter { !shown.contains($0.id) }, limit: limit)
        let title = switch field {
        case .author: shown.isEmpty ? "Author matches" : "Other author matches"
        case .subject: "Books on this subject"
        default: "Title matches"
        }
        return records.isEmpty ? nil : ShelfMatches(title: title, records: records, total: page.total)
    }

    /// One of each title by the same author: editions sit side by side on the shelf anyway
    static func distinct(_ records: [Record], limit: Int) -> [Record] {
        var seen: Set<String> = []
        return Array(records.filter { seen.insert("\($0.title)|\($0.author ?? "")".lowercased()).inserted }.prefix(limit))
    }
}
