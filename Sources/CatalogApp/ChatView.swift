import CatalogCore
import SwiftUI

struct ChatView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("showTools") private var showTools = false
    @State private var showsPrompts = false
    @State private var isFollowing = true
    @FocusState private var isAsking: Bool

    private var canAsk: Bool { model.isReady && model.endpointStatus?.isUp != false }

    var body: some View {
        VStack(spacing: 0) {
            AgentBar()
            Divider()
            conversation
            Divider()
            composer
        }
        .onAppear { isAsking = true }
        .onChange(of: model.selectedID) { isAsking = true }
        .onChange(of: model.newChats) { isAsking = true }
        .onChange(of: canAsk) { isAsking = canAsk }
    }

    private var conversation: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    SetupView()
                    if let chat = model.current {
                        ForEach(chat.messages) { message in
                            MessageView(message: message, links: model.links, showTools: showTools)
                        }
                    } else if canAsk {
                        Intro { model.ask($0) }
                    }
                    if let error = model.saveError { Notice(text: error) }
                    Color.clear.frame(height: 1).id("end")
                }
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(16)
            }
            .modifier(FollowsAnswer(isFollowing: $isFollowing))
            .onChange(of: model.current?.messages.last) { if isFollowing { toEnd(scroll) } }
            .onChange(of: model.current?.messages.count) { follow(scroll) }
            .onChange(of: model.selectedID) { follow(scroll) }
        }
    }

    private func follow(_ scroll: ScrollViewProxy) {
        isFollowing = true
        toEnd(scroll)
    }

    /// After this update has been laid out, so the end is where the new text ends
    private func toEnd(_ scroll: ScrollViewProxy) {
        DispatchQueue.main.async { scroll.scrollTo("end", anchor: .bottom) }
    }

    private var composer: some View {
        @Bindable var model = model
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .bottom, spacing: 8) {
                TextField(placeholder, text: $model.draft, axis: .vertical)
                    .lineLimit(1...8)
                    .textFieldStyle(.plain)
                    .focused($isAsking)
                    .onSubmit { model.ask(model.draft) }
                    .padding(9)
                    .background(.background, in: .rect(cornerRadius: 9))
                    .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(.separator) }
                    .disabled(!canAsk)
                    .help("Return to ask, ⌥Return for a new line")
                if model.isAnswering {
                    Button("Stop", systemImage: "stop.fill") { model.stop() }
                        .keyboardShortcut(".", modifiers: .command)
                        .controlSize(.large)
                } else {
                    Button("Ask") { model.ask(model.draft) }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(!canAsk || model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            HStack {
                Button("Prompts", systemImage: "lightbulb") { showsPrompts = true }
                    .disabled(!canAsk || model.isAnswering)
                    .popover(isPresented: $showsPrompts, arrowEdge: .top) { PromptsView(own: model.library.promptSets, pick: pick) }
                Spacer()
                Toggle("Show tool usage", isOn: $showTools)
                    .toggleStyle(.switch)
                    .help("Under each answer, the catalog tools the agent called")
            }
            .controlSize(.small)
            Text("Answered by \(model.agent.name) from the catalog’s MCP tools, using your own account. Check the linked records.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(12)
        .background(.bar)
    }

    private var placeholder: String {
        !canAsk ? "Finish the setup above to start"
            : model.current == nil ? "Ask \(model.agent.name) about the catalog…" : "Ask a follow-up…"
    }

    /// Asks a complete prompt at once; one with a [blank] goes in the box with the blank selected
    private func pick(_ prompt: String) {
        showsPrompts = false
        guard let blank = prompt.firstRange(of: /\[[^\]]+\]/) else { return model.ask(prompt) }
        model.draft = prompt
        isAsking = true
        let selection = NSRange(blank, in: prompt)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { // once the popover has closed and the box has focus
            if let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.string == prompt { editor.setSelectedRange(selection) }
        }
    }
}

/// Whether to stay at the end while an answer grows: not once the reader has scrolled up to read
private struct FollowsAnswer: ViewModifier {
    @Binding var isFollowing: Bool

    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content.onScrollPhaseChange { _, phase, context in
                if phase == .interacting {
                    isFollowing = false
                } else if phase == .idle, !isFollowing {
                    let geometry = context.geometry
                    isFollowing = geometry.contentSize.height - geometry.visibleRect.maxY < 60
                }
            }
        } else {
            content // can't tell on macOS 14, so it always follows
        }
    }
}

/// Which agent answers, with its status, and which model
private struct AgentBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 6) {
            ForEach(AgentID.allCases) { agent in
                let status = model.statuses[agent]
                Button { model.pick(agent: agent) } label: {
                    HStack(spacing: 6) {
                        AgentIcon(agent: agent)
                        Text(agent.name)
                        Circle().fill(status?.state == .ready ? .green : status == nil ? .gray : .orange).frame(width: 7, height: 7)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(model.agent == agent ? AnyShapeStyle(Color.cornellRed.opacity(0.14)) : AnyShapeStyle(.clear), in: .capsule)
                    .overlay { Capsule().strokeBorder(model.agent == agent ? AnyShapeStyle(Color.cornellRed) : AnyShapeStyle(.separator)) }
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .help(status?.label ?? "Checking…")
                .accessibilityLabel("\(agent.name), \(status?.label ?? "Checking")")
                .accessibilityAddTraits(model.agent == agent ? .isSelected : [])
            }
            Spacer()
            if model.isReady, let models = model.status?.models, !models.isEmpty {
                Picker("Model", selection: Binding(get: { model.modelID ?? "" }, set: { model.pick(model: $0) })) {
                    ForEach(models) { Text($0.label).tag($0.id).help($0.detail) }
                }
                .labelsHidden()
                .fixedSize()
                .help("Model")
            }
        }
        .disabled(model.isAnswering)
        .padding(.horizontal, 12).padding(.vertical, 8)
    }
}

struct AgentIcon: View {
    let agent: AgentID
    var size: CGFloat = 16

    var body: some View {
        if let image = Self.images[agent] {
            Image(nsImage: image).resizable().frame(width: size, height: size).accessibilityHidden(true)
        }
    }

    private static let images: [AgentID: NSImage] = Dictionary(uniqueKeysWithValues: AgentID.allCases.compactMap { agent in
        Bundle.main.url(forResource: agent.rawValue, withExtension: "svg").flatMap(NSImage.init(contentsOf:)).map { (agent, $0) }
    })
}

private struct Intro: View {
    let ask: (String) -> Void
    private let examples = PromptSection.all[0].prompts.prefix(4)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("What are you looking for?").font(.title2.bold())
            Text("Ask for anything the library holds. Answers come from the catalog’s own search, records and availability.")
                .foregroundStyle(.secondary)
            ForEach(Array(examples), id: \.self) { example in
                Button { ask(example) } label: {
                    Text(example)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 9))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            Text("Find more under Prompts, below the question box.").font(.callout).foregroundStyle(.secondary)
        }
        .padding(.top, 12)
    }
}

struct Notice: View {
    let text: String

    var body: some View {
        Label { Text(text).textSelection(.enabled) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.orange.opacity(0.12), in: .rect(cornerRadius: 9))
    }
}
