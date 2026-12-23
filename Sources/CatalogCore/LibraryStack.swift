import Foundation

/// One library's own shelf around a book. The catalog's shelf browse mixes every library, so this pages
/// through a search instead: that library, one subject class, in call number order.
public struct LibraryStack: Sendable {
    public let library: String
    /// The part of the classification it runs through, such as "SF - Animal Culture"
    public let subject: String
    public let total: Int
    public private(set) var items: [ShelfItem] = []
    /// The item at or after the place asked for
    public private(set) var landing: ShelfItem.ID?

    private let filters: [String: [String]]
    private var pages: Range<Int>       // those loaded
    private var lastPage: Int { (total - 1) / Self.size }

    static let size = 20
    /// How far into a search the catalog goes
    static let reach = 10_000

    public var atStart: Bool { pages.lowerBound == 0 }
    public var atEnd: Bool { pages.upperBound > lastPage }

    private init(library: String, subject: String, total: Int, filters: [String: [String]], page: Int) {
        self.library = library
        self.subject = subject
        self.total = total
        self.filters = filters
        pages = page..<page
    }

    /// Nil when the catalog can't list this library's shelf here
    public static func open(_ library: String, near item: ShelfItem, at endpoint: CatalogEndpoint) async throws -> LibraryStack? {
        guard library != ShelfItem.online else { return nil }
        let locations = try await endpoint.call("facet_values", ["field": "Library Location", "sort": "count"])["values"] as? [[String: Any]] ?? []
        guard let location = facet(for: library, among: locations.compactMap { $0["value"] as? String }) else { return nil }
        let record = try await endpoint.call("get_record", ["id": item.record.id, "fields": ["lc_callnum_facet"]])["record"] as? [String: Any]
        let classes = (record?["lc_callnum_facet"] as? [String] ?? []).sorted { $0.components(separatedBy: " > ").count < $1.components(separatedBy: " > ").count }

        // The broadest class that's within reach, so there's as much shelf as possible either way
        for name in classes {
            let filters = ["Library Location": [location], "Call Number": [name]]
            let total = try await endpoint.search(["query": "", "filters": filters, "sort": "call number", "per_page": 1]).total
            guard total > 0 else { return nil }
            guard total <= reach else { continue }
            var low = 0, high = total
            while high - low > size / 4 { // close enough: it's found exactly once the page is here
                let middle = (low + high) / 2
                if CallNumber.isShelved(try await number(middle, filters, at: endpoint), before: item.callNumber) { low = middle + 1 } else { high = middle }
            }
            var stack = LibraryStack(library: library, subject: name.components(separatedBy: " > ").last ?? name, total: total, filters: filters, page: min(low, total - 1) / size)
            try await stack.more(at: endpoint)
            if low % size < size / 2 { try await stack.earlier(at: endpoint) } else { try await stack.more(at: endpoint) }
            guard !stack.items.isEmpty else { return nil }
            stack.landing = (stack.items.first { $0.record.id == item.record.id }
                ?? stack.items.first { !CallNumber.isShelved($0.callNumber, before: item.callNumber) } ?? stack.items.last)?.id
            return stack
        }
        return nil
    }

    /// The call number a record is sorted by
    private static func number(_ index: Int, _ filters: [String: [String]], at endpoint: CatalogEndpoint) async throws -> String {
        let page = try await endpoint.search(["query": "", "filters": filters, "sort": "call number", "per_page": 1, "page": index + 1])
        guard let id = page.records.first?.id else { return "" }
        let record = try await endpoint.call("get_record", ["id": id, "fields": ["callnum_sort"]])["record"] as? [String: Any]
        return record?["callnum_sort"] as? String ?? ""
    }

    public mutating func more(at endpoint: CatalogEndpoint) async throws {
        guard !atEnd else { return }
        let found = try await load(pages.upperBound, at: endpoint)
        pages = pages.lowerBound..<(pages.upperBound + 1)
        items += found
    }

    public mutating func earlier(at endpoint: CatalogEndpoint) async throws {
        guard !atStart else { return }
        let found = try await load(pages.lowerBound - 1, at: endpoint)
        pages = (pages.lowerBound - 1)..<pages.upperBound
        items = found + items
    }

    private func load(_ page: Int, at endpoint: CatalogEndpoint) async throws -> [ShelfItem] {
        let records = try await endpoint.search(["query": "", "filters": filters, "sort": "call number", "per_page": Self.size, "page": page + 1]).records
        let found = try await endpoint.availability(records.map(\.id))
        let known = Set(items.map(\.id))
        return records.compactMap { record in found[record.id].flatMap { ShelfItem(record, $0, at: library) } }.filter { !known.contains($0.id) }
    }

    /// The catalog's filter for a library: "Flower-Sprecher Veterinary Library" is under "Veterinary Library"
    static func facet(for library: String, among facets: [String]) -> String? {
        func words(_ text: String) -> Set<String> { Set(text.lowercased().split { !$0.isLetter }.map(String.init)).subtracting(["and"]) }
        let wanted = words(library)
        return facets.filter { !$0.contains(" > ") && words($0).isSubset(of: wanted) }.max { words($0).count < words($1).count }
    }
}

extension ShelfItem {
    /// A record as it stands in one library, with the number on that copy's own label
    init?(_ record: Record, _ availability: Availability, at library: String) {
        guard let copy = availability.copies.first(where: { Self.names($0.library).contains(library) && !$0.callNumber.isEmpty }) else { return nil }
        self.record = record
        callNumber = copy.callNumber
        citation = [record.author, record.title, record.publication].compactMap { $0 }.map { $0.hasSuffix(".") ? $0 : $0 + "." }.joined(separator: " ")
        self.library = copy.library
        libraries = [library]
        // With no count of items the catalog has no status for it: one such copy turned out to be missing
        place = copy.available > 0 || (copy.total == 0 && availability.isAvailable) ? .shelf : copy.total > 0 ? .out : .unknown
    }
}

extension CallNumber {
    /// Shelf order for the catalog's own sorted lists, where anything that isn't a Library of Congress
    /// number ("Microfiche 78") goes by its letters
    static func isShelved(_ a: String, before b: String) -> Bool {
        func parsed(_ text: String) -> CallNumber? {
            let number = CallNumber(text)
            return number.letters.isEmpty ? nil : CallNumber(String(text.uppercased().dropFirst(number.prefix.count)))
        }
        // A label can start with where it's kept, "Rare Books PS3561", which the list's own numbers don't
        guard let y = parsed(b) else { return a.uppercased() < b.uppercased() }
        let x = CallNumber(a)
        return x.letters.isEmpty || !x.prefix.isEmpty ? a.uppercased() < y.letters : x < y
    }
}
