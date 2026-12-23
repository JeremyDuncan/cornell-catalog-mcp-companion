import CatalogCore
import SwiftUI

/// The stretch of shelf being browsed. Kept by the library, so it's still there after a look at another page.
@MainActor @Observable
final class ShelfBrowser {
    private(set) var shelf = Shelf() {
        didSet {
            // Libraries keep their places as more books come: the largest first, then any others as they turn up
            let names = shelf.libraries.map(\.name)
            order = order.filter(names.contains) + names.filter { !order.contains($0) }
        }
    }
    private var order: [String] = []
    var libraries: [Shelf.LibraryShelf] {
        let found = Dictionary(uniqueKeysWithValues: shelf.libraries.map { ($0.name, $0) })
        return order.compactMap { found[$0] }
    }

    let covers = CoverStore()

    /// A book to bring to the start of the view. The count tells one request from the next.
    struct Jump: Equatable {
        var id: ShelfItem.ID?
        var count = 0
    }
    private(set) var jump = Jump()
    /// Goes up for each turn to the right, and down for each to the left
    private(set) var turns = 0
    /// Whether the job is only getting more books, which shows at the end of the shelf
    private(set) var isGrowing = false
    /// The ends where looking further last found next to nothing, so it waits to be asked again
    private var dry: Set<Bool> = []
    private(set) var job = Job()
    /// What the box at the top says
    private(set) var start = ""
    /// Books to pick from, when what was typed isn't a call number
    private(set) var matches: [ShelfMatches] = []
    private(set) var query = ""
    /// What the words in the box are looked for in
    var field = ShelfField.any
    var selected: ShelfItem.ID?
    /// The first item in view. Changes all the time while scrolling, and nothing on screen depends on it.
    @ObservationIgnored var position: ShelfItem.ID?

    /// The one library showing, or nil for all of them
    private(set) var library: String?
    /// Whether each library has a shelf of its own
    var isGrouped = false

    /// That library's own shelf, when the catalog can list it
    private(set) var stack: LibraryStack?
    /// What came of looking further, when nothing did
    private(set) var remark: String?

    var visible: [ShelfItem] { stack?.items ?? library.map { name in shelf.items.filter { $0.libraries.contains(name) } } ?? shelf.items }

    var selection: ShelfItem? { visible.first { $0.id == selected } ?? shelf.items.first { $0.id == selected } }

    /// The next dozen or so from the first in view
    var inView: [ShelfItem] {
        // With a shelf for each library there's no one place in view, so it's the books around the chosen one
        let items = visible, first = items.firstIndex { $0.id == (isGrouped ? selected : position) } ?? 0
        return Array(items.dropFirst(isGrouped ? max(0, first - 6) : first).prefix(14))
    }

    /// A call number, or an author, title or subject to find a book by
    func go(_ text: String, at endpoint: CatalogEndpoint) {
        matches = []
        if field == .callNumber || field == .any && CallNumber.isLikely(text) { return open(text, at: endpoint) }
        query = text
        start = text
        let field = field
        begin("Looking for “\(text)”…") { job in
            try await ShelfMatches.find(text, in: field, at: endpoint) { if job === self.job { self.matches = $0 } }
            if job === self.job, self.matches.isEmpty { throw CatalogEndpoint.Problem(message: "The catalog found nothing for “\(text)”\(field == .any ? "" : " as \(field == .author ? "an" : "a") \(field.rawValue.lowercased())").") }
        }
    }

    func backToMatches() {
        begin(nil)
        start = query
    }

    func open(_ callNumber: String, record: String? = nil, at endpoint: CatalogEndpoint) {
        begin { _ in try await self.fill(callNumber, record: record, at: endpoint) }
    }

    func open(_ record: Record, at endpoint: CatalogEndpoint) {
        begin { job in
            guard let callNumber = try await endpoint.callNumber(of: record.id) else {
                throw CatalogEndpoint.Problem(message: "“\(record.title)” has no call number, so it has no place on the shelves.")
            }
            if job === self.job { try await self.fill(callNumber, record: record.id, at: endpoint) }
        }
    }

    /// Drops whatever was loading: its own job is no longer the current one
    private func begin(_ status: String? = "Going to the shelf…", _ work: @escaping @MainActor (Job) async throws -> Void = { _ in }) {
        job.cancel()
        job = Job()
        shelf = Shelf()
        selected = nil
        position = nil
        library = nil
        stack = nil
        remark = nil
        isGrowing = false
        dry = []
        if let status { job.run(status, work) }
    }

