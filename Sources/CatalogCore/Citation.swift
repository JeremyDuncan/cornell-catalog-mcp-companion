import Foundation

/// What a citation is made of, taken from the catalog record. Nothing here comes from the AI agent.
public struct CitationSource: Codable, Hashable, Sendable {
    public struct Name: Codable, Hashable, Sendable {
        public var last: String     // the whole name, for an organization
        public var first: String
        public var suffix: String   // Jr., III

        var isOrganization: Bool { first.isEmpty }
        var inverted: String { [last, first, suffix].filter { !$0.isEmpty }.joined(separator: ", ") }
        var natural: String { ([first, last].filter { !$0.isEmpty }.joined(separator: " ")) + (suffix.isEmpty ? "" : suffix.hasPrefix("I") || suffix.hasPrefix("V") ? " \(suffix)" : ", \(suffix)") }
        /// "Carson, R. L."
        var initials: String {
            let letters = first.split(separator: " ").map { part in
                part.split(separator: "-").compactMap(\.first).map { "\($0)." }.joined(separator: "-")
            }.joined(separator: " ")
            return [last, letters, suffix].filter { !$0.isEmpty }.joined(separator: ", ")
        }
    }

    public var authors: [Name] = []
    public var editors: [Name] = []
    /// People the catalog lists without saying what they did, so a citation can't place them
    public var unplaced: [String] = []
    public var title: String
    public var subtitle: String?
    public var edition: String?
    public var place: String?
    public var publisher: String?
    public var year: Int?
    public var isbn: String?
    public var issn: String?
    public var format: String
    public var isEnglish: Bool
    public var address: String

    static let fields = ["title_display", "subtitle_display", "author_json", "author_addl_json", "pubplace_display", "publisher_display",
                         "pub_date_display", "edition_display", "isbn_display", "issn_display", "language_facet", "format"]

    init(_ json: [String: Any], record: Record) {
        func first(_ key: String) -> String? {
            let value = json[key] as? String ?? (json[key] as? [String])?.first
            return value.map(Self.trimmed).flatMap { $0.isEmpty ? nil : $0 }
        }
        title = first("title_display") ?? Self.trimmed(record.title)
        subtitle = first("subtitle_display")
        place = first("pubplace_display").map { Self.trimmed($0.replacing(/[\[\]?]/, with: "")) }
        publisher = first("publisher_display").map { $0.replacing(/^\[|\]$/, with: "") }
        if place?.localizedCaseInsensitiveContains("not identified") == true || place == "S.l" { place = nil }
        if publisher?.localizedCaseInsensitiveContains("not identified") == true || publisher == "s.n" { publisher = nil }
        year = Record.year(in: first("pub_date_display") ?? record.year)
        edition = (first("edition_display") ?? record.edition).map(Self.trimmed)
        isbn = first("isbn_display").flatMap { $0.firstMatch(of: /[\dXx-]{10,17}/).map { String($0.0) } }
        issn = first("issn_display").flatMap { $0.firstMatch(of: /\d{4}-\d{3}[\dXx]/).map { String($0.0) } }
        format = record.format ?? first("format") ?? "Book"
        isEnglish = first("language_facet") == "English"
        address = record.address

        let main = (json["author_json"] as? [String] ?? []).compactMap(Self.contributor)
        for person in main {
            // The main heading is the author unless the record says otherwise
            if person.role.contains("editor") { editors.append(person.name) } else { authors.append(person.name) }
        }
        for person in (json["author_addl_json"] as? [String] ?? []).compactMap(Self.contributor) where !(authors + editors).contains(person.name) {
            if person.role.contains("editor") { editors.append(person.name) }
            else if person.role.firstMatch(of: /\bauthor\b(?! of)/) != nil { authors.append(person.name) }
            else if person.role.isEmpty, person.isPerson { unplaced.append(person.name.natural) }
        }
    }

    private static func contributor(_ text: String) -> (name: Name, role: String, isPerson: Bool)? {
        guard let json = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              let heading = json["search1"] as? String ?? json["name1"] as? String else { return nil }
        let isPerson = (json["type"] as? String ?? "Personal Name") == "Personal Name"
        return (isPerson ? person(heading) : Name(last: trimmed(heading), first: "", suffix: ""),
                (json["relator"] as? String ?? "").lowercased(), isPerson)
    }

