import Foundation

/// Ready-made questions by use case. A [placeholder] is filled in before asking; the others run as they are.
public struct PromptSection: Identifiable, Sendable {
    public var id: String
    public var title: String
    public var symbol: String
    public var prompts: [String]

    public init(id: String, title: String, symbol: String, prompts: [String]) {
        self.id = id
        self.title = title
        self.symbol = symbol
        self.prompts = prompts
    }

    public static let all: [PromptSection] = [
        PromptSection(id: "students", title: "For students", symbol: "graduationcap", prompts: [
            "I'm writing a paper on climate migration. Suggest a search strategy, then give me the ten best books published since 2015, with call numbers.",
            "Find an e-book about the ethics of artificial intelligence that I can read online right now.",
            "Which Toni Morrison novels are on the shelf today, and in which library?",
            "Find documentary films about the civil rights movement that I can borrow.",
            "Make me a reading list on food insecurity in the United States as an Excel file, with title, author, year, call number and link.",
            "Find Cornell theses and dissertations about dairy cattle nutrition.",
            "I need a recent introduction to statistics with R. Which editions does the library have, and are any available now?",
        ]),
        PromptSection(id: "librarians", title: "For librarians", symbol: "building.columns", prompts: [
            "Compare what the catalog holds on artificial intelligence published before 2000 with what was published since 2020: how many records, which formats and which libraries.",
            "Which subject headings does the catalog use for climate change, and how many records does each have?",
            "Walk the shelf around call number QA76.73 .P98 and summarize what's shelved there.",
            "How many Spanish-language books about immigration were published since 2020, and which libraries hold them?",
            "Find manuscripts and archival material about Ezra Cornell in the Division of Rare and Manuscript Collections.",
            "Build an RIS citation file of the five most recent books on open access publishing, ready to import into Zotero.",
            "Find maps of Ithaca and Tompkins County published before 1900, and say which are digitized online.",
        ]),
        PromptSection(id: "how", title: "How it works", symbol: "gearshape.2", prompts: [
            "Search for books about climate change. Then explain step by step which MCP tools you called, with which arguments, and what Solr query the catalog ran (use explain).",
            "Run the same question two ways, a keyword search and an advanced search (subject \"climate change\" AND language Spanish), and compare the results.",
            "Which search fields, facets and sorts does this catalog expose to you, and where do they come from?",
            "Find a book about beekeeping, open its full record, and show me every field the catalog returns for it.",
            "Check availability for three popular novels and explain where the availability information comes from.",
            "What formats does the catalog have, and how many records of each? Put the answer in a table.",
        ]),
        PromptSection(id: "find", title: "Find something", symbol: "magnifyingglass", prompts: [
            "Find books about [topic] published since 2015.",
            "What does the library have by [author]?",
            "Find the most recent edition of [title].",
            "Find films directed by [director].",
            "Find scholarly journals about [subject].",
            "Find sheet music for [composer or work].",
            "Find maps of [place] from before 1900.",
        ]),
        PromptSection(id: "now", title: "Available now", symbol: "clock", prompts: [
            "A [author] book I can pick up today.",
            "Is [title] on the shelf, and in which library?",
            "Find an e-book about [topic] I can read online right now.",
            "Which libraries hold [title], and are any copies available?",
            "I need something on [topic] at Olin or Uris Library today.",
        ]),
        PromptSection(id: "research", title: "Research help", symbol: "flask", prompts: [
            "I'm writing a paper on [topic]. Suggest a search strategy and the ten best results.",
            "Which subject headings does the catalog use for [topic]?",
            "Find primary sources about [event or person].",
            "Compare what the library holds on [topic A] and on [topic B].",
            "Find Cornell theses and dissertations on [topic].",
            "Find the classic works on [topic] and their newest editions.",
        ]),
        PromptSection(id: "shelf", title: "Browse the shelf", symbol: "books.vertical", prompts: [
            "What's on the shelf next to call number [call number]?",
            "Find the call number of [title], then show me what's shelved near it.",
            "Which call number range covers [subject], and what is there?",
        ]),
        PromptSection(id: "formats", title: "Formats and languages", symbol: "globe", prompts: [
            "Find [language] novels published after 2000.",
            "Find audio recordings by [performer].",
            "Find databases for [subject].",
            "Find recent books in [language] about [topic].",
        ]),
        PromptSection(id: "catalog", title: "About the catalog", symbol: "info.circle", prompts: [
            "Which search fields, facets and sorts can you use?",
            "Which libraries and locations appear in the catalog?",
            "What formats does the catalog have, and how many records of each?",
            "How do you decide which tool to call for a question like mine?",
        ]),
    ]
}

/// The user's own prompts, in sets they can share as files
public struct PromptSet: Codable, Hashable, Sendable, Identifiable {
    public static let defaultName = "Custom Prompts"

    public var id = UUID()
    public var name: String
    public var prompts: [String]

    public init(name: String, prompts: [String] = []) {
        self.name = name
        self.prompts = prompts
    }

    /// Without the ones still blank
    public var usable: [String] { prompts.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }

    private struct File: Codable { var catalogPrompts = 1; var sets: [Shared] }
    private struct Shared: Codable { var name: String; var prompts: [String] }

    public static func export(_ sets: [PromptSet]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        return try encoder.encode(File(sets: sets.map { Shared(name: $0.name, prompts: $0.usable) }))
    }

    public static func read(_ data: Data) throws -> [PromptSet] {
        guard let file = try? JSONDecoder().decode(File.self, from: data) else { throw CatalogEndpoint.Problem(message: "That file isn’t a set of prompts from this app.") }
        return file.sets.map { PromptSet(name: String($0.name.prefix(80)), prompts: $0.prompts.prefix(200).map { String($0.prefix(2000)) }) }
    }
}