    private func fill(_ callNumber: String, record: String?, at endpoint: CatalogEndpoint) async throws {
        let job = job
        // With matches to go back to, the box keeps the words that found them
        if matches.isEmpty {
            start = callNumber
            if field != .callNumber { field = .any }
        }
        var new = Shelf()
        try await new.start(at: callNumber, endpoint: endpoint)
        guard job === self.job else { return }
        guard !new.items.isEmpty else { throw CatalogEndpoint.Problem(message: "The catalog lists nothing near “\(callNumber)”.") }
        shelf = new
        let i = new.items.firstIndex { $0.record.id == record } ?? new.landing
        selected = new.items[i].id
        settle(on: new.items[i])
    }

    var atStart: Bool { stack?.atStart ?? shelf.atStart }
    var atEnd: Bool { stack?.atEnd ?? shelf.atEnd }

    func isDone(later: Bool) -> Bool { later ? atEnd : atStart }

    /// Whether there may be more that way, as far as is known
    func canGrow(later: Bool) -> Bool { !isDone(later: later) && !dry.contains(later) && job.problem == nil }

    /// Gets more before the reader is there
    func prepare(later: Bool, at endpoint: CatalogEndpoint) {
        if canGrow(later: later) { grow(later: later, at: endpoint) }
    }

    func turn(_ way: Int) { turns += way }

    func grow(later: Bool, at endpoint: CatalogEndpoint) {
        guard job.status == nil, !shelf.items.isEmpty, !isDone(later: later) else { return }
        let name = library, before = visible.count
        remark = nil
        dry.remove(later)
        isGrowing = true
        job.run("Getting more of the shelf…") { job in
            defer { if job === self.job { self.isGrowing = false } }
            if var stack = self.stack {
                // A page can turn out to hold nothing with a call number here
                for _ in 0..<3 where stack.items.count == before && !(later ? stack.atEnd : stack.atStart) {
                    if later { try await stack.more(at: endpoint) } else { try await stack.earlier(at: endpoint) }
                }
                guard job === self.job else { return }
                if stack.items.count == before { self.dry.insert(later) }
                self.stack = stack
            } else {
                // Without a list of its own, one library is looked for among all of them
                let all = self.shelf.items.count
                var new = self.shelf
                func count() -> Int { name.map { name in new.items.count { $0.libraries.contains(name) } } ?? new.items.count }
                for _ in 0..<(name == nil ? 1 : 8) {
                    if later { try await new.more(at: endpoint) } else { try await new.earlier(at: endpoint) }
                    guard job === self.job else { return }
                    if count() >= before + 8 || (later ? new.atEnd : new.atStart) { break }
                }
                if count() < before + 8 { self.dry.insert(later) }
                self.shelf = new // all at once, so the shelf changes once
                if let name, count() == before {
                    self.remark = "Nothing for \(name) in the \((new.items.count - all).formatted()) books \(later ? "after" : "before") these. Browse again to go further."
                }
            }
        }
    }

    /// Shows one library, or all of them, around the books in view now
    func show(_ name: String?, near given: ShelfItem? = nil, at endpoint: CatalogEndpoint) {
        let chosen = selection, wasGrouped = isGrouped, seen = inView
        // The chosen book if it's in view, or else the first that is
        let here = given ?? (isGrouped || seen.contains { $0.id == selected } ? chosen : nil) ?? seen.first
        job.cancel()
        job = Job()
        remark = nil
        dry = []
        isGrowing = false
        stack = nil
        isGrouped = false
        library = name
        guard let here else { return }

        // What's loaded shows at once, and the library's own shelf fills in around it
        let items = visible
        if let place = shelf.items.firstIndex(where: { $0.record.id == here.record.id }) {
            let later = Set(shelf.items[place...].map(\.id))
            if let next = items.first(where: { later.contains($0.id) }) ?? items.last { change(to: next, from: wasGrouped ? [] : seen) }
        } else if name == nil {
            return open(here.callNumber, record: here.record.id, at: endpoint) // it has gone past what was loaded
        }
        guard let name else { return }
        job.run("Going to \(name)’s own shelf…") { job in
            let stack = try await LibraryStack.open(name, near: here, at: endpoint)
            guard job === self.job, let stack else { return }
            let seen = self.inView, chosen = self.selection
            self.stack = stack
            let same = stack.items.first { $0.record.id == chosen?.record.id }
            if let item = same ?? stack.items.first(where: { $0.id == stack.landing }) { self.change(to: item, from: seen) }
        }
    }

