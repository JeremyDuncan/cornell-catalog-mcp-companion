import Foundation
import Testing
@testable import CatalogCore

private let links = LinkPolicy(site: URL(string: "https://catalog.example.edu"))

private func person(_ name: String, _ relator: String = "author", type: String = "Personal Name") -> String {
    "{\"search1\":\"\(name)\",\"relator\":\"\(relator)\",\"type\":\"\(type)\"}"
}

private func source(_ fields: [String: Any], format: String = "Book") -> CitationSource {
    CitationSource(fields.merging(["language_facet": ["English"]]) { a, _ in a }, record: Record(id: "1", title: "T", format: format))
}

@Suite struct CitationTests {
    let one = source(["title_display": "Beekeeping for dummies", "author_json": [person("Blackiston, Howland,")],
                      "author_addl_json": [person("Nelson, Peter,", "writer of foreword"), person("ProQuest (Firm)", "", type: "Corporate Name")],
                      "pubplace_display": ["Hoboken, NJ"], "publisher_display": ["John Wiley & Sons, Inc."], "pub_date_display": ["[2020]"], "edition_display": ["5th edition."]])

    @Test func oneAuthor() {
        #expect(CitationStyle.apa.markdown(one) == "Blackiston, H. (2020). *Beekeeping for dummies* (5th ed.). John Wiley & Sons, Inc.")
        #expect(CitationStyle.mla.markdown(one) == "Blackiston, Howland. *Beekeeping for Dummies*. 5th ed., John Wiley & Sons, Inc., 2020.")
        #expect(CitationStyle.chicago.markdown(one) == "Blackiston, Howland. *Beekeeping for Dummies*. 5th ed. Hoboken, NJ: John Wiley & Sons, Inc., 2020.")
        #expect(one.unplaced.isEmpty)
    }

    @Test func severalAuthorsAndSubtitle() {
        let s = source(["title_display": "Bees :", "subtitle_display": "a history of the hive /", "author_json": [person("Carr, John, 1959-")],
                        "author_addl_json": [person("King, Martin Luther, Jr., 1929-1968"), person("Caron, Dewey M. (Dewey Maurice)", "joint author")],
                        "publisher_display": ["5M Publishing,"], "pub_date_display": ["c2016."], "edition_display": ["First edition."]])
        #expect(CitationStyle.apa.markdown(s) == "Carr, J., King, M. L., Jr., & Caron, D. M. (2016). *Bees: A history of the hive*. 5M Publishing.")
        #expect(CitationStyle.mla.markdown(s) == "Carr, John, et al. *Bees: A History of the Hive*. 5M Publishing, 2016.")
        #expect(CitationStyle.chicago.markdown(s) == "Carr, John, Martin Luther King, Jr., and Dewey M. Caron. *Bees: A History of the Hive*. 5M Publishing, 2016.")
    }

    @Test func editorsUnknownRolesAndNoAuthor() {
        let edited = source(["title_display": "Who eats?", "author_addl_json": [person("Smith, Ann.", "editor"), person("Jones, Bo", "")], "pub_date_display": ["1999"]])
        #expect(CitationStyle.apa.markdown(edited) == "Smith, A. (Ed.). (1999). *Who eats?*")
        #expect(edited.unplaced == ["Bo Jones"])
        #expect(CitationStyle.apa.markdown(source(["title_display": "Honey"], format: "Video")) == "*Honey* \\[Video\\]. (n.d.).")
        #expect(CitationStyle.apa.plain(source(["title_display": "Honey"], format: "Video")) == "Honey [Video]. (n.d.).")
    }

    @Test func files() {
        #expect(Bibliography.ris([one]).hasPrefix("TY  - BOOK\r\nAU  - Blackiston, Howland\r\nTI  - Beekeeping for dummies\r\nET  - 5th"))
        let bib = Bibliography.bibtex([one, one])
        #expect(bib.contains("@book{blackiston2020beekeeping,") && bib.contains("@book{blackiston2020beekeeping2,") && bib.contains("John Wiley \\& Sons, Inc."))
        // What the app writes, it can check as a list
        #expect(ListReader.ris(Bibliography.ris([one, one]))?.map(\.author) == ["Blackiston, Howland", "Blackiston, Howland"])
        #expect(ListReader.bibtex(bib)?.first?.title == "Beekeeping for dummies")
    }
}