    /// "King, Martin Luther, Jr., 1929-1968" without the dates
    static func person(_ heading: String) -> Name {
        let parts = heading.replacing(/\s*\([^)]*\)/, with: "").components(separatedBy: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0.firstMatch(of: /\d|^(active|approximately|born|died)\b/) == nil }
        let suffix = parts.dropFirst(2).first { $0.wholeMatch(of: /(Jr|Sr)\.?|I{2,3}|IV|V/) != nil } ?? ""
        let first = parts.count > 1 ? parts[1] : ""
        // A final full stop belongs to an initial ("Dewey M."), not to a whole name ("Joanna.")
        return Name(last: trimmed(parts.first ?? heading), first: first.firstMatch(of: /(^|[\s.])\p{L}\.$/) != nil ? first : trimmed(first), suffix: suffix)
    }

    /// Without the punctuation library records end their parts with
    private static func trimmed(_ text: String) -> String {
        var text = text.trimmingCharacters(in: CharacterSet(charactersIn: " /:;,"))
        if text.hasSuffix("."), text.firstMatch(of: /(Inc|Ltd|Co|Corp|Jr|Sr|\b\p{Lu}|etc|ed|rev)\.$/) == nil { text.removeLast() }
        return text
    }

    /// "5th", or nil for a first edition, which citations leave out
    var editionLabel: String? {
        guard let edition else { return nil }
        if edition.firstMatch(of: /(?i)^(1st|first)\b/) != nil { return nil }
        let words = ["second": "2nd", "third": "3rd", "fourth": "4th", "fifth": "5th", "sixth": "6th", "seventh": "7th", "eighth": "8th", "ninth": "9th", "tenth": "10th"]
        var label = edition.replacing(/(?i)[,.]?\s*\b(edition|edn?)\b\.?/, with: "").trimmingCharacters(in: .whitespaces)
        if let short = words[label.lowercased()] { label = short }
        return label.isEmpty ? nil : label
    }

    var fullTitle: String { subtitle.map { "\(title): \($0)" } ?? title }
}

public enum CitationStyle: String, CaseIterable, Identifiable, Sendable {
    case apa = "APA", mla = "MLA", chicago = "Chicago"

    public var id: String { rawValue }
    public var edition: String {
        switch self {
        case .apa: "7th edition"
        case .mla: "9th edition"
        case .chicago: "17th edition, bibliography"
        }
    }

    /// The citation as Markdown, its title in italics
    public func markdown(_ s: CitationSource) -> String {
        switch self {
        case .apa: apa(s)
        case .mla: mla(s)
        case .chicago: chicago(s)
        }
    }

    public func plain(_ source: CitationSource) -> String {
        String(InlineMarkdown.attributed(markdown(source), links: LinkPolicy(site: nil)).characters)
    }

    public func html(_ source: CitationSource) -> String { "<p>\(InlineMarkdown.html(markdown(source), links: LinkPolicy(site: nil)))</p>" }