    /// Chooses a book on a shelf that has just changed, and goes to it only if nothing that was in view is still there
    private func change(to item: ShelfItem, from seen: [ShelfItem]) {
        let records = Set(visible.map(\.record.id))
        if seen.contains(where: { records.contains($0.record.id) }) { selected = item.id } else { settle(on: item) }
    }

    /// Chooses a book, with a few before it in view
    private func settle(on item: ShelfItem) {
        guard let i = visible.firstIndex(where: { $0.id == item.id }) else { return }
        selected = item.id
        position = visible[max(0, i - 2)].id
        jump = Jump(id: position, count: jump.count + 1)
    }
}

/// How the shelf is drawn
private enum ShelfStyle: String, CaseIterable {
    case covers = "Covers", spines = "Spines", list = "List"

    var symbol: String {
        switch self {
        case .covers: "book.closed"
        case .spines: "books.vertical"
        case .list: "list.bullet"
        }
    }
}

struct ShelfView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("shelfStyle") private var style = ShelfStyle.covers
    @State private var callNumber = ""

    private var browser: ShelfBrowser { model.library.shelf }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker("Search in", selection: Binding(get: { browser.field }, set: { field in
                    browser.field = field
                    // Matches on screen are for the field before
                    if browser.shelf.items.isEmpty, !browser.matches.isEmpty { go() }
                })) {
                    ForEach(ShelfField.allCases, id: \.self) { Text($0.rawValue) }
                }
                .labelsHidden().fixedSize()
                TextField(hint, text: $callNumber).textFieldStyle(.roundedBorder).onSubmit(go)
                Button("Find", action: go).disabled(trimmed.isEmpty)
                Picker("View", selection: $style) {
                    ForEach(ShelfStyle.allCases, id: \.self) { Label($0.rawValue, systemImage: $0.symbol).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            if browser.shelf.items.isEmpty { JobStatus(job: browser.job) }
            if browser.shelf.items.isEmpty {
                if !browser.matches.isEmpty {
                    MatchList(browser: browser)
                } else if browser.job.status == nil {
                    ContentUnavailableView("Browse the shelves", systemImage: "books.vertical",
                                           description: Text("See what sits beside a book, as you would in the stacks. Enter an author, title, subject or call number, or click Shelf beside any record."))
                        .frame(maxWidth: .infinity)
                }
            } else {
                if !browser.matches.isEmpty {
                    Button("Back to matches for “\(browser.query)”", systemImage: "chevron.left") { browser.backToMatches() }.buttonStyle(.borderless)
                }
                controls
                LibraryBar(browser: browser)
                Group {
                    if style == .list {
                        ShelfList(browser: browser)
                    } else if browser.isGrouped {
                        LibraryShelves(browser: browser, hasCovers: style == .covers)
                    } else {
                        Bookcase(browser: browser, hasCovers: style == .covers).id(style)
                    }
                }
                .overlay(alignment: .top) { news }
                if let item = browser.selection { ShelfDetail(item: item, cover: browser.covers.images[item.record.id]) }
                legend
                Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { callNumber = browser.start }
        .onChange(of: browser.start) { callNumber = browser.start }
    }

    /// Over the shelf, so that it doesn't push the shelf down and up again
    @ViewBuilder private var news: some View {
        if browser.job.problem != nil || browser.remark != nil {
            VStack(alignment: .leading) {
                if let problem = browser.job.problem { Notice(text: problem) }
                if let remark = browser.remark { Text(remark).font(.callout) }
            }
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(.regularMaterial, in: .rect(cornerRadius: 9))
            .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(.separator) }
            .frame(maxWidth: 460)
            .padding(6)
        }
    }

    private var trimmed: String { callNumber.trimmingCharacters(in: .whitespaces) }
    private var hint: String {
        switch browser.field {
        case .any: "Author, title, subject or call number"
        case .author: "Author, such as Stephen King"
        case .title: "Words from a title"
        case .subject: "Subject, such as beekeeping"
        case .callNumber: "Call number, such as SF538 .C37"
        }
    }
    private func go() { if !trimmed.isEmpty { browser.go(trimmed, at: model.endpoint) } }

    private var note: String {
        let short = Set(browser.shelf.cutShort).sorted()
        let order = if let stack = browser.stack {
            "\(stack.library)’s own shelf, in call number order. It has \(stack.total.formatted()) in “\(stack.subject)”."
        } else if let library = browser.library {
            "In call number order, showing only \(library)."
        } else if browser.isGrouped {
            "Each library in call number order."
        } else {
            "In call number order across all of Cornell’s libraries, so neighbors here can be in different buildings."
        }
        return order + " Library counts are for the part of the shelves loaded so far. A copy’s own label can differ: check the record before you go to the shelf."
            + (style == .spines ? " Book sizes are only for looks." : style == .covers ? " Covers are from Google Books, which gets the books’ OCLC numbers and ISBNs to find them." : "")
            + (short.isEmpty ? "" : " Too many books share \(short.formatted(.list(type: .and))) to show them all.")
    }

    private var legend: some View {
        HStack(spacing: 14) {
            ForEach(ShelfItem.Place.allCases.filter { place in place != .unknown || browser.visible.contains { $0.place == place } }, id: \.self) { place in
                Label { Text(place.rawValue) } icon: { Image(systemName: place.symbol).foregroundStyle(place.color) }
            }
        }
        .font(.callout)
    }

    private var controls: some View {
        HStack(spacing: 14) {
            HStack(spacing: 6) {
                Button { browser.turn(-1) } label: { Label(style == .list ? "Browse Up" : "Browse Left", systemImage: style == .list ? "chevron.up" : "chevron.left") }
                    .disabled(browser.isGrouped)
                Button { browser.turn(1) } label: {
                    HStack(spacing: 4) {
                        Text(style == .list ? "Browse Down" : "Browse Right")
                        Image(systemName: style == .list ? "chevron.down" : "chevron.right")
                    }
                }
                .disabled(browser.isGrouped) // each shelf scrolls on its own
            }
            .fixedSize()
            if browser.job.status != nil, !browser.isGrowing { JobStatus(job: browser.job).font(.callout) } else { Spacer() }
            Button("Ask AI About This Shelf", systemImage: "sparkles") { model.askFromElsewhere(Shelf.question(about: browser.inView)) }
                .disabled(model.isAnswering)
                .help("Starts a chat with \(model.agent.name) about the books in view, and sends it their titles")
        }
    }
}