@Suite struct ShelfTests {
    @Test func shelfOrder() {
        let order = ["B1 .A1", "BF76.5 .A2", "QA9 .Z9", "QA76 .A5 1999", "QA76.73 .P98 2001", "QA76.73 .P98 B53 2001", "QA76.73 .P98 B6 1990", "QA100 .A1", "SF523 .B63 2017", "SF523 .R93 2010", "Asia Rare GV1469.G7"]
        #expect(order.shuffled().sorted { CallNumber($0) < CallNumber($1) } == order)
    }

    @Test func slip() {
        var item = SavedItem(Record(id: "1", title: "Bees <b>"))
        item.availability = Availability(["available_now": true, "summary": "On the shelf", "copies": [["library": "Mann Library", "location": "Mann Library", "call_number": "SF523 .B63", "available_items": 0]]])
        let html = ShelfSlip.html([item, SavedItem(Record(id: "2", title: "E-book"))])
        #expect(html.contains("SF523 .B63") && html.contains("Bees &lt;b&gt;") && html.contains("Not on the shelf when checked") && html.contains("Not on a shelf"))
    }

    @Test func availabilityHasNoHTML() {
        #expect(Availability(["summary": "Held at Mann Library <br /> Olin Library"]).summary == "Held at Mann Library, Olin Library")
    }

    @Test func recordsInAnAnswer() {
        let text = "[**Bees**](https://catalog.library.cornell.edu/catalog/1), [again](https://catalog.example.edu/catalog/1), [all](https://catalog.library.cornell.edu/?q=x) [x](https://evil.example/catalog/9)\n```file:a.csv\n[no](https://catalog.library.cornell.edu/catalog/7)\n```"
        #expect(Record.linked(in: text, links: links).map(\.title) == ["Bees"])
    }
}

@Suite struct ListTests {
    let records = [Record(id: "1", title: "Silent spring", author: "Carson, Rachel, 1907-1964", year: "1994"),
                   Record(id: "2", title: "Silent spring", author: "Carson, Rachel, 1907-1964", year: "[1962]"),
                   Record(id: "3", title: "Silent spring revisited", author: "Marco, Gino J.", year: "1987")]

    @Test(arguments: [
        (ListEntry(title: "Silent Spring", author: "Rachel Carson", year: "1962"), ListResult.Verdict.held, "2"),
        (ListEntry(title: "The Silent Spring: a book", author: "Carson, R."), .held, "1"),
        (ListEntry(title: "Silent Spring", author: "Carson", year: "2002"), .edition, "1"),
        (ListEntry(title: "Silent Spring"), .uncertain, "1"),
        (ListEntry(title: "Silent Spring", author: "Smith"), .uncertain, "1"),
        (ListEntry(title: "Silent Spring Reconsidered", author: "Marco"), .uncertain, "3"),
        (ListEntry(title: "Quantum mechanics", author: "Carson"), .missing, nil),
    ] as [(ListEntry, ListResult.Verdict, String?)]) func judges(_ entry: ListEntry, _ verdict: ListResult.Verdict, _ id: String?) {
        let result = ListMatcher.judge(entry, records)
        #expect(result.verdict == verdict && result.record?.id == id, "\(result.verdict) \(result.reason)")
    }

    @Test func isbns() {
        #expect(ListEntry(title: "", isbn: "978-1-119-31006-8").isbn == "9781119310068")
        #expect(ListEntry(title: "", isbn: "1119310067").isbn == "1119310067")
        #expect(ListEntry(title: "", isbn: "9781119310069").isbn == "")
        #expect(ListEntry(title: "", isbn: "9.781119310068E+12").isbn == "9781119310068")
        #expect(ListMatcher.judge(ListEntry(title: "Cooking"), records, byISBN: true).verdict == .uncertain)
    }

