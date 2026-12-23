import CatalogCore
import SwiftUI

/// What a page is doing, with a way to stop it
struct JobStatus: View {
    let job: Job

    var body: some View {
        if let status = job.status {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(status).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Button("Stop") { job.cancel() }.controlSize(.small)
            }
        }
        if let problem = job.problem { Notice(text: problem) }
    }
}

struct AvailabilityLabel: View {
    let availability: Availability

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label { Text(availability.summary) } icon: {
                Image(systemName: availability.isAvailable ? "checkmark.circle.fill" : "clock").foregroundStyle(availability.isAvailable ? .green : .orange)
            }
            ForEach(Array(availability.copies.prefix(4).enumerated()), id: \.offset) { _, copy in
                if !copy.callNumber.isEmpty { Text("\(copy.library) · \(copy.callNumber)").foregroundStyle(.secondary).textSelection(.enabled) }
            }
        }
        .font(.callout)
    }
}

/// Records under an answer, each to save or cite
struct RecordList: View {
    @Environment(AppModel.self) private var model
    let records: [Record]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(records.count == 1 ? "Save or cite this record" : "Save or cite these records").font(.headline)
            Text("Save keeps a record under Saved Records in the sidebar.").font(.callout).foregroundStyle(.secondary).padding(.bottom, 6)
            ViewThatFits(in: .vertical) {
                rows
                ScrollView { rows }
            }
            .frame(maxHeight: 400)
            HStack {
                if records.count > 1 {
                    Button("Save All \(records.count)", systemImage: "bookmark") { model.library.save(records, at: model.endpoint) }
                        .disabled(records.allSatisfy(model.library.isSaved))
                }
                Spacer()
                if records.contains(where: model.library.isSaved) {
                    Button("Show Saved Records") { model.page = .saved }.buttonStyle(.link)
                }
            }
            .padding(.top, 8)
        }
        .padding(14)
        .frame(width: 560)
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(records) { record in
                RecordRow(record: record).padding(.vertical, 6)
                Divider()
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct RecordRow: View {
    @Environment(AppModel.self) private var model
    let record: Record
    /// In Saved Records itself, where the button takes the record out
    var isInSavedList = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            RecordText(record: record)
            Spacer()
            Button("Shelf", systemImage: "books.vertical") {
                model.library.shelf.open(record, at: model.endpoint)
                model.page = .shelf
            }
            .controlSize(.small)
            .help("See what sits beside it on the shelf")
            if isInSavedList { AskButton(record: record, label: "Ask AI") }
            CiteButton(record: record)
            if isInSavedList {
                Button("Remove", systemImage: "trash") { model.library.remove(record.id) }.controlSize(.small).help("Remove from Saved Records")
            } else {
                SaveButton(record: record)
            }
        }
    }
}

struct RecordText: View {
    @Environment(AppModel.self) private var model
    let record: Record

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let url = model.links.resolve(record.address) { Link(record.title, destination: url).tint(Color(nsColor: .linkColor)).multilineTextAlignment(.leading) } else { Text(record.title) }
            let detail = [record.author, record.year, record.format, record.edition].compactMap { $0 }.joined(separator: " · ")
            if !detail.isEmpty { Text(detail).font(.callout).foregroundStyle(.secondary) }
        }
    }
}

struct SaveButton: View {
    @Environment(AppModel.self) private var model
    let record: Record

    var body: some View {
        let isSaved = model.library.isSaved(record)
        Button {
            if isSaved { model.library.remove(record.id) } else { model.library.save([record], at: model.endpoint) }
        } label: {
            // As wide as the longer label, so the row doesn't shift when it's clicked
            ZStack {
                Label("Saved", systemImage: "bookmark.fill").opacity(isSaved ? 1 : 0)
                Label("Save", systemImage: "bookmark").opacity(isSaved ? 0 : 1)
            }
        }
        .controlSize(.small)
        .tint(isSaved ? .cornellRed : nil)
        .help(isSaved ? "In Saved Records. Click to remove it." : "Keep this in Saved Records")
        .accessibilityLabel(isSaved ? "Saved. Remove from Saved Records" : "Save to Saved Records")
    }
}

/// Starts a chat about one item, with a ready-made question or the reader's own
struct AskButton: View {
    @Environment(AppModel.self) private var model
    let record: Record
    var callNumber: String?
    var label = "Ask AI About This Item"
    @State private var isOpen = false
    @State private var text = ""

    private static let ready = [
        ("What is it about?", "What is it about, and who is it for? Say what comes from the catalog record and what is your own knowledge."),
        ("Is it available now?", "Is it available now? Tell me which library has it and its call number, or how to read it online."),
        ("Find similar items", "Find three to five similar items in the catalog, linked, and say how each one compares."),
        ("More by the same author", "What else does the catalog have by the same author or creator? List the main ones, linked."),
    ]

    var body: some View {
        Button(label, systemImage: "sparkles") { isOpen = true }
            .controlSize(.small)
            .disabled(model.isAnswering)
            .help("Start a chat with \(model.agent.name) about this item")
            .popover(isPresented: $isOpen, arrowEdge: .bottom) { questions }
    }

    private var questions: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Ask about “\(record.title)”").font(.headline).lineLimit(2)
            ForEach(Self.ready, id: \.0) { name, question in
                Button { ask(question) } label: { Text(name).frame(maxWidth: .infinity, alignment: .leading) }
            }
            HStack {
                TextField("Or ask your own question", text: $text).textFieldStyle(.roundedBorder).onSubmit(askOwn)
                Button("Ask", action: askOwn).disabled(own.isEmpty)
            }
            Text("Starts a new chat with \(model.agent.name).").font(.caption).foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(width: 340)
    }

    private var own: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func askOwn() { if !own.isEmpty { ask(own) } }

    private func ask(_ question: String) {
        isOpen = false
        text = ""
        model.askFromElsewhere(record.question(question, callNumber: callNumber))
    }
}

