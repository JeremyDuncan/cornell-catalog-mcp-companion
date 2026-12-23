import AppKit
import CatalogCore
import UniformTypeIdentifiers
import WebKit

enum ConversationFormat: String, CaseIterable, Identifiable {
    case pdf, docx, html, md

    var id: String { rawValue }
    var label: String {
        switch self {
        case .pdf: "PDF"
        case .docx: "Word (.docx)"
        case .html: "Web Page (.html)"
        case .md: "Markdown (.md)"
        }
    }
}

/// Saves files where the user chooses
@MainActor
enum Saver {
    private static var day: String { Date().formatted(.iso8601.year().month().day()) }

    static func save(_ conversation: Conversation?, as format: ConversationFormat, links: LinkPolicy) {
        guard let conversation, let file = choose("ask-the-catalog-\(day).\(format.rawValue)") else { return }
        if format == .md {
            write(Data(Export.markdown(conversation).utf8), to: file)
        } else {
            write(page: Export.html(conversation, links: links), type: format.rawValue, to: file)
        }
    }

    static func save(rows: [[String]], name: String, type: String) {
        guard let file = choose("\(name)-\(day).\(type)") else { return }
        write(type == "xlsx" ? Spreadsheet.xlsx(rows) : withBOM(Spreadsheet.csv(rows)), to: file)
    }

    static func save(data: Data, name: String) {
        guard let file = choose(name) else { return }
        write(data, to: file)
    }

    /// The tables in an answer
    static func saveTables(_ markdown: String, type: String, links: LinkPolicy) {
        guard let file = choose("catalog-results-\(day).\(type)") else { return }
        let rows = Export.sheet(markdown, links: links)
        write(type == "xlsx" ? Spreadsheet.xlsx(rows) : withBOM(Spreadsheet.csv(rows)), to: file)
    }

    /// A file the agent wrote into its answer
    static func save(file raw: String, content: String, links: LinkPolicy) {
        let (name, type) = Export.fileName(raw)
        guard let file = choose(name) else { return }
        switch type {
        case "xlsx": write(Spreadsheet.xlsx(Spreadsheet.parse(content)), to: file)
        case "pdf", "doc", "docx":
            write(page: Export.page(title: (name as NSString).deletingPathExtension, markdown: content, links: links), type: type, to: file)
        case "csv", "tsv": write(withBOM(content), to: file)
        default: write(Data(content.utf8), to: file)
        }
    }

    /// The byte order mark tells Excel the file is UTF-8
    private static func withBOM(_ text: String) -> Data { Data(("\u{FEFF}" + text).utf8) }

    private static func choose(_ name: String) -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.canCreateDirectories = true
        if let type = UTType(filenameExtension: (name as NSString).pathExtension) { panel.allowedContentTypes = [type] }
        return panel.runModal() == .OK ? panel.url : nil
    }

    private static func write(_ data: Data, to file: URL) {
        do { try data.write(to: file, options: .atomic) } catch { NSAlert(error: error).runModal() }
    }

    static func write(page html: String, type: String, to file: URL) {
        switch type {
        case "pdf":
            PDFWriter.write(html, to: file)
        case "doc", "docx":
            do {
                // Word has no Apple system font: without this it would fall back to Times
                let page = html.replacingOccurrences(of: "-apple-system,\"Segoe UI\",Helvetica,", with: "")
                let text = try NSAttributedString(data: Data(page.utf8), options: [
                    .documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue,
                ], documentAttributes: nil)
                let format: NSAttributedString.DocumentType = type == "doc" ? .docFormat : .officeOpenXML
                write(try text.data(from: NSRange(location: 0, length: text.length), documentAttributes: [.documentType: format]), to: file)
            } catch {
                NSAlert(error: error).runModal()
            }
        default:
            write(Data(html.utf8), to: file)
        }
    }
}

/// Prints a web page, or saves it as a PDF file with real page breaks
@MainActor
final class PDFWriter: NSObject, WKNavigationDelegate {
    private static var active: Set<PDFWriter> = []
    private let web: WKWebView
    private let window: NSWindow
    private let file: URL?

    /// Shows the print panel for a page
    static func print(_ html: String) { start(html, nil) }
    static func write(_ html: String, to file: URL) { start(html, file) }

    private static func start(_ html: String, _ file: URL?) {
        let writer = PDFWriter(file)
        active.insert(writer)
        writer.web.loadHTMLString(html, baseURL: nil)
    }

    private init(_ file: URL?) {
        self.file = file
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let frame = NSRect(x: 0, y: 0, width: 612, height: 792)
        web = WKWebView(frame: frame, configuration: configuration)
        // Printing a web view needs a window, which is never shown
        window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        super.init()
        window.contentView = web
        web.navigationDelegate = self
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        let info = file.map { NSPrintInfo(dictionary: [.jobDisposition: NSPrintInfo.JobDisposition.save, .jobSavingURL: $0]) } ?? NSPrintInfo()
        info.topMargin = 54; info.bottomMargin = 54; info.leftMargin = 54; info.rightMargin = 54
        info.horizontalPagination = .fit
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        let print = webView.printOperation(with: info)
        print.showsPrintPanel = file == nil
        print.showsProgressPanel = false
        print.view?.frame = webView.bounds
        // The print panel belongs on the window the user sees
        let host = file == nil ? NSApp.mainWindow ?? window : window
        print.runModal(for: host, delegate: self, didRun: #selector(printed(_:success:context:)), contextInfo: nil)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        NSAlert(error: error).runModal()
        Self.active.remove(self)
    }

    @objc private func printed(_ operation: NSPrintOperation, success: Bool, context: UnsafeMutableRawPointer?) {
        DispatchQueue.main.async { [self] in
            if !success, file != nil { // otherwise the user pressed Cancel
                let alert = NSAlert()
                alert.messageText = "The PDF couldn’t be saved."
                alert.runModal()
            }
            window.close()
            Self.active.remove(self)
        }
    }
}
