import CatalogCore
import SwiftUI

struct MessageView: View {
    let message: Message
    let links: LinkPolicy
    let showTools: Bool
    @Environment(AppModel.self) private var model
    @State private var copied = false
    @State private var showsRecords = false

    private var records: [Record] { Record.linked(in: message.text, links: links) }

    var body: some View {
        switch message.role {
        case .divider:
            Text(message.text).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity)
        case .user:
            Text(message.text)
                .textSelection(.enabled)
                .padding(.horizontal, 13).padding(.vertical, 8)
                .background(Color.cornellRed.opacity(0.13), in: .rect(cornerRadius: 14))
                .padding(.leading, 60)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .contextMenu { Button("Keep as a Prompt") { model.library.keepPrompt(message.text) } }
        case .assistant:
            answer
        }
    }

    private var answer: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                if let agent = message.agent { AgentIcon(agent: agent, size: 14) }
                Text(message.byline).help(message.modelID ?? "")
            }
            .font(.caption).foregroundStyle(.secondary)
            if !message.text.isEmpty {
                MarkdownView(text: message.text, links: links, isWriting: message.status != nil)
            }
            if let status = message.status {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(status).foregroundStyle(.secondary)
                }
            }
            if let error = message.error { Notice(text: error) }
            if message.status == nil {
                if showTools { ToolUse(tools: message.tools, links: links) }
                if !message.text.isEmpty { actions }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var actions: some View {
        HStack(spacing: 14) {
            Button(copied ? "Copied" : "Copy Answer", systemImage: copied ? "checkmark" : "doc.on.doc") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(message.text, forType: .string)
                copied = true
                Task {
                    try? await Task.sleep(for: .seconds(1.5))
                    copied = false
                }
            }
            if !records.isEmpty {
                Button(records.count == 1 ? "Save or Cite" : "Save or Cite \(records.count) Records", systemImage: "bookmark") {
                    showsRecords = true
                }
                .popover(isPresented: $showsRecords, arrowEdge: .bottom) { RecordList(records: records) }
            }
            if MarkdownBlock.parse(message.text).contains(where: { if case .table = $0 { true } else { false } }) {
                Menu("Save Table", systemImage: "tablecells") {
                    Button("Excel (.xlsx)") { Saver.saveTables(message.text, type: "xlsx", links: links) }
                    Button("CSV") { Saver.saveTables(message.text, type: "csv", links: links) }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            let searches = message.tools.filter { $0.pages != nil }
            if !searches.isEmpty {
                Menu("Open Search in Catalog", systemImage: "arrow.up.right.square") {
                    ForEach(searches) { tool in
                        if let url = tool.pages.flatMap({ links.resolve($0.results) }) { Link(tool.title, destination: url) }
                    }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("See this search’s results in the catalog, in your browser")
            }
        }
        .buttonStyle(.borderless)
        .font(.callout)
    }
}

/// The catalog tools an answer used, as one line that opens to each call
private struct ToolUse: View {
    let tools: [ToolCall]
    let links: LinkPolicy
    @State private var isOpen = false

    private var summary: String {
        var names: [String] = []
        for tool in tools where !names.contains(tool.name) { names.append(tool.name) }
        let counts = names.map { name in
            let n = tools.count { $0.name == name }
            return n > 1 ? "\(name) ×\(n)" : name
        }
        return "\(tools.count) tool call\(tools.count == 1 ? "" : "s"): \(counts.joined(separator: " · "))"
    }

    var body: some View {
        Group {
            if tools.isEmpty {
                Text("No tools used: answered from the conversation.")
            } else {
                DisclosureGroup(isExpanded: $isOpen) {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(tools) { tool in
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(tool.name).monospaced()
                                Text(tool.text)
                                if let results = tool.pages.flatMap({ links.resolve($0.results) }) { Link("Results", destination: results) }
                                if let edit = tool.pages?.edit.flatMap({ links.resolve($0) }) { Link("Edit Search", destination: edit) }
                            }
                        }
                    }
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 4)
                } label: {
                    Label(summary, systemImage: "wrench.and.screwdriver")
                }
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}

struct MarkdownView: View {
    let text: String
    let links: LinkPolicy
    var isWriting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(MarkdownBlock.parse(text).enumerated()), id: \.offset) { _, block in
                BlockView(block: block, links: links, isWriting: isWriting)
            }
        }
        .textSelection(.enabled)
        .tint(.accentLink)
    }
}

private extension ShapeStyle where Self == Color {
    static var accentLink: Color { Color(nsColor: .linkColor) }
}

private struct BlockView: View {
    let block: MarkdownBlock
    let links: LinkPolicy
    let isWriting: Bool

    var body: some View {
        switch block {
        case .heading(let level, let text):
            inline(text).font(level <= 2 ? .title3.bold() : .headline).padding(.top, 4)
        case .paragraph(let text):
            inline(text)
        case .list(let items):
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text(item.marker).foregroundStyle(.secondary).monospacedDigit()
                        inline(item.text)
                    }
                    .padding(.leading, item.nested ? 20 : 0)
                }
            }
        case .code(let text):
            Text(text).font(.callout.monospaced())
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 7))
        case .rule:
            Divider()
        case .table(let header, let rows):
            table(header, rows)
        case .file(let name, let content, let complete):
            FileCard(raw: name, content: content, links: links, isWriting: !complete && isWriting)
        }
    }

    private func inline(_ text: String) -> some View {
        Text(InlineMarkdown.attributed(text, links: links))
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func table(_ header: [String], _ rows: [[String]]) -> some View {
        // Each column as wide as its longest cell needs, within reason; wide tables scroll
        let widths = header.indices.map { x in
            let longest = ([header] + rows).map { String(InlineMarkdown.attributed($0[x], links: links).characters).count }.max() ?? 0
            return min(230, max(44, CGFloat(longest) * 6.8 + 6))
        }
        return ScrollView(.horizontal) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(([header] + rows).enumerated()), id: \.offset) { y, row in
                    if y > 0 { Divider() }
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(Array(row.enumerated()), id: \.offset) { x, cell in
                            inline(cell).fontWeight(y == 0 ? .semibold : nil).frame(width: widths[x], alignment: .leading)
                        }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(y == 0 ? AnyShapeStyle(.quaternary.opacity(0.5)) : AnyShapeStyle(.clear))
                }
            }
            .font(.callout)
            .fixedSize(horizontal: true, vertical: false)
            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(.separator) }
            .clipShape(.rect(cornerRadius: 7))
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    }
}

/// A file the agent wrote, ready to save
private struct FileCard: View {
    let raw: String
    let content: String
    let links: LinkPolicy
    let isWriting: Bool

    var body: some View {
        let (name, type) = Export.fileName(raw)
        HStack(spacing: 12) {
            Image(systemName: ["csv", "tsv", "xlsx"].contains(type) ? "tablecells" : "doc.text")
                .font(.title2).foregroundStyle(Color.cornellRed)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).fontWeight(.semibold)
                Text(isWriting ? "Writing…" : detail(type)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if isWriting {
                ProgressView().controlSize(.small)
            } else {
                Button("Save…", systemImage: "square.and.arrow.down") { Saver.save(file: raw, content: content, links: links) }
            }
        }
        .padding(11)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 9))
    }

    private func detail(_ type: String) -> String {
        switch type {
        case "xlsx": "Excel workbook · \(max(0, Spreadsheet.parse(content).count - 1)) rows"
        case "docx", "doc": "Word document"
        default: "\(type.uppercased()) file"
        }
    }
}