struct CiteButton: View {
    @Environment(AppModel.self) private var model
    let record: Record
    @State private var isOpen = false
    @State private var source: CitationSource?
    @State private var problem: String?
    @State private var copied: CitationStyle?

    var body: some View {
        Button("Cite", systemImage: "quote.opening") { isOpen = true }
            .controlSize(.small)
            .popover(isPresented: $isOpen, arrowEdge: .trailing) { citations.task { await load() } }
    }

    private func load() async {
        guard source == nil else { return }
        problem = nil
        do { source = try await model.library.details(record, at: model.endpoint) } catch { problem = error.localizedDescription }
    }

    private var citations: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let source {
                ForEach(CitationStyle.allCases) { style in
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(style.rawValue) (\(style.edition))").font(.caption).foregroundStyle(.secondary)
                            Text(InlineMarkdown.attributed(style.markdown(source), links: model.links)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        Button(copied == style ? "Copied" : "Copy") {
                            Clipboard.copy([source], style)
                            copied = style
                        }
                        .controlSize(.small)
                    }
                }
                Divider()
                if !source.unplaced.isEmpty {
                    Notice(text: "The record also names \(source.unplaced.formatted(.list(type: .and))) without saying whether they’re authors, so they’re left out.")
                }
                Text("Formatted from the catalog record, not written by AI. Check names and capitals against your style guide.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else if let problem {
                Notice(text: problem)
                Button("Try Again") { Task { await load() } }
            } else {
                ProgressView("Reading the record…")
            }
        }
        .padding(14)
        .frame(width: 440)
    }
}

enum Clipboard {
    /// With italics where the other app takes them. A list goes in alphabetical order.
    @MainActor static func copy(_ sources: [CitationSource], _ style: CitationStyle) {
        let sorted = sources.sorted { style.plain($0).localizedStandardCompare(style.plain($1)) == .orderedAscending }
        copy(sorted.map(style.plain).joined(separator: "\n\n"), html: "<meta charset=\"utf-8\">" + sorted.map(style.html).joined())
    }

    @MainActor static func copy(_ text: String, html: String? = nil) {
        NSPasteboard.general.clearContents()
        if let html { NSPasteboard.general.setString(html, forType: .html) }
        NSPasteboard.general.setString(text, forType: .string)
    }
}

struct SavedView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmsRemoveAll = false

    private var library: Library { model.library }
    private var isBusy: Bool { library.savedJob.status != nil }

    var body: some View {
        VStack(spacing: 0) {
            if library.saved.isEmpty {
                ContentUnavailableView("No saved records", systemImage: "bookmark",
                                       description: Text("Under any answer, choose Save or Cite, then click Save beside each record you want to keep. They stay here, on this Mac, across chats."))
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    buttons
                    JobStatus(job: library.savedJob)
                }
                .padding(12)
                Divider()
                List(library.saved) { item in
                    VStack(alignment: .leading, spacing: 5) {
                        RecordRow(record: item.record, isInSavedList: true)
                        if let availability = item.availability {
                            AvailabilityLabel(availability: availability)
                            Text("Checked \(availability.checkedAt.formatted(.relative(presentation: .named)))").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 5)
                    .listItemTint(.monochrome) // otherwise its icons take the Mac’s accent colour
                }
            }
            if let problem = library.problem { Notice(text: problem).padding(12) }
        }
        .confirmationDialog("Remove all \(library.saved.count) saved records?", isPresented: $confirmsRemoveAll) {
            Button("Remove All", role: .destructive) { library.removeAll() }
        } message: { Text("This can’t be undone.") }
    }

    private var buttons: some View {
        HStack {
            Button("Check Availability", systemImage: "checkmark.circle") { library.checkAvailability(at: model.endpoint) }
            Button("Shelf Slip…", systemImage: "printer") {
                // Fetched again, since a slip is for walking to the shelf now
                library.checkAvailability(at: model.endpoint) { PDFWriter.print(ShelfSlip.html(library.saved)) }
            }
            .help("Print call numbers by library, in shelf order")
            Menu("Copy Citations", systemImage: "quote.opening") {
                ForEach(CitationStyle.allCases) { style in
                    Button(style.rawValue) { withSources { Clipboard.copy($0, style) } }
                }
            }
            .fixedSize()
            Menu("Export", systemImage: "square.and.arrow.down") {
                Button("Excel (.xlsx)") { withSources { _ in Saver.save(rows: library.saved.rows(links: model.links), name: "saved-records", type: "xlsx") } }
                Button("Zotero or EndNote (.ris)") { withSources { Saver.save(data: Data(Bibliography.ris($0).utf8), name: "saved-records.ris") } }
                Button("BibTeX (.bib)") { withSources { Saver.save(data: Data(Bibliography.bibtex($0).utf8), name: "saved-records.bib") } }
            }
            .fixedSize()
            Spacer()
            Button("Remove All…") { confirmsRemoveAll = true }
        }
        .disabled(isBusy)
    }

    private func withSources(_ use: @escaping @MainActor ([CitationSource]) -> Void) {
        library.fillIn(at: model.endpoint) { use(library.saved.compactMap(\.source)) }
    }
}