/// Books that match what was typed, each a way to its shelf
private struct MatchList: View {
    @Environment(AppModel.self) private var model
    let browser: ShelfBrowser

    var body: some View {
        Text("Pick one to see what’s around it on the shelf.").foregroundStyle(.secondary)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(browser.matches) { group in
                    HStack(alignment: .firstTextBaseline) {
                        Text(group.title).font(.headline)
                        if group.total > group.records.count {
                            Text("\(group.records.count) of \(group.total.formatted()) records").font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.top, 12).padding(.bottom, 4).padding(.horizontal, 10)
                    ForEach(group.records) { record in
                        Button { browser.open(record, at: model.endpoint) } label: { row(record) }.buttonStyle(.plain)
                    }
                }
                Text("Not here? Choose a field beside the box to see more from it, or add a word.").font(.callout).foregroundStyle(.secondary).padding(10)
            }
        }
        .background(.background, in: .rect(cornerRadius: 7))
        .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(.separator) }
    }

    private func row(_ record: Record) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(record.title).lineLimit(2)
                let detail = [record.author?.replacing(/,? author\.?$/, with: ""), record.year, record.format].compactMap { $0 }.joined(separator: " · ")
                if !detail.isEmpty { Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer()
            Label("Shelf", systemImage: "books.vertical").font(.callout).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .overlay(alignment: .bottom) { Rectangle().fill(.separator).frame(height: 1) }
        .contentShape(.rect)
    }
}

private extension ShelfItem.Place {
    var symbol: String {
        switch self {
        case .shelf: "checkmark.circle.fill"
        case .out: "clock"
        case .online: "globe"
        case .unknown: "questionmark.circle"
        }
    }
    /// For the symbol beside text
    var color: Color {
        switch self {
        case .shelf: .cornellRed
        case .out, .unknown: .secondary
        case .online: .blue
        }
    }
}

/// The libraries on this stretch of shelf: one click shows only that one
private struct LibraryBar: View {
    @Environment(AppModel.self) private var model
    @Bindable var browser: ShelfBrowser