    @Test(arguments: [("Rachel Carson", "Carson"), ("Carson, Rachel", "Carson"), ("Carson, R., & Smith, J.", "Carson"), ("Ann Lee and Bo Ray", "Lee"), ("", "")])
    func surnames(_ author: String, _ expected: String) { #expect(ListMatcher.surname(author) == expected) }

    @Test func tables() async throws {
        let rows = [["Course reserves"], ["Author", "Title", "ISBN-13"], ["Carson", "Silent spring", ""], ["", "", ""], ["", "", "9781119310068"]]
        #expect(ListReader.table(rows)?.map(\.title) == ["Silent spring", ""])
        #expect(ListReader.table([["a", "b"]]) == nil)
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).xlsx")
        defer { try? FileManager.default.removeItem(at: file) }
        try Spreadsheet.xlsx(rows).write(to: file)
        #expect(ListReader.table(try await ListReader.xlsx(file)) != nil)
    }

    @Test func agentCannotAddTitles() {
        let reply = ListReader.reply("Here:\n```json\n[{\"title\":\"Silent Spring\",\"year\":1962},{\"title\":\"Invented book\"}]\n```", document: "Week 1: read *Silent  Spring* (1962).")
        #expect(reply?.entries.map(\.title) == ["Silent Spring"] && reply?.dropped == 1 && reply?.entries.first?.year == "1962")
        #expect(ListReader.reply("I can't", document: "") == nil)
    }
}

@Suite struct ShelfBrowseTests {
    private func items(_ numbers: [String], from first: Int = 1) -> [ShelfItem] {
        numbers.enumerated().compactMap { ShelfItem(["id": "\(first + $0)", "title": "T /", "call_number": $1, "status": "On the shelf", "online": false]) }
    }

    @Test func readsAnEntry() throws {
        let item = try #require(ShelfItem(["id": "1", "title": "Ulysses /", "call_number": "PR6019.O9 U4 1990", "status": "Not on the shelf", "library": "Rare <br /> Library Annex"]))
        #expect(item.record.title == "Ulysses" && item.library == "Rare, Library Annex" && item.place == .out)
        #expect(item.label == ["PR6019", ".O9", "U4", "1990"])
        #expect(ShelfItem(["id": "1", "title": "x", "call_number": "GV1469", "status": "Online", "online": true])?.place == .online)
    }

    @Test func sortsByLibrary() {
        var shelf = Shelf()
        shelf.extend([("Olin Library", false), ("Library Annex", false), ("Rare and Manuscript Collections (Non-Circulating) <br /> Library Annex", false), (nil, true), (nil, true), (nil, true), ("Law Library", true), (nil, false)].enumerated().compactMap { n, entry in
            var json: [String: Any] = ["id": "\(n)", "title": "T", "call_number": "A\(n)", "status": entry.1 ? "Online" : "On the shelf", "online": entry.1]
            json["library"] = entry.0
            return ShelfItem(json)
        }, limit: 40)
        #expect(shelf.libraries.map { "\($0.name) \($0.items.count)" } == ["Library Annex 2", "Law Library 1", "No library given 1", "Olin Library 1", "Rare and Manuscript Collections 1", "Online 4"])
    }

