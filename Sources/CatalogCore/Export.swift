import Foundation

/// What the app can save: a whole conversation, the tables in an answer, and files the agent wrote
public enum Export {
    /// A file the agent named, made safe: no folders, and a type the app knows (else .txt)
    public static func fileName(_ raw: String) -> (name: String, type: String) {
        let known = ["csv", "tsv", "txt", "md", "json", "ris", "bib", "xlsx", "doc", "docx", "pdf"]
        var name = raw.components(separatedBy: CharacterSet(charactersIn: "/\\:")).last ?? ""
        name = name.replacing(/[^\p{L}\p{N}_.\-() ]+/, with: "-").trimmingCharacters(in: .whitespaces)
        while name.hasPrefix(".") { name.removeFirst() }
        name = String(name.prefix(100))
        if name.isEmpty { name = "download" }
        let type = (name as NSString).pathExtension.lowercased()
        return known.contains(type) ? (name, type) : (name + ".txt", "txt")
    }

    /// Each table in an answer as rows of plain text, header first. A table with links gains a "Link"
    /// column, so the records stay one click away.
    public static func tables(_ markdown: String, links: LinkPolicy) -> [[[String]]] {
        MarkdownBlock.parse(markdown).compactMap { block in
            guard case .table(let header, let rows) = block else { return nil }
            let head = header.map { InlineMarkdown.plain($0, links: links).text }
            let body = rows.map { $0.map { InlineMarkdown.plain($0, links: links) } }
            guard body.contains(where: { $0.contains { !$0.links.isEmpty } }) else { return [head] + body.map { $0.map(\.text) } }
            return [head + ["Link"]] + body.map { $0.map(\.text) + [$0.flatMap(\.links).joined(separator: " ")] }
        }
    }

    /// All of an answer's tables on one sheet, a blank row between them
    public static func sheet(_ markdown: String, links: LinkPolicy) -> [[String]] {
        Array(tables(markdown, links: links).joined(separator: [[]]))
    }

    public static func markdown(_ conversation: Conversation, date: Date = Date()) -> String {
        var out = ["# Ask the Cornell Catalog: \(conversation.title)", "",
                   "_Cornell University Library catalog · \(date.formatted(date: .long, time: .shortened))_", ""]
        for message in conversation.messages {
            switch message.role {
            case .user: out += ["## " + message.text.replacing(/\n+/, with: " "), ""]
            case .divider: out += ["---", "", "_\(message.text)_", ""]
            case .assistant:
                out += ["_\(message.byline)_", "", message.text, ""]
                if let error = message.error { out += ["> Error: \(error)", ""] }
            }
        }
        return out.joined(separator: "\n")
    }

    public static func html(_ conversation: Conversation, links: LinkPolicy, date: Date = Date()) -> String {
        var body = "<h1>Ask the Cornell Catalog</h1><p class=\"meta\">Cornell University Library catalog · \(date.formatted(date: .long, time: .shortened).escapedForXML)</p>"
        for message in conversation.messages {
            switch message.role {
            case .user: body += "<p class=\"q\">\(message.text.escapedForXML.replacingOccurrences(of: "\n", with: "<br>"))</p>"
            case .divider: body += "<hr><p class=\"meta\">\(message.text.escapedForXML)</p>"
            case .assistant:
                body += "<p class=\"by\">\(message.byline.escapedForXML)</p>" + html(message.text, links: links)
                if let error = message.error { body += "<p><em>Error: \(error.escapedForXML)</em></p>" }
            }
        }
        return page(title: "Ask the Cornell Catalog: \(conversation.title)", body: body)
    }

    /// A standalone page from Markdown, for PDF and Word files
    public static func page(title: String, markdown: String, links: LinkPolicy) -> String {
        page(title: title, body: html(markdown, links: links))
    }

    private static func html(_ markdown: String, links: LinkPolicy) -> String {
        func inline(_ text: String) -> String { InlineMarkdown.html(text, links: links) }
        return MarkdownBlock.parse(markdown).map { block in
            switch block {
            case .heading(let level, let text): return "<h\(min(level + 1, 6))>\(inline(text))</h\(min(level + 1, 6))>"
            case .paragraph(let text): return "<p>\(inline(text))</p>"
            case .code(let text): return "<pre>\(text.escapedForXML)</pre>"
            case .file(let name, let content, _): return "<p><strong>\(name.escapedForXML)</strong></p><pre>\(content.escapedForXML)</pre>"
            case .rule: return "<hr>"
            case .table(let header, let rows):
                let head = "<tr>" + header.map { "<th>\(inline($0))</th>" }.joined() + "</tr>"
                return "<table><thead>\(head)</thead><tbody>" + rows.map { "<tr>" + $0.map { "<td>\(inline($0))</td>" }.joined() + "</tr>" }.joined() + "</tbody></table>"
            case .list(let items):
                return "<div class=\"list\">" + items.map {
                    "<p class=\"item\(($0.nested ? " nested" : ""))\">\($0.marker) \(inline($0.text))</p>"
                }.joined() + "</div>"
            }
        }.joined(separator: "\n")
    }

    private static func page(title: String, body: String) -> String {
        """
        <!doctype html><html lang="en"><head><meta charset="utf-8"><title>\(title.escapedForXML)</title><style>
        body{font:15px/1.5 -apple-system,"Segoe UI",Helvetica,Arial,sans-serif;color:#222;max-width:780px;margin:2rem auto;padding:0 1rem}
        h1{font-size:1.5rem;color:#b31b1b;margin-bottom:.25rem}h2,h3,h4,h5,h6{font-size:1.05rem;margin:1rem 0 .35rem}
        .meta,.by{color:#666;font-size:.85rem}.q{background:#f3f3f3;border-radius:.5rem;padding:.6rem .9rem;margin:1.25rem 0 .75rem;font-weight:600}
        .item{margin:.2rem 0 .2rem 1.2rem;text-indent:-1rem}.nested{margin-left:2.4rem}
        table{border-collapse:collapse;width:100%;font-size:.85rem;margin:.5rem 0}th,td{border:1px solid #ccc;padding:.25rem .4rem;text-align:left;vertical-align:top}
        th{background:#f3f3f3}pre{background:#f6f6f6;padding:.5rem;white-space:pre-wrap}a{color:#0b5cad}tr,.q{break-inside:avoid}
        @media print{body{margin:0;max-width:none;padding:0;font-size:11pt}a{text-decoration:none}}
        </style></head><body>\(body)</body></html>
        """
    }
}
