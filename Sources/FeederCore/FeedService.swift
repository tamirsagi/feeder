import Foundation

public enum SourceResult: Sendable {
    case items([FeedItem])
    case failure(String)
}

public struct FeedService: Sendable {
    public static let maxItemsPerSource = 30
    private let session: URLSession

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.timeoutIntervalForRequest = 15
            cfg.timeoutIntervalForResource = 30
            cfg.httpAdditionalHeaders = [
                "User-Agent": "Feeder/1.0",
                "Accept": "application/rss+xml, application/atom+xml, application/xml, text/xml;q=0.9, */*;q=0.5",
            ]
            self.session = URLSession(configuration: cfg)
        }
    }

    /// Fetches and parses one feed.
    public func fetchFeed(url: URL, sourceID: UUID) async throws -> ParsedFeed {
        let (data, response) = try await session.data(from: url)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw FeedParserError.invalid("HTTP \(http.statusCode)")
        }
        return try FeedParser.parse(data: data, sourceID: sourceID)
    }

    /// Fetches all given sources concurrently.
    public func fetchAll(_ sources: [FeedSource]) async -> [UUID: SourceResult] {
        await withTaskGroup(of: (UUID, SourceResult).self) { group in
            for s in sources {
                group.addTask {
                    do {
                        var items = try await fetchFeed(url: s.url, sourceID: s.id).items
                        items.sort { ($0.published ?? .distantPast) > ($1.published ?? .distantPast) }
                        return (s.id, .items(Array(items.prefix(Self.maxItemsPerSource))))
                    } catch {
                        return (s.id, .failure(Self.message(for: error)))
                    }
                }
            }
            var out: [UUID: SourceResult] = [:]
            for await (id, r) in group { out[id] = r }
            return out
        }
    }

    public static func message(for error: Error) -> String {
        if let e = error as? URLError {
            switch e.code {
            case .notConnectedToInternet: return "No internet connection"
            case .timedOut: return "Request timed out"
            default: return e.localizedDescription
            }
        }
        return error.localizedDescription
    }
}