    private func italic(_ title: String) -> String { "*\(title.replacing(/[*_\[\]`\\]/) { "\\\($0.0)" })*" }
    private func escaped(_ text: String) -> String { text.replacing(/[*_\[\]`\\]/) { "\\\($0.0)" } }
    /// One full stop at the end, whatever the part ends with
    private func stop(_ text: String) -> String { text.last.map { ".?!".contains($0) } == true ? text : text + "." }
    private func joined(_ names: [String], and: String, serial: Bool = true) -> String {
        guard names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + (names.count > 2 || serial ? ", " : " ") + "\(and) \(names.last!)"
    }

    private func apa(_ s: CitationSource) -> String {
        let people = s.authors.isEmpty ? s.editors : s.authors
        var names = people.map { $0.isOrganization ? $0.last : $0.initials }
        if names.count > 20 { names = Array(names.prefix(19)) + ["… " + names.last!] }
        var who = people.count > 20 ? names.joined(separator: ", ") : joined(names, and: "&")
        if s.authors.isEmpty, !people.isEmpty { who += people.count == 1 ? " (Ed.)" : " (Eds.)" }
        let year = "(\(s.year.map(String.init) ?? "n.d."))."
        let notes = s.editionLabel.map { " (\($0) ed.)" } ?? ""
        let kind = ["Book", "Journal/Periodical"].contains(s.format) ? "" : " [\(s.format)]"
        // APA capitalizes the first word after the colon
        let full = s.subtitle.map { "\(s.title): \($0.prefix(1).uppercased())\($0.dropFirst())" } ?? s.title
        let title = italic(full) + escaped(notes + kind)
        let work = kind.isEmpty && notes.isEmpty && s.fullTitle.last.map({ "?!".contains($0) }) == true ? title : title + "."
        let publisher = s.publisher.map { " " + stop(escaped($0)) } ?? ""
        return who.isEmpty ? "\(work) \(year)\(publisher)" : "\(stop(escaped(who))) \(year) \(work)\(publisher)"
    }

    private func mla(_ s: CitationSource) -> String {
        let people = s.authors.isEmpty ? s.editors : s.authors
        var who = switch people.count {
        case 0: ""
        case 1: people[0].inverted
        case 2: "\(people[0].inverted), and \(people[1].natural)"
        default: "\(people[0].inverted), et al."
        }
        if s.authors.isEmpty, !people.isEmpty { who += people.count == 1 ? ", editor" : ", editors" }
        let details = [s.editionLabel.map { "\($0) ed." }, s.publisher, s.year.map(String.init)].compactMap { $0 }.joined(separator: ", ")
        return [who.isEmpty ? nil : stop(escaped(who)), finished(headline(s)), details.isEmpty ? nil : stop(escaped(details))].compactMap { $0 }.joined(separator: " ")
    }

    private func chicago(_ s: CitationSource) -> String {
        let people = s.authors.isEmpty ? s.editors : s.authors
        var names = people.enumerated().map { $0.offset == 0 ? $0.element.inverted : $0.element.natural }
        var who = ""
        if names.count > 10 { names = Array(names.prefix(7)); who = names.joined(separator: ", ") + ", et al." } else { who = joined(names, and: "and") }
        if s.authors.isEmpty, !people.isEmpty { who += people.count == 1 ? ", ed" : ", eds" }
        let press = [s.place, s.publisher].compactMap { $0 }.joined(separator: ": ")
        let imprint = [press.isEmpty ? nil : press, s.year.map(String.init) ?? "n.d."].compactMap { $0 }.joined(separator: ", ")
        return [who.isEmpty ? nil : stop(escaped(who)), finished(headline(s)), s.editionLabel.map { escaped("\($0) ed.") }, stop(escaped(imprint))].compactMap { $0 }.joined(separator: " ")
    }

    private func finished(_ title: String) -> String { title.last.map { "?!".contains($0) } == true ? italic(title) : italic(title) + "." }

    private func headline(_ s: CitationSource) -> String { s.isEnglish ? Self.headline(s.fullTitle) : s.fullTitle }

    /// Library records give titles in sentence case; MLA and Chicago capitalize the main words
    static func headline(_ title: String) -> String {
        let small: Set = ["a", "an", "the", "and", "but", "or", "nor", "for", "so", "yet", "as", "at", "by", "from", "in", "into", "of", "on", "to", "with", "via", "vs."]
        let words = title.components(separatedBy: " ")
        return words.enumerated().map { i, word in
            let opens = i == 0 || i == words.count - 1 || words[i - 1].hasSuffix(":") || words[i - 1].hasSuffix("?")
            guard opens || !small.contains(word.lowercased()), let letter = word.firstIndex(where: \.isLetter), word[letter].isLowercase,
                  !word[..<letter].contains(where: \.isNumber) else { return word }
            return word[..<letter] + word[letter].uppercased() + word[word.index(after: letter)...]
        }.joined(separator: " ")
    }
}

/// Files that Zotero, EndNote and LaTeX read
public enum Bibliography {
    public static func ris(_ sources: [CitationSource]) -> String {
        sources.map { s in
            let types = ["Book": "BOOK", "Journal/Periodical": "JFULL", "Thesis": "THES", "Video": "VIDEO", "Musical Recording": "SOUND", "Musical Score": "MUSIC", "Map": "MAP"]
            var lines = ["TY  - \(types[s.format] ?? "GEN")"]
            func add(_ tag: String, _ value: String?) {
                if let value, !value.isEmpty { lines.append("\(tag)  - \(value.replacing(/\s+/, with: " "))") }
            }
            s.authors.forEach { add("AU", $0.inverted) }
            s.editors.forEach { add("A2", $0.inverted) }
            add("TI", s.fullTitle)
            add("ET", s.editionLabel)
            add("CY", s.place)
            add("PB", s.publisher)
            add("PY", s.year.map(String.init))
            add("SN", s.isbn ?? s.issn)
            add("UR", s.address)
            return (lines + ["ER  - "]).joined(separator: "\r\n")
        }.joined(separator: "\r\n\r\n") + "\r\n"
    }

    public static func bibtex(_ sources: [CitationSource]) -> String {
        var used: Set<String> = []
        return sources.map { s in
            let name = (s.authors + s.editors).first?.last ?? "anon"
            let word = s.title.split(separator: " ").first { $0.count > 3 } ?? "work"
            let base = "\(name)\(s.year.map(String.init) ?? "")\(word)".folding(options: .diacriticInsensitive, locale: nil).lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
            var key = base, n = 2
            while !used.insert(key).inserted { key = "\(base)\(n)"; n += 1 }
            func names(_ list: [CitationSource.Name]) -> String? {
                // Braces keep an organization's name whole
                list.isEmpty ? nil : list.map { $0.isOrganization ? "{\(tex($0.last))}" : tex($0.suffix.isEmpty ? $0.inverted : "\($0.last), \($0.suffix), \($0.first)") }.joined(separator: " and ")
            }
            let fields: [(String, String?)] = [
                ("author", names(s.authors)), ("editor", names(s.editors)), ("title", "{\(tex(s.fullTitle))}"), ("edition", s.editionLabel.map(tex)),
                ("address", s.place.map(tex)), ("publisher", s.publisher.map(tex)), ("year", s.year.map(String.init)), ("isbn", s.isbn), ("issn", s.issn), ("url", s.address),
            ]
            let body = fields.compactMap { key, value in value.map { "  \(key) = {\($0)}" } }.joined(separator: ",\n")
            return "@\(s.format == "Book" ? "book" : "misc"){\(key),\n\(body)\n}"
        }.joined(separator: "\n\n") + "\n"
    }

    private static func tex(_ text: String) -> String {
        text.replacing(/[&%$#_{}~^\\]/) { match in
            switch match.0 {
            case "\\": "\\textbackslash{}"
            case "~": "\\textasciitilde{}"
            case "^": "\\textasciicircum{}"
            default: "\\\(match.0)"
            }
        }
    }
}