    @Test func namesLibrariesAsTheCatalogFiltersDo() {
        let facets = ["Library Annex", "Olin Library", "Asia Collections", "Rare & Manuscript", "Music Library", "Mann Library", "Mann Library > Reserve", "Fine Arts Library", "Veterinary Library"]
        #expect(["Flower-Sprecher Veterinary Library", "Cox Library of Music and Dance", "Kroch Asia Collections", "Rare and Manuscript Collections", "Mui Ho Fine Arts Library", "Mann Library", "Library Annex"]
            .map { LibraryStack.facet(for: $0, among: facets) } == ["Veterinary Library", "Music Library", "Asia Collections", "Rare & Manuscript", "Fine Arts Library", "Mann Library", "Library Annex"])
        #expect(LibraryStack.facet(for: "No library given", among: facets) == nil)
        #expect(ShelfItem.names("Olin Library Reserve <br /> Mann Library Special Collections") == ["Olin Library", "Mann Library"])
    }

    @Test func saysWhenTheCatalogHasNoStatus() {
        func place(_ copy: [String: Any]) -> ShelfItem.Place? {
            ShelfItem(Record(id: "1", title: "T"), Availability(["copies": [["library": "Mann Library", "call_number": "SF1"].merging(copy) { $1 }]]), at: "Mann Library")?.place
        }
        #expect(place([:]) == .unknown && place(["available_items": 0, "total_items": 1]) == .out && place(["available_items": 1, "total_items": 2]) == .shelf)
    }

    @Test func keepsBooksInPlaceAsOthersGoIn() {
        func layout(_ ids: [String], _ length: CGFloat = 50) -> ShelfLayout {
            ShelfLayout([.init(id: "start", length: 130)] + ids.map { .init(id: $0, record: String($0.prefix(1)), length: length) }, spacing: 10)
        }
        let old = layout(["c1", "d1", "e1", "f1"]) // c1 starts at 140
        #expect(old.starts == [0, 140, 200, 260, 320] && old.total == 370 && old.indices(from: 195, to: 262) == 2..<4)
        // Two more go in before: everything is 120 further on, and so is the view
        #expect(layout(["a1", "b1", "c1", "d1", "e1", "f1"]).offset(from: old, at: 215, viewport: 100, chosen: nil) == 335)
        #expect(layout(["c1", "d1", "e1", "f1", "g1"]).offset(from: old, at: 215, viewport: 100, chosen: nil) == 215)
        // On another library's shelf the chosen book stays put if it was in view, even as another copy
        #expect(layout(["a1", "e1", "f1"]).offset(from: old, at: 215, viewport: 100, chosen: "e1") == 155)
        #expect(layout(["a1", "e2"]).offset(from: old, at: 215, viewport: 100, chosen: "c1") == 155)
        #expect(layout(["a1", "b1"]).offset(from: old, at: 215, viewport: 100, chosen: "e1") == nil)
    }

    @Test func readsWhereCoversAre() throws {
        let keys = Covers.keys(in: Data(#"{"response":{"document":[{"id":"1","oclc_id_display":["865452311"],"isbn_t":["9781476754451","147675445X","1"]},{"id":"2","isbn_t":["bad one"]}]}}"#.utf8))
        #expect(keys == ["1": ["OCLC:865452311", "ISBN:9781476754451", "ISBN:147675445X"]])
        let found = Covers.addresses(in: Data(#"var _GBSBookInfo = {"OCLC:1":{"thumbnail_url":"https://books.google.com/books/content?id=a\u0026zoom=5\u0026edge=curl"},"OCLC:2":{},"OCLC:3":{"thumbnail_url":"https://elsewhere.example/a?zoom=5"}};"#.utf8))
        #expect(found.mapValues(\.absoluteString) == ["OCLC:1": "https://books.google.com/books/content?id=a&zoom=1"])
        #expect(Covers.isCover(Data(count: 9_000), type: "image/jpeg") && !Covers.isCover(Data(count: 3_000), type: "image/jpeg") && !Covers.isCover(Data(count: 9_000), type: "image/png"))
        let query = try #require(Covers.lookup(["1", "2"], site: URL(string: "https://a.example")!).query(percentEncoded: false))
        #expect(query.contains("per_page=2") && query.hasSuffix("q_row[]=2&op_row[]=OR&search_field_row[]=id&boolean_row[1]=OR"))
    }

    @Test func placesNumbersInTheCatalogsOrder() {
        #expect(CallNumber.isShelved("PS3561.A1", before: "PS3561.I483 M7 2014") && !CallNumber.isShelved("PS3603.H3", before: "PS3561.I483"))
        #expect(CallNumber.isShelved("PS357 .B2", before: "Rare Books PS3561.I483") && CallNumber.isShelved("AG5 .W38", before: "PS1"))
        #expect(CallNumber.isShelved("Microfiche 78", before: "SF538 .C37") && !CallNumber.isShelved("TP563 .C44", before: "SF538"))
    }

    @Test func growsWithoutGapsOrRepeats() {
        var shelf = Shelf()
        shelf.extend(items(["C", "D", "D"], from: 10), limit: 3)
        shelf.extend(items(["D", "D", "E"], from: 11), limit: 3) // starts again at D
        #expect(shelf.items.map(\.record.id) == ["10", "11", "12", "13"] && !shelf.atEnd)
        // A may go on past this reply, so it waits for the next
        shelf.extendBack(items(["B", "B", "A"], from: 1), limit: 3)
        #expect(shelf.items.map(\.callNumber) == ["B", "B", "C", "D", "D", "E"] && !shelf.atStart)
        shelf.extendBack(items(["A", "A"], from: 3), limit: 3)
        #expect(shelf.items.map(\.record.id) == ["4", "3", "2", "1", "10", "11", "12", "13"] && shelf.atStart && shelf.cutShort.isEmpty)
    }

    @Test func tellsCallNumbersFromWords() {
        for text in ["SF538", "sf538 .c37 2016", "PR6019.O9 U4", "QA", "ps", "KFN5050", "M1000", "Oversize PR6019.O9 U4 2022 ++", "Asia Rare GV1469.G7", "Thesis QL498 1977 D326", "Archives 4609", "DVD 123", "QA76.73.P98"] {
            #expect(CallNumber.isLikely(text), "\(text)")
        }
        for text in ["Stephen King", "The Shining", "It", "1984", "Fahrenheit 451", "Catch 22", "music", "The 39 steps", "Top 100 songs", "World War 2", "art", "Asia 2000", "Rare birds", "Apollo 13"] {
            #expect(!CallNumber.isLikely(text), "\(text)")
        }
    }

    @Test func findsAnAuthorsHeading() {
        let headings = ["Naxos Digital Services US", "King, Stephen, 1947-", "King-Hall, Stephen, Sir, 1893-1966", "American Beekeeping Federation", "García Márquez, Gabriel, 1927-2014"]
        #expect(ShelfMatches.heading(for: "stephen king", among: headings) == "King, Stephen, 1947-")
        #expect(ShelfMatches.heading(for: "King", among: headings) == "King, Stephen, 1947-")
        #expect(ShelfMatches.heading(for: "Garcia Marquez", among: headings) == "García Márquez, Gabriel, 1927-2014")
        #expect(ShelfMatches.heading(for: "beekeeping", among: headings) == nil && ShelfMatches.heading(for: "The Shining", among: headings) == nil)
    }

    @Test func asksAboutOneItem() {
        let record = Record(id: "10086286", title: "Pet sematary", author: "King, Stephen, 1947-", year: "©1983")
        #expect(record.question("Is it any good?", callNumber: "PS3561.I483 P4 1983") == "About “Pet sematary” (King, Stephen, 1947-; ©1983; PS3561.I483 P4 1983; catalog record 10086286): Is it any good?")
        #expect(Record(id: "1", title: "Games").question("Why?") == "About “Games” (catalog record 1): Why?")
    }

    @Test func questionFitsInOneMessage() {
        let long = (1...14).compactMap { ShelfItem(["id": "1234567\($0)", "title": String(repeating: "long ", count: 60), "call_number": "SF538.G3 K48 Phillips Beekeeping Collection", "status": "Online"]) }
        #expect(Shelf.question(about: long).count < 4000)
    }
}

@Suite struct ResearchTests {
    private func pages(_ tool: String, _ input: [String: Any]) -> [String] {
        let found = ToolCall(id: "1", tool: tool, input: input).pages
        return [found?.results, found?.edit].compactMap { $0?.removingPercentEncoding }
    }

    @Test func searchesOpenInTheCatalog() {
        #expect(pages("search", ["query": "C++ & bees", "search_field": "subject", "formats": ["Book"], "sort": "year descending", "per_page": 5]) == [
            "/?q=C++ & bees&search_field=subject&f_inclusive[format][]=Book&sort=pub_date_sort desc, title_sort asc",
            "/edit?q_row[]=C++ & bees&op_row[]=AND&search_field_row[]=subject&f_inclusive[format][]=Book&sort=pub_date_sort desc, title_sort asc"])
        #expect(SearchLinks(tool: "search", input: ["query": "C++ & bees"])?.results == "/?q=C%2B%2B%20%26%20bees&search_field=all_fields")
        #expect(pages("advanced_search", ["rows": [["query": "honey bees", "field": "subject", "op": "phrase"], ["query": "Seeley", "field": "author"]], "booleans": ["OR"],
                                          "filters_all": ["Subject": ["a", "b"]], "date_range": ["begin": 1990, "end": 2000]]).first ==
            "/?q_row[]=honey bees&op_row[]=phrase&search_field_row[]=subject&boolean_row[1]=OR&q_row[]=Seeley&op_row[]=AND&search_field_row[]=author"
            + "&advanced_query=yes&search_field=advanced&f[fast_topic_facet][]=a&f[fast_topic_facet][]=b&range[pub_date_facet][begin]=1990&range[pub_date_facet][end]=2000")
        #expect(pages("search", ["query": "x", "filters": ["Unknown": ["y"]]]).isEmpty && pages("search", ["query": "x", "explain": true]).isEmpty && pages("get_record", ["id": "1"]).isEmpty)
    }

    @Test func historyListsEachSearchOnce() {
        var chat = Conversation(), answer = Message(role: .assistant, text: "")
        answer.tools = [ToolCall(id: "1", tool: "search", input: ["query": "bees"]), ToolCall(id: "2", tool: "get_record", input: ["id": "5"]),
                        ToolCall(id: "3", tool: "search", input: ["query": "wasps"]), ToolCall(id: "4", tool: "search", input: ["query": "bees", "page": 2])]
        chat.messages = [answer]
        #expect(chat.searches.map(\.title) == ["“bees”", "“wasps”"])
    }

    @Test func decades() {
        #expect(Snapshot.spans(1530...2026).map(\.label) == ["Before 1950", "1950s", "1960s", "1970s", "1980s", "1990s", "2000s", "2010s", "2020s"])
        #expect(Snapshot.spans(2015...2017).map(\.years) == [2010...2017])
    }

    @Test func promptSetsTravel() throws {
        let sets = [PromptSet(name: "BIO 101", prompts: ["Find [x]"])]
        #expect(try PromptSet.read(PromptSet.export(sets)).map(\.prompts) == [["Find [x]"]])
        #expect(throws: CatalogEndpoint.Problem.self) { try PromptSet.read(Data("{}".utf8)) }
    }

    @Test func noCatalogMeansNoTools() throws {
        let args = try ClaudeAgent.arguments(Question(text: "x", agent: .claude, model: nil, sessionID: nil, mcpURL: nil, instructions: "I"))
        #expect(!args.contains("--allowedTools") && args.contains("{\"mcpServers\":{}}") && args.contains("I"))
    }

    @Test func corruptFilesAreKept() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("junk".utf8).write(to: folder.appending(path: "a.json"))
        #expect(JSONFile<[PromptSet]>("a.json", directory: folder).load() == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).contains { $0.contains("unreadable") })
    }
}

