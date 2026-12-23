import Foundation

/// Tables as CSV or an Excel workbook
public enum Spreadsheet {
    public static func csv(_ rows: [[String]], separator: Character = ",") -> String {
        rows.map { row in
            row.map { cell in
                cell.contains { $0 == separator || $0 == "\"" || $0.isNewline } ? "\"" + cell.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : cell
            }.joined(separator: String(separator))
        }.joined(separator: "\r\n") + "\r\n"
    }

    /// Reads CSV, or TSV when the first line has tabs and no commas
    public static func parse(_ text: String) -> [[String]] {
        let source = Array(text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .trimmingPrefix("\u{FEFF}"))
        let first = source.prefix { $0 != "\n" }
        let separator: Character = first.contains("\t") && !first.contains(",") ? "\t" : ","
        var rows: [[String]] = [], row: [String] = [], cell = "", quoted = false, i = 0
        while i < source.count {
            let c = source[i]
            if quoted {
                if c != "\"" { cell.append(c) }
                else if i + 1 < source.count, source[i + 1] == "\"" { cell.append(c); i += 1 }
                else { quoted = false }
            } else if c == "\"" { quoted = true }
            else if c == separator { row.append(cell); cell = "" }
            else if c == "\n" { rows.append(row + [cell]); row = []; cell = "" }
            else { cell.append(c) }
            i += 1
        }
        if !cell.isEmpty || !row.isEmpty { rows.append(row + [cell]) }
        return rows
    }

    /// One sheet, its header row bold and frozen
    public static func xlsx(_ rows: [[String]]) -> Data {
        let sheet = rows.enumerated().map { y, row in
            let cells = row.enumerated().map { x, value in
                let at = "r=\"\(column(x))\(y + 1)\"" + (y == 0 ? " s=\"1\"" : "")
                // Numbers as numbers, but not identifiers: long ones, or ones with a leading zero
                if y > 0, value.count < 16, value.wholeMatch(of: /-?(0|[1-9]\d*)(\.\d+)?/) != nil { return "<c \(at)><v>\(value)</v></c>" }
                return "<c \(at) t=\"inlineStr\"><is><t xml:space=\"preserve\">\(value.escapedForXML)</t></is></c>"
            }
            return "<row r=\"\(y + 1)\">\(cells.joined())</row>"
        }.joined()
        let columns = (0..<max(1, rows.map(\.count).max() ?? 1)).map { x in
            let longest = rows.map { $0.indices.contains(x) ? $0[x].count : 0 }.max() ?? 0
            return "<col min=\"\(x + 1)\" max=\"\(x + 1)\" width=\"\(min(60, max(8, longest + 2)))\" customWidth=\"1\"/>"
        }.joined()
        let xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
        let ns = "http://schemas.openxmlformats.org/"
        let types = "application/vnd.openxmlformats-officedocument.spreadsheetml"
        return zip([
            ("[Content_Types].xml", xml + "<Types xmlns=\"\(ns)package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"\(types).sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"\(types).worksheet+xml\"/><Override PartName=\"/xl/styles.xml\" ContentType=\"\(types).styles+xml\"/></Types>"),
            ("_rels/.rels", xml + "<Relationships xmlns=\"\(ns)package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"\(ns)officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"),
            ("xl/workbook.xml", xml + "<workbook xmlns=\"\(ns)spreadsheetml/2006/main\" xmlns:r=\"\(ns)officeDocument/2006/relationships\"><sheets><sheet name=\"Results\" sheetId=\"1\" r:id=\"rId1\"/></sheets></workbook>"),
            ("xl/_rels/workbook.xml.rels", xml + "<Relationships xmlns=\"\(ns)package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"\(ns)officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/><Relationship Id=\"rId2\" Type=\"\(ns)officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/></Relationships>"),
            ("xl/styles.xml", xml + "<styleSheet xmlns=\"\(ns)spreadsheetml/2006/main\"><fonts count=\"2\"><font><sz val=\"11\"/><name val=\"Calibri\"/></font><font><b/><sz val=\"11\"/><name val=\"Calibri\"/></font></fonts><fills count=\"2\"><fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"gray125\"/></fill></fills><borders count=\"1\"><border><left/><right/><top/><bottom/><diagonal/></border></borders><cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs><cellXfs count=\"2\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\"/><xf numFmtId=\"0\" fontId=\"1\" fillId=\"0\" borderId=\"0\" xfId=\"0\" applyFont=\"1\"/></cellXfs><cellStyles count=\"1\"><cellStyle name=\"Normal\" xfId=\"0\" builtinId=\"0\"/></cellStyles></styleSheet>"),
            ("xl/worksheets/sheet1.xml", xml + "<worksheet xmlns=\"\(ns)spreadsheetml/2006/main\"><sheetViews><sheetView workbookViewId=\"0\"><pane ySplit=\"1\" topLeftCell=\"A2\" activePane=\"bottomLeft\" state=\"frozen\"/></sheetView></sheetViews><cols>\(columns)</cols><sheetData>\(sheet)</sheetData></worksheet>"),
        ])
    }

    static func column(_ index: Int) -> String {
        var name = "", n = index + 1
        while n > 0 {
            name = String(UnicodeScalar(UInt8(65 + (n - 1) % 26))) + name
            n = (n - 1) / 26
        }
        return name
    }

    private static let crcTable: [UInt32] = (0..<256).map { n in
        (0..<8).reduce(UInt32(n)) { c, _ in c & 1 == 1 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
    }

    /// A zip archive without compression, which is all a workbook needs
    private static func zip(_ files: [(path: String, text: String)]) -> Data {
        func bytes(_ fields: [(value: Int, size: Int)]) -> Data {
            Data(fields.flatMap { field in (0..<field.size).map { UInt8(truncatingIfNeeded: field.value >> (8 * $0)) } })
        }
        var body = Data(), central = Data()
        for file in files {
            let name = Data(file.path.utf8), data = Data(file.text.utf8)
            let crc = Int(~data.reduce(UInt32.max) { crcTable[Int(($0 ^ UInt32($1)) & 0xFF)] ^ ($0 >> 8) })
            // version, flags, method, time, date (1 January 1980), checksum, sizes, name and extra lengths
            let common = [(20, 2), (0, 2), (0, 2), (0, 2), (0x21, 2), (crc, 4), (data.count, 4), (data.count, 4), (name.count, 2), (0, 2)]
            let offset = body.count
            body += bytes([(0x0403_4B50, 4)] + common) + name + data
            central += bytes([(0x0201_4B50, 4), (20, 2)] + common + [(0, 2), (0, 2), (0, 2), (0, 4), (offset, 4)]) + name
        }
        let end = bytes([(0x0605_4B50, 4), (0, 2), (0, 2), (files.count, 2), (files.count, 2), (central.count, 4), (body.count, 4), (0, 2)])
        return body + central + end
    }
}
