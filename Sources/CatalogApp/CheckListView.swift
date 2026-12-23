import CatalogCore
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

struct CheckListView: View {
    @Environment(AppModel.self) private var model
    @State private var text = ""
    @State private var picksFile = false
    @State private var isTargeted = false
    @State private var shown: ListResult.Verdict?

    private var library: Library { model.library }
    private var isBusy: Bool { library.listJob.status != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            JobStatus(job: library.listJob)
            if let note = library.listNote { Notice(text: note) }
            if !library.results.isEmpty { results } else if !library.entries.isEmpty { review } else { input }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .dropDestination(for: URL.self) { files, _ in
            guard !isBusy, let file = files.first else { return false }
            read(file)
            return true
        } isTargeted: { isTargeted = $0 }
        .overlay { if isTargeted { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.cornellRed, lineWidth: 3).padding(4) } }
        .fileImporter(isPresented: $picksFile, allowedContentTypes: Document.types) { if case .success(let file) = $0 { read(file) } }
    }

    // MARK: 1. The document

    private var input: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("See what Cornell holds from a syllabus, bibliography or spreadsheet.").font(.title3.bold())
            Text("Drop a file here, or paste the text. Takes PDF, Word, Excel, CSV, RIS, BibTeX and plain text.").foregroundStyle(.secondary)
            Button("Choose File…", systemImage: "doc.badge.plus") { picksFile = true }
            TextEditor(text: $text)
                .font(.body)
                .padding(6)
                .background(.background, in: .rect(cornerRadius: 9))
                .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(.separator) }
                .frame(minHeight: 140)
            HStack {
                Button("Find Titles in This Text") { read(text: text) }.buttonStyle(.borderedProminent)
                Button("It’s One Title or ISBN per Line") { start(ListReader.lines(text)) }
            }
            .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Text("Spreadsheets with a Title or ISBN column, RIS and BibTeX are read by the app. For anything else, the document’s text goes to \(model.agent.name) to find the titles. The app itself then matches them against the catalog.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .disabled(isBusy)
    }

    private func start(_ entries: [ListEntry], note: String? = nil) {
        library.entries = entries
        library.results = []
        library.listNote = entries.isEmpty ? "No titles were found." : note
    }

    private func read(_ file: URL) {
        library.listJob.run("Reading \(file.lastPathComponent)…") { _ in
            start([])
            library.listNote = nil
            let isScoped = file.startAccessingSecurityScopedResource()
            defer { if isScoped { file.stopAccessingSecurityScopedResource() } }
            try await find(in: try await Document.read(file))
        }
    }

    private func read(text: String) {
        library.listJob.run("Reading…") { _ in try await find(in: .text(text)) }
    }

    private func find(in document: Document) async throws {
        let text: String
        switch document {
        case .rows(let rows):
            if let entries = ListReader.table(rows) { return start(entries) }
            text = rows.map { $0.joined(separator: "\t") }.joined(separator: "\n")
        case .text(let whole):
            if let entries = ListReader.ris(whole) ?? ListReader.bibtex(whole) { return start(entries) }
            text = whole
        }
        let limit = 60_000
        library.listJob.status = "\(model.agent.name) is finding the titles…"
        let (entries, dropped) = try await model.readTitles(in: String(text.prefix(limit)))
        let notes = [text.count > limit ? "This document is long, so only its first \(limit.formatted()) characters were read." : nil,
                     dropped > 0 ? "\(dropped) title\(dropped == 1 ? "" : "s") from \(model.agent.name) couldn’t be found word for word in the document and \(dropped == 1 ? "was" : "were") left out." : nil].compactMap { $0 }
        start(entries, note: notes.isEmpty ? nil : notes.joined(separator: " "))
    }

    // MARK: 2. The titles found

    private var review: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(library.entries.count) title\(library.entries.count == 1 ? "" : "s") found").font(.title3.bold())
            Text("Remove anything that shouldn’t be checked. Each takes a few seconds.").foregroundStyle(.secondary)
            List(library.entries) { entry in
                HStack {
                    VStack(alignment: .leading) {
                        Text(entry.title.isEmpty ? "ISBN \(entry.isbn)" : entry.title)
                        Text([entry.author, entry.year, entry.title.isEmpty ? "" : entry.isbn].filter { !$0.isEmpty }.joined(separator: " · ")).font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Remove", systemImage: "xmark.circle") { library.entries.removeAll { $0.id == entry.id } }.labelStyle(.iconOnly).buttonStyle(.borderless)
                }
            }
            HStack {
                Button("Check \(library.entries.count) Title\(library.entries.count == 1 ? "" : "s")") { library.check(library.entries, at: model.endpoint) }.buttonStyle(.borderedProminent)
                Button("Start Over") { start([]); library.listNote = nil }
            }
            .disabled(isBusy)
        }
    }

    // MARK: 3. What Cornell has

    private var results: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                chip(nil, library.results.count)
                ForEach(ListResult.Verdict.allCases, id: \.self) { verdict in
                    let count = library.results.count { $0.verdict == verdict }
                    if count > 0 { chip(verdict, count) }
                }
            }
            List(library.results.filter { shown == nil || $0.verdict == shown }) { row($0) }
            HStack {
                Menu("Export", systemImage: "square.and.arrow.down") {
                    Button("Excel (.xlsx)") { Saver.save(rows: library.results.rows(links: model.links), name: "list-check", type: "xlsx") }
                    Button("CSV") { Saver.save(rows: library.results.rows(links: model.links), name: "list-check", type: "csv") }
                }
                .fixedSize()
                Button("Save Held Titles", systemImage: "bookmark") {
                    library.save(library.results.filter { [.held, .edition].contains($0.verdict) }.compactMap(\.record), at: model.endpoint)
                }
                let undone = library.entries.filter { entry in library.results.first { $0.id == entry.id }.map { $0.verdict == .failed } ?? true }
                if !undone.isEmpty { Button("Check \(undone.count) Left") { library.check(undone, at: model.endpoint) } }
                Spacer()
                Button("New List") { start([]); library.listNote = nil; shown = nil }
            }
            .disabled(isBusy)
        }
    }

    private func chip(_ verdict: ListResult.Verdict?, _ count: Int) -> some View {
        Button("\(verdict?.rawValue ?? "All") \(count)") { shown = verdict }
            .buttonStyle(.plain)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(shown == verdict ? AnyShapeStyle(Color.cornellRed.opacity(0.14)) : AnyShapeStyle(.quaternary.opacity(0.5)), in: .capsule)
    }

    private func row(_ result: ListResult) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol(result.verdict).0).foregroundStyle(symbol(result.verdict).1).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(result.entry.title.isEmpty ? "ISBN \(result.entry.isbn)" : result.entry.title).fontWeight(.semibold)
                Text("\(result.verdict.rawValue): \(result.reason)").font(.callout).foregroundStyle(.secondary)
                if let record = result.record { RecordText(record: record) }
                if let availability = result.availability { AvailabilityLabel(availability: availability) }
                if result.verdict == .uncertain {
                    HStack {
                        Text("Is this the listed title?").font(.callout)
                        Button("Yes") { library.resolve(result.id, as: .held) }
                        Button("No") { library.resolve(result.id, as: .missing) }
                    }
                    .controlSize(.small)
                    .disabled(isBusy)
                }
            }
            Spacer()
            if let record = result.record { SaveButton(record: record) }
        }
        .padding(.vertical, 5)
        .listItemTint(.monochrome)
    }

    private func symbol(_ verdict: ListResult.Verdict) -> (String, Color) {
        switch verdict {
        case .held: ("checkmark.circle.fill", .green)
        case .edition: ("checkmark.circle", .green)
        case .uncertain: ("questionmark.circle.fill", .orange)
        case .missing: ("xmark.circle", .secondary)
        case .failed: ("exclamationmark.triangle", .orange)
        }
    }
}

