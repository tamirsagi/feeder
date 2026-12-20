import Foundation

public enum FeedParserError: Error, LocalizedError {
    case invalid(String)
    public var errorDescription: String? {
        switch self { case .invalid(let m): return m }
    }
}

/// Parses RSS 2.0 and Atom documents.
public enum FeedParser {
    public static let summaryLimit = 300

    public static func parse(data: Data, sourceID: UUID) throws -> ParsedFeed {
        let delegate = Delegate(sourceID: sourceID)
        let parser = XMLParser(data: normalizeEntities(data))
        parser.delegate = delegate
        parser.shouldProcessNamespaces = false
        let ok = parser.parse()
        if !delegate.sawFeedRoot {
            throw FeedParserError.invalid("Not an RSS or Atom feed")
        }
        if !ok && delegate.items.isEmpty {
            throw FeedParserError.invalid(parser.parserError?.localizedDescription ?? "Could not parse feed")
        }
        return ParsedFeed(title: delegate.feedTitle, items: delegate.items)
    }

    // MARK: Entities

    private static let htmlEntities: [String: UInt32] = [
        "nbsp": 160, "iexcl": 161, "cent": 162, "pound": 163, "curren": 164, "yen": 165, "sect": 167,
        "copy": 169, "laquo": 171, "reg": 174, "deg": 176, "plusmn": 177, "micro": 181, "para": 182,
        "middot": 183, "raquo": 187, "frac12": 189, "times": 215, "divide": 247,
        "ndash": 8211, "mdash": 8212, "lsquo": 8216, "rsquo": 8217, "sbquo": 8218, "ldquo": 8220,
        "rdquo": 8221, "bdquo": 8222, "dagger": 8224, "bull": 8226, "hellip": 8230, "prime": 8242,
        "euro": 8364, "trade": 8482, "larr": 8592, "rarr": 8594, "uarr": 8593, "darr": 8595,
        "ensp": 8194, "emsp": 8195, "thinsp": 8201, "zwnj": 8204, "zwj": 8205, "infin": 8734,
        "ne": 8800, "le": 8804, "ge": 8805, "eacute": 233, "egrave": 232, "agrave": 224,
        "aacute": 225, "uuml": 252, "ouml": 246, "auml": 228, "szlig": 223, "ccedil": 231,
        "ntilde": 241, "iacute": 237, "oacute": 243, "uacute": 250,
    ]

