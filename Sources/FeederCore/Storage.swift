import Foundation

public enum AppPaths {
    public static var supportDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Feeder", isDirectory: true)
    }
}

/// Persists the list of feed sources as JSON.
public final class SourceStore {
    public let fileURL: URL
    public private(set) var sources: [FeedSource]

    public static let currentDefaultsVersion = 4

    private static func def(_ name: String, _ url: String, _ provider: String, _ category: String, _ color: Int) -> FeedSource {
        FeedSource(name: name, url: URL(string: url)!, colorHex: FeedPalette.colors[color], category: category, provider: provider)
    }

    static let apacheFlinkURL = "https://github.com/apache/flink/releases.atom"

    public static let defaults: [FeedSource] = [
        def("Claude Code Releases", "https://github.com/anthropics/claude-code/releases.atom", "Claude", "Releases", 1),
        def("Claude Status", "https://status.claude.com/history.rss", "Claude", "Status", 3),
        def("Claude Blog", "https://claude.com/blog/rss.xml", "Claude", "News", 0),
        def("Kubernetes Releases", "https://github.com/kubernetes/kubernetes/releases.atom", "Kubernetes", "Releases", 2),
        def("Kubernetes CVEs", "https://kubernetes.io/docs/reference/issues-security/official-cve-feed/feed.xml", "Kubernetes", "Security", 7),
        def("Argo CD", "https://github.com/argoproj/argo-cd/releases.atom", "Argo CD", "Releases", 5),
        def("Apache Flink", apacheFlinkURL, "Flink", "Releases", 10),
        def("flink-kubernetes-operator", "https://github.com/apache/flink-kubernetes-operator/releases.atom", "Flink", "Releases", 4),
        def("GitHub Status", "https://www.githubstatus.com/history.rss", "GitHub", "Status", 6),
        def("AWS What's New", "https://aws.amazon.com/about-aws/whats-new/recent/feed/", "AWS", "News", 8),
        def("AWS Containers Blog", "https://aws.amazon.com/blogs/containers/feed/", "AWS", "News", 9),
    ]

    private struct FileFormat: Codable {
        var defaultsVersion: Int
        var sources: [FeedSource]
    }

    private static func key(_ url: URL) -> String {
        var s = url.absoluteString.lowercased()
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    /// Upgrades sources saved by an older defaults version. Idempotent.
    public static func migrate(_ existing: [FeedSource], fromVersion v: Int) -> [FeedSource] {
        guard v < currentDefaultsVersion else { return existing }
        var out = existing
        let byURL = Dictionary(defaults.map { (key($0.url), $0) }, uniquingKeysWith: { a, _ in a })
        if v < 2 {
            for i in out.indices where out[i].category.trimmingCharacters(in: .whitespaces).isEmpty {
                out[i].category = byURL[key(out[i].url)]?.category ?? FeedCategory.other
            }
            var have = Set(out.map { key($0.url) })
            for d in defaults where !have.contains(key(d.url)) {
                var n = d
                if out.contains(where: { $0.colorHex.caseInsensitiveCompare(d.colorHex) == .orderedSame }) {
                    n.colorHex = FeedPalette.next(used: out.map(\.colorHex))
                }
                out.append(n)
                have.insert(key(d.url))
            }
        }
        // v3: providers
        for i in out.indices where out[i].provider.trimmingCharacters(in: .whitespaces).isEmpty {
            out[i].provider = byURL[key(out[i].url)]?.provider ?? FeedProvider.derive(from: out[i].url)
        }
        // v4: split Flink into Apache Flink + flink-kubernetes-operator, for users who already follow Flink.
        if v < 4 {
            let opKey = "https://github.com/apache/flink-kubernetes-operator/releases.atom"
            if let op = out.firstIndex(where: { key($0.url) == opKey }) {
                if out[op].name == "Flink K8s Operator" { out[op].name = "flink-kubernetes-operator" }
                let flinkKey = key(URL(string: apacheFlinkURL)!)
                if !out.contains(where: { key($0.url) == flinkKey }), var n = byURL[flinkKey] {
                    n.provider = out[op].provider
                    if out.contains(where: { $0.colorHex.caseInsensitiveCompare(n.colorHex) == .orderedSame }) {
                        n.colorHex = FeedPalette.next(used: out.map(\.colorHex))
                    }
                    out.insert(n, at: op)
                }
            }
        }
        return out
    }

    public init(directory: URL = AppPaths.supportDirectory) {
        fileURL = directory.appendingPathComponent("sources.json")
        let fm = FileManager.default
        if let data = try? Data(contentsOf: fileURL) {
            let dec = JSONDecoder()
            var loaded: (Int, [FeedSource])?
            if let f = try? dec.decode(FileFormat.self, from: data) {
                loaded = (f.defaultsVersion, f.sources)
            } else if let arr = try? dec.decode([FeedSource].self, from: data) {
                loaded = (1, arr)   // legacy plain array
            }
            if let (v, list) = loaded {
                sources = Self.migrate(list, fromVersion: v)
                if v < Self.currentDefaultsVersion {
                    let pre = directory.appendingPathComponent("sources.json.pre-v\(Self.currentDefaultsVersion)")
                    if !fm.fileExists(atPath: pre.path) { try? data.write(to: pre) }
                    save()
                }
                return
            }
            // Unreadable file: keep a copy instead of silently overwriting the user's feeds.
            let bak = fileURL.appendingPathExtension("bak")
            try? fm.removeItem(at: bak)
            try? fm.moveItem(at: fileURL, to: bak)
        }
        sources = Self.defaults
        save()
    }

    public func save() {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            try enc.encode(FileFormat(defaultsVersion: Self.currentDefaultsVersion, sources: sources)).write(to: fileURL, options: .atomic)
        } catch {
            NSLog("Feeder: could not save sources: \(error)")
        }
    }

