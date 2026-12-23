import CatalogCore
import SwiftUI

/// Ready-made questions by use case, with a search across all of them
struct PromptsView: View {
    var own: [PromptSet] = []
    let pick: (String) -> Void
    @State private var section = PromptSection.all[0].id
    @State private var query = ""

    private var sections: [PromptSection] {
        PromptSection.all + own.filter { !$0.usable.isEmpty }.map { PromptSection(id: $0.id.uuidString, title: $0.name, symbol: "person", prompts: $0.usable) }
    }

    private var hits: [(prompt: String, from: String?)] {
        let q = query.trimmingCharacters(in: .whitespaces)
        if q.isEmpty { return sections.first { $0.id == section }?.prompts.map { ($0, nil) } ?? [] }
        return sections.flatMap { section in
            section.prompts.filter { $0.localizedCaseInsensitiveContains(q) || section.title.localizedCaseInsensitiveContains(q) }
                .map { ($0, section.title) }
        }
    }

    var body: some View {
        VStack(spacing: 10) {
            TextField("Search \(sections.map(\.prompts.count).reduce(0, +)) prompts", text: $query)
                .textFieldStyle(.roundedBorder)
            HStack(alignment: .top, spacing: 10) {
                if query.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(sections) { item in
                            Button { section = item.id } label: {
                                Label(item.title, systemImage: item.symbol)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 8).padding(.vertical, 5)
                                    .background(section == item.id ? Color.cornellRed.opacity(0.14) : .clear, in: .rect(cornerRadius: 6))
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .frame(width: 170)
                    Divider()
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(hits.enumerated()), id: \.offset) { _, hit in PromptRow(prompt: hit.prompt, from: hit.from) { pick(hit.prompt) } }
                        if hits.isEmpty { Text("No prompts match.").foregroundStyle(.secondary).padding(8) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(12)
        .frame(width: 560, height: 360)
    }
}

private struct PromptRow: View {
    let prompt: String
    let from: String?
    let action: () -> Void
    @State private var isHovered = false

    private var text: AttributedString {
        var text = AttributedString(prompt)
        for match in prompt.matches(of: /\[[^\]]+\]/) {
            if let range = Range(match.range, in: text) { text[range].backgroundColor = .yellow.opacity(0.35) }
        }
        return text
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 1) {
                if let from { Text(from).font(.caption).foregroundStyle(.secondary) }
                Text(text).multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
            .background(isHovered ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 6))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(prompt.contains("[") ? "Fill in the highlighted part, then ask" : "Ask this")
    }
}
