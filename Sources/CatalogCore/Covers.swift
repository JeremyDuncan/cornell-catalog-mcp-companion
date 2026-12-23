import Foundation

/// Cover pictures from Google Books, found by OCLC number as the catalog's own pages do, or by ISBN.
/// Google gets those numbers and nothing else.
public enum Covers {
    /// How many records the catalog's site is asked about at once
    public static let batch = 12

    /// A picture for each record that has one
    public static func find(_ ids: [String], at endpoint: CatalogEndpoint) async throws -> [String: Data] {
        let (found, _) = try await session.data(from: lookup(ids, site: endpoint.site))
        let keys = keys(in: found)
        guard !keys.isEmpty else { return [:] }
        var google = URLComponents(string: "https://books.google.com/books")!
        google.queryItems = [URLQueryItem(name: "jscmd", value: "viewapi"), URLQueryItem(name: "bibkeys", value: keys.values.flatMap { $0 }.joined(separator: ","))]
        let (listed, _) = try await session.data(from: google.url!)
        let addresses = addresses(in: listed)

        return await withTaskGroup(of: (String, Data?).self) { group in
            for (id, keys) in keys {
                let urls = keys.compactMap { addresses[$0] }.reduce(into: [URL]()) { if !$0.contains($1) { $0.append($1) } }
                group.addTask {
                    for url in urls.prefix(2) {
                        if let (data, response) = try? await session.data(from: url), isCover(data, type: response.mimeType) { return (id, data) }
                    }
                    return (id, nil)
                }
            }
            return await group.reduce(into: [:]) { $0[$1.0] = $1.1 }
        }
    }

    // Nothing is kept between launches, cookies included
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.timeoutIntervalForRequest = 20
        return URLSession(configuration: configuration)
    }()

    /// The site's advanced search for any of these records. The MCP server gives these numbers one record at a time.
    static func lookup(_ ids: [String], site: URL) -> URL {
        var parts = URLComponents(url: site.appending(path: "catalog.json"), resolvingAgainstBaseURL: false)!
        parts.queryItems = [URLQueryItem(name: "search_field", value: "advanced"), URLQueryItem(name: "per_page", value: "\(ids.count)")]
            + ids.enumerated().flatMap { i, id in
                [URLQueryItem(name: "q_row[]", value: id), URLQueryItem(name: "op_row[]", value: "OR"), URLQueryItem(name: "search_field_row[]", value: "id")]
                    + (i > 0 ? [URLQueryItem(name: "boolean_row[\(i)]", value: "OR")] : [])
            }
        return parts.url!
    }

    static func keys(in data: Data) -> [String: [String]] {
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let documents = (json?["response"] as? [String: Any])?["document"] as? [[String: Any]] ?? []
        return documents.reduce(into: [:]) { found, document in
            guard let id = document["id"] as? String else { return }
            func numbers(_ field: String) -> [String] {
                (document[field] as? [String] ?? []).filter { $0.wholeMatch(of: /[0-9]+[Xx]?/) != nil }
            }
            let keys = numbers("oclc_id_display").prefix(1).map { "OCLC:" + $0 } + numbers("isbn_t").prefix(2).map { "ISBN:" + $0 }
            if !keys.isEmpty { found[id] = keys }
        }
    }

    /// Google answers with a script that sets one variable
    static func addresses(in data: Data) -> [String: URL] {
        let text = String(decoding: data, as: UTF8.self)
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end,
              let json = try? JSONSerialization.jsonObject(with: Data(text[start...end].utf8)) as? [String: [String: Any]] else { return [:] }
        return json.compactMapValues { book in
            guard let address = book["thumbnail_url"] as? String, var parts = URLComponents(string: address),
                  parts.scheme == "https", parts.host == "books.google.com" else { return nil }
            // A larger one, without the drawn page curl
            parts.queryItems = parts.queryItems?.filter { $0.name != "edge" }.map { $0.name == "zoom" ? URLQueryItem(name: "zoom", value: "1") : $0 }
            return parts.url
        }
    }

    /// Older books have a scan of a plain binding or a title page, which has little in it, and so few bytes.
    /// "Image not available" is a PNG.
    static func isCover(_ data: Data, type: String?) -> Bool { type == "image/jpeg" && data.count >= 5_000 }
}