    public func replaceAll(_ new: [FeedSource]) { sources = new; save() }

    @discardableResult
    public func add(name: String, url: URL, category: String = "News", provider: String = "") -> FeedSource {
        let s = FeedSource(name: name, url: url, colorHex: FeedPalette.next(used: sources.map(\.colorHex)),
                           category: FeedCategory.normalize(category), provider: provider.isEmpty ? FeedProvider.derive(from: url) : provider)
        sources.append(s)
        save()
        return s
    }

    public func remove(id: UUID) { sources.removeAll { $0.id == id }; save() }

    public func update(_ source: FeedSource) {
        guard let i = sources.firstIndex(where: { $0.id == source.id }) else { return }
        sources[i] = source
        save()
    }

    /// Reorders a subset of sources (e.g. one category) among their own positions.
    public func moveWithin(ids: [UUID], from: IndexSet, to: Int) {
        var sub = ids.compactMap { id in sources.first { $0.id == id } }
        let moving = from.sorted().map { sub[$0] }
        for i in from.sorted().reversed() { sub.remove(at: i) }
        let offset = from.filter { $0 < to }.count
        sub.insert(contentsOf: moving, at: max(0, min(sub.count, to - offset)))
        var it = sub.makeIterator()
        let idSet = Set(ids)
        sources = sources.map { idSet.contains($0.id) ? (it.next() ?? $0) : $0 }
        save()
    }

    /// Moves a whole provider group up (-1) or down (+1); also makes groups contiguous.
    public func moveProvider(_ name: String, by delta: Int) {
        var order = FeedProvider.ordered(sources)
        guard let i = order.firstIndex(of: name), order.indices.contains(i + delta) else { return }
        order.swapAt(i, i + delta)
        sources = order.flatMap { p in sources.filter { $0.displayProvider == p } }
        save()
    }

    /// Moves a provider's whole group to the position of `target` (drag and drop): after it when moving right, before it when moving left.
    public func moveProvider(_ name: String, to target: String) {
        var order = FeedProvider.ordered(sources)
        guard name != target, let from = order.firstIndex(of: name), let to = order.firstIndex(of: target) else { return }
        order.remove(at: from)
        order.insert(name, at: to)
        sources = order.flatMap { p in sources.filter { $0.displayProvider == p } }
        save()
    }

    public func move(from: IndexSet, to: Int) {
        var arr = sources
        let moving = from.sorted().map { arr[$0] }
        for i in from.sorted().reversed() { arr.remove(at: i) }
        let offset = from.filter { $0 < to }.count
        arr.insert(contentsOf: moving, at: max(0, min(arr.count, to - offset)))
        sources = arr
        save()
    }
}

/// Persists the ids of items the user has read.
public final class ReadStateStore {
    public let fileURL: URL
    public let maxEntries: Int
    private var order: [String]
    private var readSet: Set<String>

    public init(directory: URL = AppPaths.supportDirectory, maxEntries: Int = 2000) {
        fileURL = directory.appendingPathComponent("read.json")
        self.maxEntries = maxEntries
        let loaded = (try? Data(contentsOf: fileURL)).flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? []
        order = loaded
        readSet = Set(loaded)
    }

    public var readIDs: Set<String> { readSet }

    public func isRead(_ id: String) -> Bool { readSet.contains(id) }

    public func mark(_ ids: [String], read: Bool) {
        for id in ids {
            if read {
                if readSet.insert(id).inserted { order.append(id) }
            } else if readSet.remove(id) != nil {
                order.removeAll { $0 == id }
            }
        }
        if order.count > maxEntries {
            order.removeFirst(order.count - maxEntries)
            readSet = Set(order)
        }
        save()
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(order).write(to: fileURL, options: .atomic)
        } catch {
            NSLog("Feeder: could not save read state: \(error)")
        }
    }
}

/// Remembers which item ids each source has already shown, so only genuinely new items trigger a notification.
public final class SeenStore {
    public let fileURL: URL
    private var seen: [String: [String]]

    public init(directory: URL = AppPaths.supportDirectory) {
        fileURL = directory.appendingPathComponent("seen.json")
        seen = (try? Data(contentsOf: fileURL)).flatMap { try? JSONDecoder().decode([String: [String]].self, from: $0) } ?? [:]
    }

    /// Items of `source` not seen in its previous fetch, then records the current ids.
    /// Returns nil the first time a source is seen (baseline: nothing counts as new).
    public func recordAndDiff(source: UUID, items: [FeedItem]) -> [FeedItem]? {
        let key = source.uuidString
        let previous = seen[key].map(Set.init)
        seen[key] = items.map(\.id)
        save()
        guard let previous else { return nil }
        return items.filter { !previous.contains($0.id) }
    }

    public func forget(source: UUID) {
        if seen.removeValue(forKey: source.uuidString) != nil { save() }
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(seen).write(to: fileURL, options: .atomic)
        } catch {
            NSLog("Feeder: could not save seen state: \(error)")
        }
    }
}