private enum Document {
    case rows([[String]]), text(String)

    static let types: [UTType] = [.pdf, .rtf, .commaSeparatedText, .tabSeparatedText, .plainText] + ["xlsx", "docx", "doc", "ris", "bib", "md"].compactMap { UTType(filenameExtension: $0) }

    static func read(_ file: URL) async throws -> Document {
        let type = file.pathExtension.lowercased()
        switch type {
        case "xlsx": return .rows(try await ListReader.xlsx(file))
        case "csv", "tsv": return .rows(Spreadsheet.parse(try plain(file)))
        case "pdf":
            guard let text = PDFDocument(url: file)?.string, text.contains(where: \.isLetter) else {
                throw CatalogEndpoint.Problem(message: "This PDF has no text in it. It may be a scan; copy its text with Preview and paste it here.")
            }
            return .text(text)
        case "docx", "doc", "rtf":
            let format: NSAttributedString.DocumentType = type == "docx" ? .officeOpenXML : type == "doc" ? .docFormat : .rtf
            return .text(try NSAttributedString(url: file, options: [.documentType: format], documentAttributes: nil).string)
        case "txt", "md", "ris", "bib", "text": return .text(try plain(file))
        default: throw CatalogEndpoint.Problem(message: "This kind of file can’t be read. Use PDF, Word, Excel (.xlsx), CSV, RIS, BibTeX or plain text.")
        }
    }

    private static func plain(_ file: URL) throws -> String {
        let data = try Data(contentsOf: file)
        // Older Excel saves CSV in Windows' own encoding
        return (String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) ?? String(decoding: data, as: UTF8.self)).replacingOccurrences(of: "\u{FEFF}", with: "")
    }
}
