import CatalogCore
import SwiftUI

struct MainView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("keepOnTop") private var keepOnTop = false
    @Environment(\.openWindow) private var openWindow
    @State private var search = ""
    @State private var confirmsDeleteAll = false

    var body: some View {
        @Bindable var model = model
        Group {
            if model.hasServer { window } else { WelcomeView() }
        }
        .alert("Go to the Ask a Librarian form?", isPresented: $model.confirmsLibrarian) {
            Button("Open in Browser") { NSWorkspace.shared.open(AppModel.librarianForm) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This takes you to the library’s own page, cornell.libwizard.com, in your web browser. Nothing from this app is sent.")
        }
        .background(WindowLevel(floating: keepOnTop))
        .task { await model.check() }
        .onAppear { model.showWindow = { openWindow(id: "main") } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await model.checkIfNeeded() }
        }
    }

    private var window: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 190, ideal: 230, max: 340)
        } detail: {
            Group {
                switch model.page {
                case .saved: SavedView()
                case .shelf: ShelfView()
                case .checkList: CheckListView()
                case .searches: SearchHistoryView()
                case .snapshot: SnapshotView()
                case .prompts: CustomPromptsView()
                case nil: ChatView()
                }
            }
            .frame(minWidth: 480, minHeight: 420)
        }
        .navigationTitle(model.page?.title ?? model.current?.title ?? AppModel.title)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("New Chat", systemImage: "square.and.pencil") { model.newChat() }
                    .help("Start a new chat (⌘N)")
                Menu("Save Conversation", systemImage: "square.and.arrow.down") {
                    ForEach(ConversationFormat.allCases) { format in
                        Button(format.label) { Saver.save(model.current, as: format, links: model.links) }
                    }
                }
                .help("Save this conversation as a file")
                .disabled(model.page != nil || model.current == nil || model.isAnswering)
                Button("Ask a Librarian", systemImage: "person.bubble") { model.askLibrarian() }
                    .help("Open the library’s question form in your browser")
                SettingsLink { Label("Settings", systemImage: "gearshape") }
                    .help("Catalog address and AI agents (⌘,)")
            }
        }
    }

    private var sidebar: some View {
        @Bindable var model = model
        let shown = model.conversations.filter { $0.matches(search.trimmingCharacters(in: .whitespaces)) }
        let selection = Binding<SidebarItem?>(
            get: { model.page.map(SidebarItem.page) ?? model.selectedID.map(SidebarItem.chat) },
            set: { item in
                switch item {
                case .page(let page): model.page = page
                case .chat(let id): model.page = nil; model.selectedID = id
                case nil: break
                }
            })
        return List(selection: selection) {
            Section("Library tools") {
                ForEach(Page.allCases) { page in
                    Label(page.title, systemImage: page.symbol)
                        .badge(model.library.badge(page))
                        .tag(SidebarItem.page(page))
                }
            }
            if shown.isEmpty {
                Section("Conversations") {
                    Text(model.conversations.isEmpty ? "None yet. They’re kept here, on this Mac only." : "None match “\(search)”.")
                        .fixedSize(horizontal: false, vertical: true)
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            ForEach(Conversation.groupedByDay(shown), id: \.label) { group in
                Section(group.label) {
                    ForEach(group.items) { chat in
                        row(chat)
                            .tag(SidebarItem.chat(chat.id))
                            .contextMenu { Button("Delete", role: .destructive) { model.delete(chat.id) } }
                    }
                }
            }
        }
        .safeAreaInset(edge: .top) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    CornellInsignia(size: 40)
                    Text(AppModel.title).font(.headline).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                Button { model.newChat() } label: {
                    Label("New Chat", systemImage: "square.and.pencil").fontWeight(.semibold).frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .help("Start a new chat (⌘N)")
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
        }
        .searchable(text: $search, placement: .sidebar, prompt: "Search conversations")
        .onDeleteCommand { if model.page == nil, let id = model.selectedID { model.delete(id) } }
        .safeAreaInset(edge: .bottom) {
            if !model.conversations.isEmpty {
                Button("Delete All…") { confirmsDeleteAll = true }
                    .buttonStyle(.link)
                    .font(.callout)
                    .padding(8)
            }
        }
        .confirmationDialog("Delete all \(model.conversations.count) conversations?", isPresented: $confirmsDeleteAll) {
            Button("Delete All", role: .destructive) { model.deleteAll() }
        } message: {
            Text("This can’t be undone.")
        }
    }

    private func row(_ chat: Conversation) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                Text(chat.title).lineLimit(2)
                Text("\(chat.questionCount) question\(chat.questionCount == 1 ? "" : "s") · \(chat.updatedAt.formatted(Calendar.current.isDateInToday(chat.updatedAt) ? .dateTime.hour().minute() : .dateTime.month().day()))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if model.answeringID == chat.id {
                Spacer(minLength: 0)
                ProgressView().controlSize(.mini)
            }
        }
        .padding(.vertical, 2)
    }
}

private enum SidebarItem: Hashable { case page(Page), chat(UUID) }

/// Keeps the window above others, so it can sit beside a browser
private struct WindowLevel: NSViewRepresentable {
    var floating: Bool

    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async { view.window?.level = floating ? .floating : .normal }
    }
}