    var body: some View {
        HStack(spacing: 10) {
            // One line whatever turns up, so the shelf below stays where it is
            ScrollViewReader { scroll in
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        chip("All libraries", browser.shelf.items.count, isOn: browser.library == nil) { browser.show(nil, at: model.endpoint) }
                        ForEach(browser.libraries) { library in
                            chip(library.name, count(library), isOn: browser.library == library.name) { browser.show(library.name, at: model.endpoint) }.id(library.name)
                        }
                    }
                }
                .scrollIndicators(.never)
                .onChange(of: browser.library) { if let name = browser.library { withAnimation { scroll.scrollTo(name, anchor: .center) } } }
            }
            Menu("Libraries") {
                Button("All libraries") { browser.show(nil, at: model.endpoint) }
                Divider()
                ForEach(browser.libraries) { library in
                    Button("\(library.name) (\(count(library)))") { browser.show(library.name, at: model.endpoint) }
                }
            }
            .fixedSize()
            .help("Every library on this part of the shelves")
            Toggle("Group by library", isOn: Binding(get: { browser.isGrouped }, set: { isOn in
                if isOn, browser.library != nil { browser.show(nil, at: model.endpoint) }
                browser.isGrouped = isOn
            }))
            .toggleStyle(.switch).controlSize(.small).fixedSize()
            .help("Give each library a shelf of its own")
        }
    }

    private func count(_ library: Shelf.LibraryShelf) -> Int { browser.stack?.library == library.name ? browser.visible.count : library.items.count }

    private func chip(_ name: String, _ count: Int, isOn: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(name)
                Text("\(count)").foregroundStyle(.secondary).monospacedDigit()
            }
            .font(.callout)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(isOn ? AnyShapeStyle(Color.cornellRed.opacity(0.2)) : AnyShapeStyle(.quaternary.opacity(0.5)), in: .capsule)
            .overlay { Capsule().strokeBorder(isOn ? AnyShapeStyle(Color.cornellRed) : AnyShapeStyle(.clear)) }
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(name), \(count) books")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// At either end of a shelf: more on its way, a button for it, or that there is none
private struct ShelfEnd: View {
    let browser: ShelfBrowser
    let isLater: Bool
    var isVertical = false

    static let start = "start", end = "end" // no book's id is like these

    var body: some View {
        Group {
            if browser.isDone(later: isLater) {
                Text(browser.stack.map { "\(isLater ? "Last" : "First") in \($0.subject)" } ?? (isLater ? "End of the shelves" : "Start of the shelves"))
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            } else if browser.canGrow(later: isLater) || browser.isGrowing {
                ProgressView().controlSize(.small)
            } else {
                Button(isVertical ? (isLater ? "Browse Down" : "Browse Up") : (isLater ? "Browse Right" : "Browse Left")) { browser.turn(isLater ? 1 : -1) }
            }
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A shelf for each library, one above another
private struct LibraryShelves: View {
    @Environment(AppModel.self) private var model
    let browser: ShelfBrowser
    let hasCovers: Bool

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                ForEach(browser.libraries) { library in
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(library.name).font(.headline)
                            Text("\(library.items.count)").foregroundStyle(.secondary)
                            Spacer()
                            Button("Only This Library") { browser.show(library.name, at: model.endpoint) }.buttonStyle(.link)
                        }
                        ScrollViewReader { scroll in
                            ScrollView(.horizontal) {
                                LazyHStack(alignment: .bottom, spacing: hasCovers ? 10 : 3) {
                                    ForEach(library.items) { item in
                                        if hasCovers {
                                            CoverBook(browser: browser, item: item, isSmall: true)
                                        } else {
                                            Spine(item: item, isSelected: item.id == browser.selected, isSmall: true) { browser.selected = item.id }
                                        }
                                    }
                                    // The rest of it is on the library's own shelf
                                    Button("More at \(library.name)") { browser.show(library.name, near: library.items.last, at: model.endpoint) }
                                        .padding(12).frame(height: 150)
                                }
                                .padding(.top, hasCovers ? 0 : 14)
                            }
                            .scrollIndicators(.never)
                            .frame(height: hasCovers ? CoverBook.height(isSmall: true) : Spine.tallest(isSmall: true) + 14)
                            .background(alignment: .top) { if hasCovers { Board().padding(.top, CoverBook.shelf(isSmall: true)) } }
                            .onAppear { if let id = nearest(library.items) { scroll.scrollTo(id, anchor: .leading) } }
                        }
                        if !hasCovers { Board() }
                    }
                }
            }
        }
    }

    /// Each shelf starts at about the place the reader was at
    private func nearest(_ items: [ShelfItem]) -> ShelfItem.ID? {
        guard let here = browser.shelf.items.firstIndex(where: { $0.id == browser.selected }) else { return nil }
        let later = Set(browser.shelf.items[here...].map(\.id))
        return items.first { later.contains($0.id) }?.id
    }
}

