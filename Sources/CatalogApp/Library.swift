import AppKit
import CatalogCore
import Observation

/// The pages beside the chat
enum Page: String, CaseIterable, Identifiable {
    case saved, shelf, checkList, searches, snapshot, prompts

    var id: String { rawValue }
    var title: String {
        switch self {
        case .saved: "Saved Records"
        case .shelf: "Browse the Shelf"
        case .checkList: "Check a List"
        case .searches: "Search History"
        case .snapshot: "Collection Snapshot"
        case .prompts: "Custom Prompts"
        }
    }
    var symbol: String {
        switch self {
        case .saved: "bookmark"
        case .shelf: "books.vertical"
        case .checkList: "checklist"
        case .searches: "clock.arrow.circlepath"
        case .snapshot: "chart.bar"
        case .prompts: "lightbulb"
        }
    }
}

/// Something that takes a while: what it's doing now, and what went wrong
@MainActor @Observable
final class Job {
    var status: String?
    var problem: String?
    private var task: Task<Void, Never>?

    func run(_ first: String, _ work: @escaping @MainActor (Job) async throws -> Void) {
        guard status == nil else { return }
        status = first
        problem = nil
        task = Task {
            do {
                try await work(self)
            } catch {
                if !(error is CancellationError), !Task.isCancelled { problem = error.localizedDescription }
            }
            status = nil
        }
    }

    func cancel() { task?.cancel() }
}

/// What the user keeps: records and prompts. Each is one JSON file on this Mac.
@MainActor @Observable
final class Library {
    private(set) var saved: [SavedItem]
    var promptSets: [PromptSet] { didSet { keep(promptSets, in: promptFile) } }
    private(set) var problem: String?

    // Kept here so that work goes on while another page is showing
    let savedJob = Job(), snapshotJob = Job(), listJob = Job()
    let shelf = ShelfBrowser()
    var snapshot: Snapshot?
    var entries: [ListEntry] = []
    var results: [ListResult] = []
    var listNote: String?

    private let savedFile = JSONFile<[SavedItem]>("Saved Records.json")
    private let promptFile = JSONFile<[PromptSet]>("Prompts.json")

    init() {
        saved = savedFile.load() ?? []
        promptSets = (promptFile.load() ?? []).map { set in
            var set = set
            if ["New set", "My prompts"].contains(set.name) { set.name = PromptSet.defaultName } // what new ones used to be called
            return set
        }
    }

    private func keep<T: Codable>(_ value: T, in file: JSONFile<T>) {
        do {
            try file.save(value)
            problem = nil
        } catch {
            problem = "This change couldn’t be saved: \(error.localizedDescription)"
        }
    }

    func badge(_ page: Page) -> Int { page == .saved ? saved.count : 0 }

    // MARK: Saved records

    func isSaved(_ record: Record) -> Bool { saved.contains { $0.id == record.id } }

    func save(_ records: [Record], at endpoint: CatalogEndpoint) {
        let new = records.filter { !isSaved($0) }
        saved = new.map(SavedItem.init) + saved
        keep(saved, in: savedFile)
        // A record saved from an answer has only its title: the rest comes from the catalog
        fillIn(at: endpoint)
    }

    func remove(_ id: String) {
        saved.removeAll { $0.id == id }
        keep(saved, in: savedFile)
    }

    func removeAll() {
        savedJob.cancel()
        saved = []
        keep(saved, in: savedFile)
    }

    private func change(_ id: String, _ change: (inout SavedItem) -> Void) {
        guard let i = saved.firstIndex(where: { $0.id == id }) else { return }
        change(&saved[i])
    }

    func fillIn(at endpoint: CatalogEndpoint, then finish: @escaping @MainActor () -> Void = {}) {
        savedJob.run("Getting details…") { job in
            // Looked up afresh each time, for records saved meanwhile
            while let item = self.saved.first(where: { $0.source == nil }) {
                job.status = "Getting details: \(item.record.title)"
                try await self.details(item.record, at: endpoint)
            }
            finish()
        }
    }

    @discardableResult
    func details(_ record: Record, at endpoint: CatalogEndpoint) async throws -> CitationSource {
        if let source = saved.first(where: { $0.id == record.id })?.source { return source }
        let (full, source) = try await endpoint.detail(record.id)
        change(record.id) {
            $0.record = full
            $0.source = source
        }
        if isSaved(record) { keep(saved, in: savedFile) }
        return source
    }

    func checkAvailability(at endpoint: CatalogEndpoint, then finish: @escaping @MainActor () -> Void = {}) {
        savedJob.run("Checking availability…") { _ in
            for (id, availability) in try await endpoint.availability(self.saved.map(\.id)) { self.change(id) { $0.availability = availability } }
            self.keep(self.saved, in: self.savedFile)
            finish()
        }
    }

    // MARK: Prompts

    func keepPrompt(_ text: String) {
        if promptSets.isEmpty { promptSets.append(PromptSet(name: PromptSet.defaultName)) }
        if !promptSets[0].prompts.contains(text) { promptSets[0].prompts.append(text) }
    }

    // MARK: Check a list

    func check(_ list: [ListEntry], at endpoint: CatalogEndpoint) {
        listJob.run("Checking…") { job in
            for (n, entry) in list.enumerated() {
                job.status = "Checking \(n + 1) of \(list.count): \(entry.title.isEmpty ? entry.isbn : entry.title)"
                let result = try await ListMatcher.check(entry, at: endpoint)
                if let i = self.results.firstIndex(where: { $0.id == entry.id }) { self.results[i] = result } else { self.results.append(result) }
            }
            job.status = "Checking availability…"
            let ids = Set(self.results.filter { $0.availability == nil }.compactMap(\.record?.id))
            let found = try await endpoint.availability(Array(ids))
            for i in self.results.indices {
                if let id = self.results[i].record?.id, let availability = found[id] { self.results[i].availability = availability }
            }
        }
    }

    func resolve(_ id: UUID, as verdict: ListResult.Verdict) {
        guard let i = results.firstIndex(where: { $0.id == id }) else { return }
        results[i].verdict = verdict
        results[i].reason = "Decided by you"
        if verdict == .missing {
            results[i].record = nil
            results[i].availability = nil
        }
    }
}