    /// XMLParser aborts on entities XML does not define (&nbsp; ...). Rewrites them as numeric
    /// references; unknown names are escaped so the document still parses.
    static func normalizeEntities(_ data: Data) -> Data {
        guard let text = String(data: data, encoding: .utf8), text.contains("&"),
              let re = try? NSRegularExpression(pattern: "&([A-Za-z][A-Za-z0-9]*);") else { return data }
        let ns = text as NSString
        var out = ""
        var last = 0
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let name = ns.substring(with: m.range(at: 1))
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            last = m.range.location + m.range.length
            if ["amp", "lt", "gt", "quot", "apos"].contains(name) {
                out += "&\(name);"
            } else if let cp = htmlEntities[name] {
                out += "&#\(cp);"
            } else {
                out += "&amp;\(name);"
            }
        }
        out += ns.substring(from: last)
        return Data(out.utf8)
    }

    // MARK: Text helpers

    public static func plainText(fromHTML html: String, limit: Int = summaryLimit) -> String {
        var s = html
        // Turn block boundaries into spaces so words do not glue together.
        s = s.replacingOccurrences(of: "<(br|/p|/li|/div|/h[1-6])[^>]*>", with: " ", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        s = decodeEntities(s)
        s = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.count > limit {
            let cut = s.prefix(limit)
            s = String(cut).trimmingCharacters(in: .whitespaces) + "…"
        }
        return s
    }

    static func decodeEntities(_ input: String) -> String {
        guard input.contains("&") else { return input }
        let named: [String: String] = [
            "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ",
            "mdash": "—", "ndash": "–", "hellip": "…", "rsquo": "’", "lsquo": "‘",
            "rdquo": "”", "ldquo": "“", "copy": "©", "middot": "·", "bull": "•",
        ]
        var out = ""
        var i = input.startIndex
        while i < input.endIndex {
            let ch = input[i]
            if ch == "&", let semi = input[i...].prefix(10).firstIndex(of: ";") {
                let name = String(input[input.index(after: i)..<semi])
                var rep: String?
                if name.hasPrefix("#x") || name.hasPrefix("#X") {
                    if let v = UInt32(name.dropFirst(2), radix: 16), let u = Unicode.Scalar(v) { rep = String(Character(u)) }
                } else if name.hasPrefix("#") {
                    if let v = UInt32(name.dropFirst(1)), let u = Unicode.Scalar(v) { rep = String(Character(u)) }
                } else {
                    rep = named[name]
                }
                if let rep {
                    out += rep
                    i = input.index(after: semi)
                    continue
                }
            }
            out.append(ch)
            i = input.index(after: i)
        }
        return out
    }

    // MARK: Dates

    public static func parseDate(_ raw: String) -> Date? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        s = s.replacingOccurrences(of: "\\s*\\([^)]*\\)$", with: "", options: .regularExpression)
        guard !s.isEmpty else { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        if let d = iso.date(from: s) { return d }
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: s) { return d }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        for fmt in [
            "EEE, dd MMM yyyy HH:mm:ss zzz", "EEE, dd MMM yyyy HH:mm:ss Z",
            "EEE, d MMM yyyy HH:mm:ss zzz", "EEE, d MMM yyyy HH:mm:ss Z",
            "EEE, dd MMM yyyy HH:mm zzz", "EEE, dd MMM yyyy HH:mm Z",
            "dd MMM yyyy HH:mm:ss zzz", "dd MMM yyyy HH:mm:ss Z",
            "EEE, dd MMM yy HH:mm:ss zzz", "yyyy-MM-dd'T'HH:mm:ssZ",
            "yyyy-MM-dd HH:mm:ss Z", "yyyy-MM-dd",
        ] {
            f.dateFormat = fmt
            if let d = f.date(from: s) { return d }
        }
        return nil
    }

    // MARK: Delegate

    private final class Delegate: NSObject, XMLParserDelegate {
        let sourceID: UUID
        var items: [FeedItem] = []
        var feedTitle: String?
        var sawFeedRoot = false

        private var inItem = false
        private var stack: [String] = []
        private var text = ""
        private var title = "", link = "", guid = "", date = "", summary = "", content = ""
        private var atomAltLink: String?
        private var itemDepth = 0
        private var seen = Set<String>()

        init(sourceID: UUID) { self.sourceID = sourceID }

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
            if name == "rss" || name == "feed" || name == "rdf:RDF" { sawFeedRoot = true }
            stack.append(name)
            text = ""
            if name == "item" || name == "entry" {
                inItem = true
                itemDepth = stack.count
                title = ""; link = ""; guid = ""; date = ""; summary = ""; content = ""
                atomAltLink = nil
            } else if name == "link", inItem, stack.count == itemDepth + 1, let href = attributes["href"] {
                let rel = attributes["rel"] ?? "alternate"
                if rel == "alternate" { atomAltLink = atomAltLink ?? href }
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            text += String(decoding: CDATABlock, as: UTF8.self)
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            defer { _ = stack.popLast(); text = "" }
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if inItem {
                if name == "item" || name == "entry" {
                    if stack.count == itemDepth { finishItem() }
                    return
                }
                // Only direct children of the item (ignores e.g. <source><title>).
                guard stack.count == itemDepth + 1 else { return }
                switch name {
                case "title": title = value
                case "link": if !value.isEmpty { link = value }
                case "guid", "id": guid = value
                case "pubDate", "published", "dc:date", "date": date = value
                case "updated": if date.isEmpty { date = value }
                case "description", "summary": summary = value
                case "content:encoded", "content": content = value
                default: break
                }
            } else if name == "title", feedTitle == nil, stack.count <= 3, !value.isEmpty {
                // Channel/feed-level title only (rss > channel > title, feed > title).
                feedTitle = value
            }
        }

        private func finishItem() {
            inItem = false
            let linkString = (atomAltLink ?? (link.isEmpty ? nil : link) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            var url = URL(string: linkString)
            if url == nil || linkString.isEmpty, guid.hasPrefix("http"), let g = URL(string: guid) { url = g }
            let plainTitle = FeedParser.plainText(fromHTML: title, limit: 500)
            let published = FeedParser.parseDate(date)
            var raw = !guid.isEmpty ? guid : (!linkString.isEmpty ? linkString : title)
            if raw.isEmpty { raw = "h\(FeedParser.stableHash("\(title)|\(date)|\(items.count)"))" }
            let id = "\(sourceID.uuidString)|\(raw)"
            guard seen.insert(id).inserted else { return }
            let rawSummary = summary.isEmpty ? content : summary
            items.append(FeedItem(
                id: id,
                title: plainTitle.isEmpty ? "(untitled)" : plainTitle,
                link: url,
                published: published,
                summary: FeedParser.plainText(fromHTML: rawSummary),
                sourceID: sourceID))
        }
    }

    static func stableHash(_ s: String) -> UInt64 {
        var h: UInt64 = 14695981039346656037
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return h
    }
}