/// The board the books stand on
private struct Board: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 2)
            .fill(LinearGradient(colors: [Color(red: 0.60, green: 0.43, blue: 0.28), Color(red: 0.40, green: 0.27, blue: 0.16)], startPoint: .top, endPoint: .bottom))
            .frame(height: 12)
    }
}

private struct Bookcase: View {
    @Environment(AppModel.self) private var model
    let browser: ShelfBrowser
    let hasCovers: Bool

    var body: some View {
        let items = browser.visible
        let books = items.map { ShelfLayout.Entry(id: $0.id, record: $0.record.id, length: hasCovers ? CoverBook.width(isSmall: false) : Spine.width(of: $0)) }
        let ends = [ShelfEnd.start, ShelfEnd.end].map { ShelfLayout.Entry(id: $0, length: 130) }
        VStack(spacing: 0) {
            ShelfStrip(browser: browser, endpoint: model.endpoint, layout: ShelfLayout([ends[0]] + books + [ends[1]], spacing: hasCovers ? 10 : 3),
                       jump: browser.jump, turns: browser.turns, isIdle: browser.job.status == nil) { i in
                Group {
                    if i == 0 || i > items.count {
                        ShelfEnd(browser: browser, isLater: i > 0).padding(.bottom, hasCovers ? CoverBook.height(isSmall: false) - CoverBook.shelf(isSmall: false) : 0)
                    } else if hasCovers {
                        CoverBook(browser: browser, item: items[i - 1])
                    } else {
                        ShelfSpine(browser: browser, item: items[i - 1])
                    }
                }
                .environment(model)
            }
            .frame(height: hasCovers ? CoverBook.height(isSmall: false) : Spine.tallest(isSmall: false) + 14)
            .background(alignment: .top) { if hasCovers { Board().padding(.top, CoverBook.shelf(isSmall: false)) } }
            if !hasCovers { Board() }
        }
    }
}

/// A spine that keeps up with what's chosen by itself: the strip it's on isn't drawn again for that
private struct ShelfSpine: View {
    let browser: ShelfBrowser
    let item: ShelfItem

    var body: some View {
        Spine(item: item, isSelected: item.id == browser.selected) { browser.selected = item.id }
            .frame(maxHeight: .infinity, alignment: .bottom)
    }
}

/// A book facing out, with its call number on the edge of the shelf below it. Its place on the shelf is the
/// same with or without a picture, so nothing moves when one comes.
private struct CoverBook: View {
    @Environment(AppModel.self) private var model
    let browser: ShelfBrowser
    let item: ShelfItem
    var isSmall = false
    @State private var isHovered = false

    static func width(isSmall: Bool) -> CGFloat { isSmall ? 84 : 112 }
    private static func cover(isSmall: Bool) -> CGFloat { isSmall ? 126 : 170 }
    /// Where the board is, from the top
    static func shelf(isSmall: Bool) -> CGFloat { cover(isSmall: isSmall) + 16 }
    static func height(isSmall: Bool) -> CGFloat { shelf(isSmall: isSmall) + 12 + 46 }

    private var isSelected: Bool { item.id == browser.selected }
    private var isAway: Bool { item.place == .out || item.place == .unknown }

