import CatalogCore
import Charts
import SwiftUI
import UniformTypeIdentifiers

/// Searches are run in the catalog itself; this lists the ones the agent made, to open there
struct SearchHistoryView: View {
    @Environment(AppModel.self) private var model

    private var chats: [Conversation] { model.conversations.filter { !$0.searches.isEmpty } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                if let url = model.links.resolve("/") { Link(destination: url) { Label("Search the Catalog", systemImage: "arrow.up.right.square") } }
                if let url = model.links.resolve("/advanced") { Link(destination: url) { Label("Advanced Search", systemImage: "arrow.up.right.square") } }
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            Text("Searches the AI made for your questions. They open in the catalog, in your browser.").foregroundStyle(.secondary)
            if chats.isEmpty {
                ContentUnavailableView("No searches yet", systemImage: "clock.arrow.circlepath", description: Text("Ask a question, and the searches behind its answer are listed here."))
            } else {
                List(chats) { chat in
                    Section {
                        ForEach(chat.searches) { row($0) }
                    } header: {
                        HStack {
                            Text(chat.title).lineLimit(1)
                            Text(chat.updatedAt.formatted(date: .abbreviated, time: .omitted)).foregroundStyle(.secondary)
                            Spacer()
                            Button("Open Chat") { model.page = nil; model.selectedID = chat.id }.buttonStyle(.link)
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func row(_ search: ToolCall) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(search.title).textSelection(.enabled)
            Spacer()
            if let url = search.pages.flatMap({ model.links.resolve($0.results) }) { Link("Results", destination: url) }
            if let url = search.pages?.edit.flatMap({ model.links.resolve($0) }) {
                Link("Edit Search", destination: url).help("Change it in the catalog’s advanced search form")
            }
        }
        .padding(.vertical, 4)
    }
}

struct SnapshotView: View {
    @Environment(AppModel.self) private var model
    @State private var topic = ""
    @State private var field = "subject"
    @State private var showsTable = false

    private var library: Library { model.library }
    private var isBusy: Bool { library.snapshotJob.status != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                TextField("Topic, such as bee culture", text: $topic).textFieldStyle(.roundedBorder).onSubmit(take)
                Picker("In", selection: $field) { ForEach(Snapshot.fields, id: \.0) { Text($0.1).tag($0.0) } }.fixedSize()
                Button("Take Snapshot", action: take).disabled(isBusy || topic.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            JobStatus(job: library.snapshotJob)
            if let snapshot = library.snapshot {
                HStack {
                    Toggle("Show as tables", isOn: $showsTable).toggleStyle(.switch).controlSize(.small)
                    Spacer()
                    Menu("Export", systemImage: "square.and.arrow.down") {
                        Button("Excel (.xlsx)") { Saver.save(rows: snapshot.rows, name: "collection-snapshot", type: "xlsx") }
                        Button("Picture (.png)") { savePicture(snapshot) }
                    }
                    .fixedSize()
                    .disabled(isBusy || snapshot.total == 0)
                }
                ScrollView { SnapshotCharts(snapshot: snapshot, showsTable: showsTable).padding(.trailing, 12) }
            } else if !isBusy {
                ContentUnavailableView("What does Cornell hold on a topic?", systemImage: "chart.bar",
                                       description: Text("Charts of its records by year, format, language and library, counted by the catalog."))
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func take() {
        let topic = topic.trimmingCharacters(in: .whitespaces), field = field, endpoint = model.endpoint
        guard !topic.isEmpty else { return }
        library.snapshotJob.run("Counting records…") { job in
            library.snapshot = nil
            library.snapshot = try await Snapshot.take(topic, field: field, at: endpoint) { partial, stage in
                library.snapshot = partial
                job.status = "Counting: \(stage)"
            }
        }
    }

    private func savePicture(_ snapshot: Snapshot) {
        let renderer = ImageRenderer(content: SnapshotCharts(snapshot: snapshot, showsTable: false).padding(28).frame(width: 760).background(.white).environment(\.colorScheme, .light))
        renderer.scale = 2
        guard let image = renderer.nsImage?.tiffRepresentation, let png = NSBitmapImageRep(data: image)?.representation(using: .png, properties: [:]) else { return }
        Saver.save(data: png, name: "collection-snapshot.png")
    }
}

private struct SnapshotCharts: View {
    let snapshot: Snapshot
    let showsTable: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            VStack(alignment: .leading, spacing: 2) {
                Text(snapshot.total.formatted()).font(.system(size: 40, weight: .semibold))
                Text("record\(snapshot.total == 1 ? "" : "s") for “\(snapshot.topic)” in \(label.lowercased()) · \(snapshot.date.formatted(date: .abbreviated, time: .omitted))").foregroundStyle(.secondary)
            }
            ForEach(snapshot.charts) { chart in
                VStack(alignment: .leading, spacing: 8) {
                    Text(chart.title).font(.headline)
                    if showsTable { table(chart.bars) } else if chart.title.hasPrefix("By year") { columns(chart.bars) } else { bars(Array(chart.bars.prefix(10))) }
                    if let note = note(chart) { Text(note).font(.caption).foregroundStyle(.secondary) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var label: String { Snapshot.fields.first { $0.0 == snapshot.field }?.1 ?? snapshot.field }

    private func note(_ chart: Snapshot.Chart) -> String? {
        let hidden = showsTable ? 0 : chart.title.hasPrefix("By year") ? 0 : chart.bars.count - 10
        let notes = [hidden > 0 ? "The 10 largest of \(chart.bars.count). The rest are in the table." : nil, chart.note].compactMap { $0 }
        return notes.isEmpty ? nil : notes.joined(separator: " ")
    }

    /// Decades, in order
    private func columns(_ bars: [Snapshot.Bar]) -> some View {
        Chart(bars) { bar in
            BarMark(x: .value("Years", bar.label), y: .value("Records", bar.count), width: .ratio(0.6))
                .foregroundStyle(Color.cornellRed)
                .clipShape(.rect(topLeadingRadius: 4, topTrailingRadius: 4))
                .annotation(position: .top) { Text(bar.count.formatted()).font(.caption).foregroundStyle(.secondary) }
        }
        .chartXScale(domain: bars.map(\.label))
        .chartXAxis { AxisMarks { _ in AxisValueLabel().foregroundStyle(Color.secondary) } }
        .chartYAxis(.hidden)
        .frame(height: 200)
    }

    private func bars(_ bars: [Snapshot.Bar]) -> some View {
        Chart(bars) { bar in
            BarMark(x: .value("Records", bar.count), y: .value("Group", bar.label), height: .fixed(14))
                .foregroundStyle(Color.cornellRed)
                .clipShape(.rect(bottomTrailingRadius: 4, topTrailingRadius: 4))
                .annotation(position: .trailing) { Text(bar.count.formatted()).font(.caption).foregroundStyle(.secondary) }
        }
        .chartYScale(domain: bars.map(\.label))
        .chartYAxis { AxisMarks(preset: .extended, position: .leading) { _ in AxisValueLabel().font(.callout).foregroundStyle(Color.primary) } }
        .chartXAxis(.hidden)
        .frame(height: CGFloat(bars.count) * 26 + 8)
    }

    private func table(_ bars: [Snapshot.Bar]) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 5) {
            ForEach(bars) { bar in
                GridRow {
                    Text(bar.label)
                    Text(bar.count.formatted()).monospacedDigit().gridColumnAlignment(.trailing)
                }
            }
        }
        .textSelection(.enabled)
    }
}

struct CustomPromptsView: View {
    @Environment(AppModel.self) private var model
    @State private var imports = false
    @State private var problem: String?
    @State private var deleting: PromptSet?

    var body: some View {
        @Bindable var library = model.library
        VStack(alignment: .leading, spacing: 12) {
            Text("Questions you ask often. They appear under Prompts, below the question box. Put [brackets] around a part to fill in each time.").foregroundStyle(.secondary)
            HStack {
                Button("New Custom Prompts", systemImage: "plus") {
                    let count = library.promptSets.count
                    library.promptSets.append(PromptSet(name: count == 0 ? PromptSet.defaultName : "\(PromptSet.defaultName) \(count + 1)", prompts: [""]))
                }
                Button("Open Shared Prompts…") { imports = true }
                if !library.promptSets.isEmpty { Button("Share All…") { share(library.promptSets, "catalog-prompts") } }
            }
            if let problem = problem ?? library.problem { Notice(text: problem) }
            if library.promptSets.isEmpty {
                ContentUnavailableView("No custom prompts yet", systemImage: "lightbulb", description: Text("Click New Custom Prompts, or Control-click a question you’ve asked and choose Keep as a Prompt."))
            } else {
                Form {
                    ForEach($library.promptSets) { $set in
                        Section {
                            TextField("Name", text: $set.name, prompt: Text("Course or topic"))
                            ForEach(set.prompts.indices, id: \.self) { i in
                                HStack {
                                    TextField("Prompt \(i + 1)", text: Binding(get: { set.prompts.indices.contains(i) ? set.prompts[i] : "" },
                                                                                set: { if set.prompts.indices.contains(i) { set.prompts[i] = $0 } }),
                                              prompt: Text("Which [topic] films can I stream?"), axis: .vertical)
                                    Button("Delete", systemImage: "minus.circle") { set.prompts.remove(at: i) }.labelStyle(.iconOnly).buttonStyle(.borderless)
                                }
                            }
                            HStack {
                                Button("Add Prompt") { set.prompts.append("") }
                                Spacer()
                                Button("Share…") { share([set], set.name) }
                                Button("Delete These Prompts…") { deleting = set }
                            }
                        }
                    }
                }
                .formStyle(.grouped)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .fileImporter(isPresented: $imports, allowedContentTypes: [.json]) { result in
            problem = nil
            do {
                let file = try result.get()
                let isScoped = file.startAccessingSecurityScopedResource()
                defer { if isScoped { file.stopAccessingSecurityScopedResource() } }
                library.promptSets += try PromptSet.read(Data(contentsOf: file))
            } catch { problem = error.localizedDescription }
        }
        .confirmationDialog("Delete “\(deleting?.name ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { set in
            Button("Delete", role: .destructive) { library.promptSets.removeAll { $0.id == set.id } }
        } message: { _ in Text("This can’t be undone.") }
    }

    private func share(_ sets: [PromptSet], _ name: String) {
        guard let data = try? PromptSet.export(sets) else { return }
        Saver.save(data: data, name: name.replacing(/[\/:]/, with: "-") + ".json")
    }
}
