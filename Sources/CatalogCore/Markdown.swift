import Foundation

/// The Markdown agents write, as blocks to draw or export: paragraphs, headings, lists, tables, code,
/// and files to download (a fenced block named ```file:reading-list.csv).
public enum MarkdownBlock: Equatable, Sendable {
    public struct Item: Equatable, Sendable {
        public var marker: String   // "•", or "3." in a numbered list
        public var nested: Bool
        public var text: String
    }

    case heading(level: Int, String)
    case paragraph(String)
    case list([Item])
    case table(header: [String], rows: [[String]])
    case code(String)
    case file(name: String, content: String, complete: Bool)
    case rule

    public static func parse(_ text: String) -> [MarkdownBlock] {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var blocks: [MarkdownBlock] = []
        var i = 0
        while i < lines.count {
            let line = lines[i]
            if let fence = line.firstMatch(of: /^\s*(`{3,})\s*(.*)$/) {
                let info = String(fence.2)
                var body: [String] = []
                i += 1
                while i < lines.count, !isFence(lines[i], atLeast: fence.1.count) {
                    body.append(lines[i])
                    i += 1
                }
                let complete = i < lines.count
                i += 1
                if let name = info.firstMatch(of: /(?i)^file[:=]\s*(.+?)\s*$/) {
                    blocks.append(.file(name: String(name.1), content: body.joined(separator: "\n"), complete: complete))
                } else {
                    blocks.append(.code(body.joined(separator: "\n")))
                }
            } else if let heading = line.firstMatch(of: /^(#{1,6})\s+(.*)$/) {
                blocks.append(.heading(level: heading.1.count, String(heading.2)))
                i += 1
            } else if line.wholeMatch(of: /\s*(-{3,}|\*{3,}|_{3,})\s*/) != nil {
                blocks.append(.rule)
                i += 1
            } else if isTableStart(lines, i) {
                let header = cells(line)
                var rows: [[String]] = []
                i += 2
                while i < lines.count, isRow(lines[i]) {
                    // Every row as wide as the header, whatever the agent wrote
                    let row = cells(lines[i])
                    rows.append((0..<header.count).map { row.indices.contains($0) ? row[$0] : "" })
                    i += 1
                }
                blocks.append(.table(header: header, rows: rows))
            } else if line.firstMatch(of: listItem) != nil {
                var items: [Item] = []
                while i < lines.count {
                    if let item = lines[i].firstMatch(of: listItem) {
                        let marker = String(item.2)
                        items.append(Item(marker: marker.first?.isNumber == true ? marker.replacingOccurrences(of: ")", with: ".") : "•",
                                          nested: item.1.count >= 2, text: String(item.3)))
                    } else if !items.isEmpty, lines[i].firstMatch(of: /^\s{2,}\S/) != nil {
                        items[items.count - 1].text += " " + lines[i].trimmingCharacters(in: .whitespaces)
                    } else if lines[i].trimmingCharacters(in: .whitespaces).isEmpty, i + 1 < lines.count,
                              lines[i + 1].firstMatch(of: listItem) != nil {
                        // a blank line between items
                    } else {
                        break
                    }
                    i += 1
                }
                blocks.append(.list(items))
            } else if line.trimmingCharacters(in: .whitespaces).isEmpty {
                i += 1
            } else {
                var paragraph = [line]
                i += 1
                while i < lines.count, !startsBlock(lines, i) {
                    paragraph.append(lines[i])
                    i += 1
                }
                blocks.append(.paragraph(paragraph.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")))
            }
        }
        return blocks
    }

    private nonisolated(unsafe) static let listItem = /^(\s*)([-*•]|\d+[.)])\s+(.*)$/

    private static func isFence(_ line: String, atLeast count: Int) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.count >= count && trimmed.allSatisfy { $0 == "`" }
    }

    private static func isRow(_ line: String) -> Bool { line.wholeMatch(of: /\s*\|.*\|\s*/) != nil }

    private static func isTableStart(_ lines: [String], _ i: Int) -> Bool {
        isRow(lines[i]) && i + 1 < lines.count && lines[i + 1].wholeMatch(of: /\s*\|?[\s:\-]*-[\s:\-]*\|[\s:|\-]*/) != nil
    }

    private static func startsBlock(_ lines: [String], _ i: Int) -> Bool {
        let line = lines[i]
        return line.trimmingCharacters(in: .whitespaces).isEmpty || line.firstMatch(of: /^(\s*```|#{1,6}\s)/) != nil
            || line.firstMatch(of: listItem) != nil || isTableStart(lines, i)
    }

    static func cells(_ line: String) -> [String] {
        var row = line.trimmingCharacters(in: .whitespaces)
        if row.hasPrefix("|") { row.removeFirst() }
        if row.hasSuffix("|"), !row.hasSuffix("\\|") { row.removeLast() }
        return row.replacingOccurrences(of: "\\|", with: "\u{1}").components(separatedBy: "|")
            .map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\u{1}", with: "|") }
    }
}

/// Bold, italics, code and links inside a block
public enum InlineMarkdown {
    public static func attributed(_ text: String, links: LinkPolicy) -> AttributedString {
        // Bare web addresses become links too
        let source = text.replacing(/(^|[\s(])(https?:\/\/[^\s<>()\[\]]*[^\s<>()\[\].,;:!?'"*_`])/) { "\($0.1)<\($0.2)>" }
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace,
                                                              failurePolicy: .returnPartiallyParsedIfPossible)
        guard var result = try? AttributedString(markdown: source, options: options) else { return AttributedString(text) }
        for run in result.runs {
            result[run.range].imageURL = nil // an answer can't make the app load anything
            if let link = run.link { result[run.range].link = links.resolve(link.relativeString) }
        }
        return result
    }

    /// The text alone, and the links it had
    static func plain(_ text: String, links: LinkPolicy) -> (text: String, links: [String]) {
        let value = attributed(text, links: links)
        var found: [String] = []
        for run in value.runs {
            if let link = run.link?.absoluteString, found.last != link { found.append(link) }
        }
        return (String(value.characters), found)
    }

    static func html(_ text: String, links: LinkPolicy) -> String {
        let value = attributed(text, links: links)
        return value.runs.map { run in
            var html = String(value[run.range].characters).escapedForXML
            let intent = run.inlinePresentationIntent ?? []
            if intent.contains(.code) { html = "<code>\(html)</code>" }
            if intent.contains(.stronglyEmphasized) { html = "<strong>\(html)</strong>" }
            if intent.contains(.emphasized) { html = "<em>\(html)</em>" }
            if let link = run.link { html = "<a href=\"\(link.absoluteString.escapedForXML)\">\(html)</a>" }
            return html
        }.joined()
    }
}

extension String {
    var escapedForXML: String {
        var result = ""
        for scalar in unicodeScalars {
            switch scalar {
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            case "\"": result += "&quot;"
            case "\t", "\n", "\r": result.unicodeScalars.append(scalar)
            default: if scalar.value >= 0x20, scalar.value != 0xFFFE, scalar.value != 0xFFFF { result.unicodeScalars.append(scalar) }
            }
        }
        return result
    }
}