    var body: some View {
        Button { browser.selected = item.id } label: {
            VStack(spacing: 0) {
                face
                    .shadow(color: .black.opacity(0.3), radius: 2, x: 1, y: 1)
                    .offset(y: isSelected ? -8 : isHovered ? -4 : 0)
                    .animation(.easeOut(duration: 0.15), value: isHovered)
                    .animation(.easeOut(duration: 0.15), value: isSelected)
                    .frame(height: Self.shelf(isSmall: isSmall), alignment: .bottom)
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Image(systemName: item.place.symbol).foregroundStyle(item.place.color)
                    Text(item.callNumber).lineLimit(isSmall ? 2 : 3).multilineTextAlignment(.leading)
                }
                .font(.system(size: isSmall ? 9 : 10.5, weight: .medium))
                .padding(.top, 17)
                .frame(height: 58, alignment: .top)
            }
            .frame(width: Self.width(isSmall: isSmall))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .onAppear { browser.covers.want(item.record.id, at: model.endpoint) }
        .help(item.record.title)
        .accessibilityLabel("\(item.record.title), \(item.callNumber), \(item.place.rawValue)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder private var face: some View {
        let width = Self.width(isSmall: isSmall), height = Self.cover(isSmall: isSmall)
        if let image = browser.covers.images[item.record.id] {
            Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                .clipShape(.rect(cornerRadius: 3))
                .saturation(isAway ? 0.2 : 1)
                .overlay { if isAway { Color(nsColor: .windowBackgroundColor).opacity(0.6) } }
                .overlay { edge }
                .frame(maxWidth: width, maxHeight: height)
                .transition(.opacity)
        } else {
            VStack(alignment: .leading, spacing: 5) {
                Text(item.record.title).font(.system(size: isSmall ? 10 : 12, weight: .semibold)).lineLimit(isSmall ? 5 : 6)
                if let author = item.record.author { Text(author).font(.system(size: isSmall ? 8.5 : 10)).lineLimit(2).opacity(0.8) }
            }
            .multilineTextAlignment(.leading)
            .foregroundStyle(isAway ? AnyShapeStyle(.secondary) : AnyShapeStyle(.white))
            .padding(8).padding(.leading, 4)
            .frame(width: width, height: height, alignment: .topLeading)
            .background(isAway ? AnyShapeStyle(.quaternary) : AnyShapeStyle(item.binding))
            .overlay(alignment: .leading) { Rectangle().fill(.black.opacity(0.2)).frame(width: 5) }
            .clipShape(.rect(cornerRadius: 3))
            .overlay { edge }
            .transition(.opacity)
        }
    }

    private var edge: some View {
        RoundedRectangle(cornerRadius: 3).strokeBorder(isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(.separator), lineWidth: isSelected ? 3 : 1)
    }
}

private extension ShelfItem {
    /// The same book always gets the same looks
    var seed: Int { Int(record.id.suffix(6)) ?? 0 }

    /// The color of a book drawn without a picture
    var binding: Color {
        switch place {
        case .shelf: [Color(red: 0.70, green: 0.11, blue: 0.11), Color(red: 0.58, green: 0.09, blue: 0.10), Color(red: 0.47, green: 0.08, blue: 0.10)][seed % 3]
        case .online: [Color(red: 0.13, green: 0.36, blue: 0.62), Color(red: 0.10, green: 0.29, blue: 0.52)][seed % 2]
        case .out, .unknown: .clear
        }
    }
}

private struct Spine: View {
    let item: ShelfItem
    let isSelected: Bool
    var isSmall = false
    let action: () -> Void
    @State private var isHovered = false

    static func tallest(isSmall: Bool) -> CGFloat { isSmall ? 200 : 280 }

    static func width(of item: ShelfItem) -> CGFloat { 58 + CGFloat(item.seed / 5 % 4) * 5 }

    private var seed: Int { item.seed }
    private var height: CGFloat { isSmall ? 176 + CGFloat(seed % 5) * 6 : 236 + CGFloat(seed % 5) * 11 }
    private var labelHeight: CGFloat { isSmall ? 50 : 62 }
    private var width: CGFloat { Self.width(of: item) }