/// The real catalog: `CATALOG_LIVE=<MCP address> swift test --filter LiveCatalogTests`
@Suite(.enabled(if: ProcessInfo.processInfo.environment["CATALOG_LIVE"] != nil)) struct LiveCatalogTests {
    let endpoint = try! CatalogEndpoint(liveAddress)

    @Test func citesARealRecord() async throws {
        let (record, source) = try await endpoint.detail("9696745")
        #expect(record.title == "Managing bee health")
        CitationStyle.allCases.forEach { print("LIVE", $0.rawValue, $0.plain(source)) }
        #expect(try await endpoint.availability(["9696745"])["9696745"]?.copies.first?.callNumber == "SF538 .C37 2016")
    }

    @Test func checksAList() async throws {
        for entry in [ListEntry(title: "", isbn: "9781119310068"), ListEntry(title: "Managing Bee Health", author: "John Carr", year: "2016"), ListEntry(title: "The Zyxw Gribble Compendium", author: "Qqfoo")] {
            let result = try await ListMatcher.check(entry, at: endpoint)
            print("LIVE", entry.title, entry.isbn, "→", result.verdict.rawValue, result.reason, result.record?.id ?? "-")
        }
    }

    @Test func takesASnapshot() async throws {
        let snapshot = try await Snapshot.take("Bee culture", field: "subject", at: endpoint) { _, stage in print("LIVE stage", stage) }
        snapshot.charts.forEach { print("LIVE", $0.title, $0.bars.prefix(9).map { "\($0.label)=\($0.count)" }) }
        #expect(snapshot.total > 0 && snapshot.charts.count == 4)
    }

    @Test func walksTheShelf() async throws {
        var shelf = Shelf()
        try await shelf.start(at: "sf538 .c37 2016", endpoint: endpoint)
        #expect(shelf.items[shelf.landing].record.id == "9696745")
        let count = shelf.items.count
        try await shelf.more(at: endpoint)
        try await shelf.earlier(at: endpoint)
        #expect(shelf.items.count > count + 60 && Set(shelf.items.map(\.id)).count == shelf.items.count)
        // Over 40 books share this one
        try await shelf.start(at: "QA76.73.P98", endpoint: endpoint)
        try await shelf.more(at: endpoint)
        #expect(shelf.cutShort == ["QA76.73.P98"] && shelf.items.last?.callNumber.hasPrefix("QA76.73.P98 ") == true)
        #expect(try await endpoint.callNumber(of: "13249619") == "GV1469")
    }

    @Test func oneLibrarysOwnShelf() async throws {
        for (library, place) in [("Flower-Sprecher Veterinary Library", "PS3561.I483 M7 2014"), ("Mann Library", "SF538 .C37 2016")] {
            var shelf = Shelf()
            try await shelf.start(at: place, endpoint: endpoint)
            let here = shelf.items[shelf.landing]
            var stack = try #require(try await LibraryStack.open(library, near: here, at: endpoint))
            let count = stack.items.count
            print("LIVE", library, stack.subject, stack.total, "lands on", stack.landing ?? "-", stack.items.map(\.callNumber))
            try await stack.more(at: endpoint)
            try await stack.earlier(at: endpoint)
            print("LIVE after", stack.items.count, stack.items.first?.callNumber ?? "-", stack.items.last?.callNumber ?? "-")
            #expect(stack.items.count > count + 20 && stack.items.allSatisfy { $0.libraries == [library] } && Set(stack.items.map(\.id)).count == stack.items.count)
        }
    }

    @Test func findsCovers() async throws {
        let found = try await Covers.find(["8493798", "10086286", "8641862"], at: endpoint)
        print("LIVE covers", found.mapValues(\.count))
        #expect(found["8493798"] != nil)
    }

    @Test func findsInTheChosenField() async throws {
        for field in [ShelfField.any, .author, .title, .subject] {
            var groups: [ShelfMatches] = []
            try await ShelfMatches.find("Games", in: field, at: endpoint) { groups = $0 }
            groups.forEach { print("LIVE", field, "→", $0.title, $0.records.count, $0.total, $0.records.prefix(3).map { "\($0.title) (\($0.author ?? "-"))" }) }
            let titles = groups.map(\.title)
            switch field {
            case .title: #expect(titles == ["Title matches"])
            case .subject: #expect(titles == ["Books on this subject"])
            case .author: #expect(titles.first?.hasPrefix("By Games") == true)
            default: #expect(titles.starts(with: ["Title matches", "Books on this subject"]))
            }
        }
    }

    @Test func findsAShelfByAuthor() async throws {
        for text in ["Stephen King", "The Shining", "beekeeping"] {
            var groups: [ShelfMatches] = []
            try await ShelfMatches.find(text, at: endpoint) { groups = $0 }
            groups.forEach { print("LIVE", text, "→", $0.title, $0.records.prefix(5).map { "\($0.title) (\($0.author ?? "-"))" }) }
            #expect(!groups.isEmpty && groups.allSatisfy { !$0.records.isEmpty })
            if text == "Stephen King" {
                #expect(groups.first?.title == "By King, Stephen, 1947-")
                let number = try #require(try await endpoint.callNumber(of: groups[0].records[0].id))
                var shelf = Shelf()
                try await shelf.start(at: number, endpoint: endpoint)
                print("LIVE shelf", number, shelf.items.dropFirst(shelf.landing).prefix(8).map { "\($0.callNumber) \($0.record.title)" })
                #expect(shelf.items.dropFirst(shelf.landing).prefix(8).contains { $0.citation.hasPrefix("King, Stephen") })
            }
        }
    }

    @Test func agentAnswersAboutOneItem() async throws {
        let record = Record(id: "10086286", title: "Pet sematary", author: "King, Stephen, 1947-")
        for await event in AgentRunner.ask(Question(text: record.question("Is it available now? Tell me which library has it and its call number."), agent: .claude, model: "haiku", sessionID: nil, mcpURL: endpoint.url)) {
            if case .done(_, let answer) = event {
                print("LIVE", answer)
                #expect(answer.contains("Veterinary") && answer.contains("PS3561"))
            }
            if case .failed(let message) = event { Issue.record("\(message)") }
        }
    }

    @Test func agentExplainsAShelf() async throws {
        var shelf = Shelf()
        try await shelf.start(at: "SF538 .C37 2016", endpoint: endpoint)
        let books = Array(shelf.items.dropFirst(shelf.landing).prefix(14))
        for await event in AgentRunner.ask(Question(text: Shelf.question(about: books), agent: .claude, model: "haiku", sessionID: nil, mcpURL: endpoint.url)) {
            if case .done(_, let answer) = event {
                print("LIVE", answer)
                let linked = Set(Record.linked(in: answer, links: links).map(\.id))
                #expect(!linked.isDisjoint(with: books.map(\.record.id)))
            }
            if case .failed(let message) = event { Issue.record("\(message)") }
        }
    }

    /// The catalog's own page finds as many records as the tool did
    @Test func catalogPagesMatchTheTools() async throws {
        for (tool, input) in [("search", ["query": "honey bees", "search_field": "subject", "formats": ["Book"], "per_page": 1]),
                              ("advanced_search", ["rows": [["query": "honey bees", "field": "subject"], ["query": "Seeley", "field": "author"]], "date_range": ["begin": 1980, "end": 2000], "per_page": 1])] as [(String, [String: Any])] {
            let total = try #require(try await endpoint.call(tool, input)["total"] as? Int)
            let url = try #require(links.resolve(ToolCall(id: "1", tool: tool, input: input).pages!.results))
            let html = String(decoding: try await URLSession.shared.data(from: url).0, as: UTF8.self)
            print("LIVE", tool, total, url)
            #expect(total > 0 && html.contains("<strong>\(total.formatted(.number.locale(Locale(identifier: "en_US"))))</strong>"))
        }
    }

    @Test func agentReadsASyllabus() async throws {
        let document = "BEES 101. Week 1: read chapter 2 of Rachel Carson, Silent Spring (1962). Week 2: J. Carr, Managing Bee Health. Attendance is required."
        for await event in AgentRunner.ask(Question(text: document, agent: .claude, model: "haiku", sessionID: nil, mcpURL: nil, instructions: ListReader.instructions)) {
            if case .done(_, let answer) = event {
                let reply = try #require(ListReader.reply(answer, document: document))
                print("LIVE", reply.entries.map { "\($0.title)|\($0.author)|\($0.year)" })
                #expect(reply.entries.count == 2)
            }
            if case .failed(let message) = event { Issue.record("\(message)") }
        }
    }
}