    /// Drawn as a gap on the shelf
    private var isAway: Bool { item.place == .out || item.place == .unknown }
    private var ink: Color { isAway ? .primary : .white }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: item.place.symbol).font(.caption)
                Text(item.record.title)
                    .font(.system(size: isSmall ? 11 : 12, weight: .medium))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(width: height - labelHeight - 42, height: width - 14, alignment: .leading)
                    .rotationEffect(.degrees(90))
                    .frame(width: width - 14, height: height - labelHeight - 42)
                VStack(spacing: 0) {
                    ForEach(Array(item.label.prefix(5).enumerated()), id: \.offset) { _, line in
                        Text(line).lineLimit(1).minimumScaleFactor(0.6)
                    }
                }
                .font(.system(size: isSmall ? 8.5 : 9.5, weight: .semibold))
                .foregroundStyle(.black)
                .frame(width: width - 8, height: labelHeight)
                .background(Color(white: 0.96), in: .rect(cornerRadius: 2))
            }
            .foregroundStyle(ink)
            .padding(.top, 8).padding(.bottom, 6)
            .frame(width: width, height: height)
            .background(item.binding, in: .rect(topLeadingRadius: 4, topTrailingRadius: 4))
            .overlay {
                UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4)
                    .strokeBorder(isSelected ? AnyShapeStyle(.primary) : isAway ? AnyShapeStyle(.secondary) : AnyShapeStyle(.clear),
                                  style: StrokeStyle(lineWidth: isSelected ? 3 : 1, dash: isAway && !isSelected ? [4, 3] : []))
            }
            .contentShape(.rect)
            // Pulled out a little, as a finger would
            .offset(y: isSelected ? -10 : isHovered ? -5 : 0)
            .animation(.easeOut(duration: 0.15), value: isHovered)
            .animation(.easeOut(duration: 0.15), value: isSelected)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(item.record.title)
        .accessibilityLabel("\(item.record.title), \(item.callNumber), \(item.place.rawValue)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct ShelfList: View {
    @Environment(AppModel.self) private var model
    let browser: ShelfBrowser

    var body: some View {
        Group { if browser.isGrouped { grouped } else { strip } }
            .background(.background, in: .rect(cornerRadius: 7))
            .clipShape(.rect(cornerRadius: 7))
            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(.separator) }
    }

    private var strip: some View {
        let items = browser.visible
        let rows = items.map { ShelfLayout.Entry(id: $0.id, record: $0.record.id, length: 31) }
        let ends = [ShelfEnd.start, ShelfEnd.end].map { ShelfLayout.Entry(id: $0, length: 44) }
        return ShelfStrip(browser: browser, endpoint: model.endpoint, layout: ShelfLayout([ends[0]] + rows + [ends[1]]), isVertical: true,
                          jump: browser.jump, turns: browser.turns, isIdle: browser.job.status == nil) { i in
            Group { if i == 0 || i > items.count { ShelfEnd(browser: browser, isLater: i > 0, isVertical: true) } else { ShelfRow(browser: browser, item: items[i - 1]) } }
                .environment(model)
        }
    }

    private var grouped: some View {
        ScrollView {
            LazyVStack(spacing: 0, pinnedViews: .sectionHeaders) {
                ForEach(browser.libraries) { library in
                    Section {
                        // A book in two libraries is listed under both, so each needs an identity of its own
                        ForEach(library.items.map { (key: library.name + $0.id, item: $0) }, id: \.key) { ShelfRow(browser: browser, item: $0.item) }
                        Button("More at \(library.name)") { browser.show(library.name, near: library.items.last, at: model.endpoint) }.padding(10)
                    } header: {
                        HStack {
                            Text(library.name).font(.headline)
                            Text("\(library.items.count)").foregroundStyle(.secondary)
                            Spacer()
                            Button("Only This Library") { browser.show(library.name, at: model.endpoint) }.buttonStyle(.link)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .background(.bar)
                    }
                }
            }
        }
    }
}

private struct ShelfRow: View {
    let browser: ShelfBrowser
    let item: ShelfItem

    var body: some View {
        Button { browser.selected = item.id } label: { row }
            .buttonStyle(.plain)
            .accessibilityAddTraits(item.id == browser.selected ? .isSelected : [])
    }

    private var row: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: item.place.symbol).foregroundStyle(item.place.color).accessibilityLabel(item.place.rawValue)
            Text(item.callNumber).font(.callout.monospacedDigit()).lineLimit(1).help(item.callNumber).frame(width: 170, alignment: .leading)
            Text(item.record.title).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            Text(item.library ?? (item.place == .online ? "Online" : "")).font(.callout).foregroundStyle(.secondary).lineLimit(1).frame(width: 150, alignment: .leading)
        }
        .padding(.horizontal, 10)
        .frame(height: 31)
        .background(item.id == browser.selected ? Color.cornellRed.opacity(0.18) : .clear)
        .overlay(alignment: .bottom) { Rectangle().fill(.separator).frame(height: 1) }
        .contentShape(.rect)
    }
}

/// The book taken off the shelf
private struct ShelfDetail: View {
    @Environment(AppModel.self) private var model
    let item: ShelfItem
    let cover: NSImage?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if let cover { Image(nsImage: cover).resizable().interpolation(.high).scaledToFit().clipShape(.rect(cornerRadius: 3)).frame(height: 66) }
            VStack(alignment: .leading, spacing: 4) {
                Text(item.record.title).font(.headline).lineLimit(2)
                Text(item.citation).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                Label { Text([item.callNumber, item.library, item.place.rawValue, item.record.format].compactMap { $0 }.joined(separator: " · ")) } icon: {
                    Image(systemName: item.place.symbol).foregroundStyle(item.place.color)
                }
                .font(.callout)
            }
            .textSelection(.enabled)
            Spacer()
            VStack(alignment: .trailing, spacing: 8) {
                HStack {
                    CiteButton(record: item.record).id(item.record.id) // a new book, a new citation
                    SaveButton(record: item.record)
                }
                AskButton(record: item.record, callNumber: item.callNumber).id(item.record.id)
                if let url = model.links.resolve(item.record.address) { Link("Open in Catalog", destination: url).tint(Color(nsColor: .linkColor)).font(.callout) }
            }
            .fixedSize()
        }
        .padding(12)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 9))
    }
}
