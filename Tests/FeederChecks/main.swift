// Minimal test runner for FeederCore. Exit code 0 = all passed.
// Set FEEDER_LIVE=1 to also fetch the three default feeds over the network.
import FeederCore
import Foundation

var passed = 0
var failed = 0

func expect(_ cond: @autoclosure () -> Bool, _ msg: String = "", line: Int = #line) {
    if cond() { passed += 1 } else { failed += 1; print("  FAIL line \(line) \(msg)") }
}

func test(_ name: String, _ body: () throws -> Void) {
    let before = failed
    do { try body() } catch { failed += 1; print("  FAIL threw \(error)") }
    print((failed == before ? "ok   " : "FAIL ") + name)
}

func tempDir() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("feeder-test-\(UUID().uuidString)")
}

// MARK: Parser

test("rss parsing") {
    let feed = try FeedParser.parse(data: Data(rssFixture.utf8), sourceID: sid)
    expect(feed.title == "Claude Blog", "feed title \(feed.title ?? "nil")")
    expect(feed.items.count == 2)
    let a = feed.items[0]
    expect(a.title == "Hello & welcome")
    expect(a.id == "\(sid.uuidString)|guid-a")
    expect(a.link?.absoluteString == "https://example.com/a")
    expect(a.summary == "First bold paragraph & more text. Second", a.summary)
    expect(a.published != nil)
    expect(feed.items[1].id == "\(sid.uuidString)|https://example.com/b")
    expect(feed.items[1].summary.isEmpty)
    expect(feed.items[1].sourceID == sid)
}

test("github atom parsing") {
    let feed = try FeedParser.parse(data: Data(atomFixture.utf8), sourceID: sid)
    expect(feed.title == "Release notes from claude-code")
    expect(feed.items.count == 1)
    let e = feed.items[0]
    expect(e.title == "v1.0.0")
    expect(e.link?.absoluteString == "https://github.com/anthropics/claude-code/releases/tag/v1.0.0")
    expect(e.summary == "What's new Added --foo Fixed bug", e.summary)
    expect(e.published == FeedParser.parseDate("2025-06-12T10:00:00Z"))
}

test("non-feed is rejected") {
    var threw = false
    do { _ = try FeedParser.parse(data: Data("<html><body>hi</body></html>".utf8), sourceID: sid) } catch { threw = true }
    expect(threw)
}

test("summary capped") {
    let out = FeedParser.plainText(fromHTML: "<p>\(String(repeating: "word ", count: 200))</p>")
    expect(out.count <= FeedParser.summaryLimit + 1)
    expect(out.hasSuffix("…"))
}

test("numeric and unknown entities") {
    expect(FeedParser.plainText(fromHTML: "a&#39;b &#x41; &unknown;") == "a'b A &unknown;")
}

test("date variants") {
    let expected = Date(timeIntervalSince1970: 1_749_565_800) // 2025-06-10T14:30:00Z
    expect(FeedParser.parseDate("Tue, 10 Jun 2025 14:30:00 GMT") == expected)
    expect(FeedParser.parseDate("Tue, 10 Jun 2025 16:30:00 +0200") == expected)
    expect(FeedParser.parseDate("10 Jun 2025 14:30:00 GMT") == expected)
    expect(FeedParser.parseDate("2025-06-10T14:30:00Z") == expected)
    expect(FeedParser.parseDate("2025-06-10T16:30:00+02:00") == expected)
    expect(FeedParser.parseDate("2025-06-10T14:30:00.000Z") == expected)
    expect(FeedParser.parseDate("garbage") == nil)
    expect(FeedParser.parseDate("") == nil)
}

// MARK: Stores

test("source store seeds and round-trips") {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = SourceStore(directory: dir)
    expect(store.sources.count == 11)
    expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("sources.json").path))

    let added = store.add(name: "Mine", url: URL(string: "https://example.com/feed")!)
    expect(!store.sources.dropLast().map(\.colorHex).contains(added.colorHex), "new color distinct")
    var renamed = added
    renamed.name = "Renamed"
    renamed.isEnabled = false
    store.update(renamed)
    store.move(from: IndexSet(integer: 11), to: 0)

    let reloaded = SourceStore(directory: dir)
    expect(reloaded.sources.count == 12)
    expect(reloaded.sources[0].name == "Renamed")
    expect(reloaded.sources[0].isEnabled == false)
    reloaded.remove(id: added.id)
    expect(SourceStore(directory: dir).sources.count == 11)
}

test("move downward") {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = SourceStore(directory: dir)
    let first = store.sources[0].id
    store.move(from: IndexSet(integer: 0), to: 11)
    expect(store.sources.last?.id == first)
}

test("read state persists and prunes") {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let rs = ReadStateStore(directory: dir, maxEntries: 3)
    rs.mark(["a", "b", "c", "d"], read: true)
    expect(!rs.isRead("a"))
    expect(rs.isRead("d"))
    rs.mark(["d"], read: false)
    let again = ReadStateStore(directory: dir, maxEntries: 3)
    expect(again.isRead("c"))
    expect(!again.isRead("d"))
}

// MARK: Review fixes

test("M1 corrupt sources.json is backed up, not lost") {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try Data("not json{".utf8).write(to: dir.appendingPathComponent("sources.json"))
    let store = SourceStore(directory: dir)
    expect(store.sources.count == 11)
    let bak = try? String(contentsOf: dir.appendingPathComponent("sources.json.bak"), encoding: .utf8)
    expect(bak == "not json{", "bak content")
    // A valid file (even an empty list) is respected and never reseeded.
    store.replaceAll([])
    expect(SourceStore(directory: dir).sources.isEmpty)
}

test("M2 undefined HTML entities do not truncate the feed") {
    let xml = "<rss><channel><title>T</title>" +
        "<item><title>One&nbsp;&mdash;&copy; x</title><link>https://e.com/1</link><description>a&hellip;&bogus;b</description></item>" +
        "<item><title>Two</title><link>https://e.com/2</link></item></channel></rss>"
    let feed = try FeedParser.parse(data: Data(xml.utf8), sourceID: sid)
    expect(feed.items.count == 2, "count \(feed.items.count)")
    expect(feed.items[0].title == "One —© x", feed.items[0].title)
    expect(feed.items[0].summary == "a…&bogus;b", feed.items[0].summary)
}

test("M3 nested atom <source> does not override entry fields") {
    let xml = """
    <feed xmlns="http://www.w3.org/2005/Atom"><title>F</title><entry>
      <id>entry-id</id><title>Entry title</title>
      <link href="https://e.com/real"/>
      <source><id>src-id</id><title>Source title</title><link href="https://e.com/src"/></source>
      <updated>2025-01-01T00:00:00Z</updated></entry></feed>
    """
    let feed = try FeedParser.parse(data: Data(xml.utf8), sourceID: sid)
    expect(feed.items.count == 1)
    expect(feed.items[0].title == "Entry title", feed.items[0].title)
    expect(feed.items[0].id == "\(sid.uuidString)|entry-id", feed.items[0].id)
    expect(feed.items[0].link?.absoluteString == "https://e.com/real")
}

test("M4 ids scoped by source, deduped, never empty") {
    let xml = "<rss><channel><title>T</title>" +
        "<item><title>A</title><guid>same</guid></item><item><title>B</title><guid>same</guid></item>" +
        "<item></item><item></item></channel></rss>"
    let other = UUID()
    let f1 = try FeedParser.parse(data: Data(xml.utf8), sourceID: sid)
    let f2 = try FeedParser.parse(data: Data(xml.utf8), sourceID: other)
    expect(f1.items.count == 3, "dedupe, count \(f1.items.count)")
    expect(f1.items[0].title == "A")
    expect(Set(f1.items.map(\.id)).count == f1.items.count, "unique ids")
    expect(f1.items.allSatisfy { !$0.id.hasSuffix("|") })
    expect(Set(f1.items.map(\.id)).isDisjoint(with: Set(f2.items.map(\.id))), "scoped per source")
}

test("L2 atom link rel handling and id fallback") {
    let xml = """
    <feed xmlns="http://www.w3.org/2005/Atom"><title>F</title>
    <entry><id>a</id><title>A</title><link rel="replies" href="https://e.com/replies"/><link rel="alternate" href="https://e.com/a"/></entry>
    <entry><id>https://e.com/b</id><title>B</title><link rel="self" href="https://e.com/self"/></entry>
    <entry><id>urn:x</id><title>C</title><link href="https://e.com/c"/></entry>
    <entry><id>urn:y</id><title>D</title></entry></feed>
    """
    let items = try FeedParser.parse(data: Data(xml.utf8), sourceID: sid).items
    expect(items[0].link?.absoluteString == "https://e.com/a")
    expect(items[1].link?.absoluteString == "https://e.com/b", items[1].link?.absoluteString ?? "nil")
    expect(items[2].link?.absoluteString == "https://e.com/c")
    expect(items[3].link == nil)
}

test("L6 date with trailing comment") {
    let expected = FeedParser.parseDate("Wed, 01 Jan 2025 10:00:00 +0000")
    expect(expected != nil)
    expect(FeedParser.parseDate("Wed, 01 Jan 2025 10:00:00 +0000 (UTC)") == expected)
}

// MARK: Categories and migration

let oldClaudeArray = """
[
 {"id":"11111111-1111-1111-1111-111111111111","name":"Claude Blog","url":"https://claude.com/blog/rss.xml","colorHex":"#D97757","isEnabled":true},
 {"id":"22222222-2222-2222-2222-222222222222","name":"My Code Releases","url":"https://github.com/anthropics/claude-code/releases.atom","colorHex":"#5B8DEF","isEnabled":false},
 {"id":"33333333-3333-3333-3333-333333333333","name":"Claude Status","url":"https://status.claude.com/history.rss","colorHex":"#3FB68B","isEnabled":true}
]
"""

func writeOld(_ dir: URL, _ json: String) throws {
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try Data(json.utf8).write(to: dir.appendingPathComponent("sources.json"))
}

test("old plain-array file without category decodes (no .bak)") {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    try writeOld(dir, oldClaudeArray)
    let decoded = try JSONDecoder().decode([FeedSource].self, from: Data(oldClaudeArray.utf8))
    expect(decoded.count == 3 && decoded.allSatisfy { $0.category.isEmpty })
    _ = SourceStore(directory: dir)
    expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("sources.json.bak").path))
}

test("migration v1 to v2") {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    try writeOld(dir, oldClaudeArray)
    let store = SourceStore(directory: dir)
    expect(store.sources.count == 11, "count \(store.sources.count)")
    expect(Set(store.sources.map(\.url)).count == 11, "no duplicate urls")
    expect(store.sources.allSatisfy { !$0.category.isEmpty })
    expect(Set(store.sources.map(\.colorHex)).count == 11, "distinct colors")
    let blog = store.sources.first { $0.name == "Claude Blog" }
    expect(blog?.category == "News" && blog?.id.uuidString == "11111111-1111-1111-1111-111111111111")
    let rel = store.sources.first { $0.name == "My Code Releases" }
    expect(rel?.category == "Releases" && rel?.isEnabled == false, "edits kept")
    expect(store.sources[0].name == "Claude Blog", "existing order kept")

    // Idempotent on reload.
    let again = SourceStore(directory: dir)
    expect(again.sources.map(\.id) == store.sources.map(\.id))

    // A default deleted after v2 is not re-added.
    let k8s = again.sources.first { $0.name == "Kubernetes Releases" }!
    again.remove(id: k8s.id)
    let third = SourceStore(directory: dir)
    expect(third.sources.count == 10 && !third.sources.contains { $0.name == "Kubernetes Releases" })
}

test("migration marks unmatched existing sources as Other") {
    let json = """
    [{"id":"44444444-4444-4444-4444-444444444444","name":"Mine","url":"https://example.com/feed","colorHex":"#D97757"}]
    """
    let out = SourceStore.migrate(try JSONDecoder().decode([FeedSource].self, from: Data(json.utf8)), fromVersion: 1)
    expect(out.count == 12)
    expect(out[0].category == "Other" && out[0].displayCategory == "Other")
    expect(Set(out.map(\.colorHex)).count == 12, "colors distinct incl. new ones")
}

test("category ordering") {
    let sorted = FeedCategory.sorted(["News", "zeta", "Other", "Alpha", "Security", "", "Releases", "status"])
    expect(sorted == ["Releases", "Status", "Security", "News", "Alpha", "zeta", "Other"], "\(sorted)")
    expect(FeedCategory.normalize("  ") == "Other")
    expect(FeedCategory.normalize("news") == "News")
}

test("moveWithin reorders only the subset") {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = SourceStore(directory: dir)
    let rel = store.sources.filter { $0.category == "Releases" }
    store.moveWithin(ids: rel.map(\.id), from: IndexSet(integer: 0), to: rel.count)
    let after = store.sources.filter { $0.category == "Releases" }.map(\.id)
    expect(after == Array(rel.map(\.id).dropFirst()) + [rel[0].id])
    expect(store.sources.filter { $0.category != "Releases" }.map(\.name) == SourceStore.defaults.filter { $0.category != "Releases" }.map(\.name))
}

// MARK: Providers and v3 migration

let v2File = """
{"defaultsVersion":2,"sources":[
 {"id":"11111111-1111-1111-1111-111111111111","name":"Claude Blog","url":"https://claude.com/blog/rss.xml","colorHex":"#D97757","isEnabled":true,"category":"News"},
 {"id":"22222222-2222-2222-2222-222222222222","name":"Mine","url":"https://example.com/www/feed","colorHex":"#5B8DEF","isEnabled":true,"category":"Other"},
 {"id":"33333333-3333-3333-3333-333333333333","name":"Some Repo","url":"https://github.com/someowner/somerepo/releases.atom","colorHex":"#3FB68B","isEnabled":true,"category":"Releases"},
 {"id":"44444444-4444-4444-4444-444444444444","name":"Argo","url":"https://github.com/argoproj/argo-cd/releases.atom","colorHex":"#3FB68B","isEnabled":true,"category":"Releases"}
]}
"""

test("provider decodes to empty by default and derives from URL") {
    let json = "{\"id\":\"11111111-1111-1111-1111-111111111111\",\"name\":\"X\",\"url\":\"https://www.example.com/feed\",\"colorHex\":\"#000000\"}"
    let s = try JSONDecoder().decode(FeedSource.self, from: Data(json.utf8))
    expect(s.provider.isEmpty)
    expect(s.displayProvider == "example.com", s.displayProvider)
}

test("provider derivation from host and github owner") {
    expect(FeedProvider.derive(from: URL(string: "https://example.com/feed.xml")!) == "example.com")
    expect(FeedProvider.derive(from: URL(string: "https://www.blog.example.org/x")!) == "blog.example.org")
    expect(FeedProvider.derive(from: URL(string: "https://github.com/someowner/repo/releases.atom")!) == "someowner")
}

test("migration v2 to v4 sets providers, keeps sources, backs up once, idempotent") {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    try writeOld(dir, v2File)
    let store = SourceStore(directory: dir)
    expect(store.sources.count == 4, "count \(store.sources.count)")
    expect(store.sources.map(\.name) == ["Claude Blog", "Mine", "Some Repo", "Argo"], "order kept")
    expect(store.sources[0].provider == "Claude")
    expect(store.sources[1].provider == "example.com")
    expect(store.sources[2].provider == "someowner")
    expect(store.sources[3].provider == "Argo CD")
    expect(store.sources.map(\.category) == ["News", "Other", "Releases", "Releases"])
    let backup = dir.appendingPathComponent("sources.json.pre-v4")
    let b1 = try Data(contentsOf: backup)
    expect(b1 == Data(v2File.utf8), "backup holds original bytes")

    // Reload: nothing changes, backup not overwritten.
    try Data("sentinel".utf8).write(to: backup)
    let again = SourceStore(directory: dir)
    expect(again.sources == store.sources, "idempotent")
    let b2 = try Data(contentsOf: backup)
    expect(b2 == Data("sentinel".utf8), "backup written once")
    let wrapper = try JSONSerialization.jsonObject(with: Data(contentsOf: dir.appendingPathComponent("sources.json"))) as? [String: Any]
    expect(wrapper?["defaultsVersion"] as? Int == 4)
}

test("v1 plain array migrates through v2 and v3") {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    try writeOld(dir, oldClaudeArray)
    let store = SourceStore(directory: dir)
    expect(store.sources.count == 11)
    expect(store.sources.allSatisfy { !$0.provider.isEmpty && !$0.category.isEmpty })
    expect(store.sources.first { $0.name == "Claude Blog" }?.provider == "Claude")
}

test("default providers and types") {
    let d = SourceStore.defaults
    expect(FeedProvider.ordered(d) == ["Claude", "Kubernetes", "Argo CD", "Flink", "GitHub", "AWS"], "\(FeedProvider.ordered(d))")
    let claude = d.filter { $0.displayProvider == "Claude" }
    expect(FeedCategory.sorted(claude.map(\.displayCategory)) == ["Releases", "Status", "News"])
    expect(Set(d.map(\.provider)).count == 6 && d.allSatisfy { !$0.provider.isEmpty })
}

test("v3 to v4 splits Flink: adds Apache Flink before the operator, renames default name") {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    try writeOld(dir, """
    {"defaultsVersion":3,"sources":[
     {"id":"11111111-1111-1111-1111-111111111111","name":"Claude Blog","url":"https://claude.com/blog/rss.xml","colorHex":"#D97757","isEnabled":true,"category":"News","provider":"Claude"},
     {"id":"22222222-2222-2222-2222-222222222222","name":"Flink K8s Operator","url":"https://github.com/apache/flink-kubernetes-operator/releases.atom","colorHex":"#A06CD5","isEnabled":true,"category":"Releases","provider":"Flink"}
    ]}
    """)
    let store = SourceStore(directory: dir)
    expect(store.sources.map(\.name) == ["Claude Blog", "Apache Flink", "flink-kubernetes-operator"], "\(store.sources.map(\.name))")
    expect(store.sources[1].provider == "Flink" && store.sources[1].category == "Releases")
    expect(Set(store.sources.map(\.colorHex)).count == 3, "distinct colors")
    expect(SourceStore(directory: dir).sources.map(\.id) == store.sources.map(\.id), "idempotent")
}

test("v3 to v4 leaves users without the Flink operator alone and keeps custom names") {
    let none = SourceStore.migrate([SourceStore.defaults[0]], fromVersion: 3)
    expect(none.count == 1)
    var op = SourceStore.defaults.first { $0.name == "flink-kubernetes-operator" }!
    op.name = "My Operator"
    let out = SourceStore.migrate([op], fromVersion: 3)
    expect(out.map(\.name) == ["Apache Flink", "My Operator"])
    expect(SourceStore.migrate(out, fromVersion: 4).count == 2)
}

test("release titles drop the release- tag prefix only before a version") {
    expect(ReleaseTitle.display("release-1.16.1") == "1.16.1")
    expect(ReleaseTitle.display("Release-2.4.0-rc2") == "2.4.0-rc2")
    expect(ReleaseTitle.display("release-notes are out") == "release-notes are out")
    expect(ReleaseTitle.display("v3.2.1") == "v3.2.1")
}

test("seen store: first fetch is a baseline, later fetches report only new ids, survives reload") {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let src = UUID()
    func item(_ id: String) -> FeedItem { FeedItem(id: id, title: id, link: nil, published: nil, summary: "", sourceID: src) }
    let seen = SeenStore(directory: dir)
    expect(seen.recordAndDiff(source: src, items: [item("a"), item("b")]) == nil, "baseline")
    expect(seen.recordAndDiff(source: src, items: [item("a"), item("b")])?.isEmpty == true, "nothing new")
    expect(seen.recordAndDiff(source: src, items: [item("c"), item("a")])?.map(\.id) == ["c"])
    let reloaded = SeenStore(directory: dir)
    expect(reloaded.recordAndDiff(source: src, items: [item("d"), item("c")])?.map(\.id) == ["d"], "persisted")
    reloaded.forget(source: src)
    expect(SeenStore(directory: dir).recordAndDiff(source: src, items: [item("e")]) == nil, "forgotten source is a baseline again")
}

test("item retention keeps items within the window and undated items, default 30 days") {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let src = UUID()
    func item(_ id: String, daysAgo: Double?) -> FeedItem {
        FeedItem(id: id, title: id, link: nil, published: daysAgo.map { now.addingTimeInterval(-$0 * 86400) }, summary: "", sourceID: src)
    }
    let list = [item("new", daysAgo: 1), item("mid", daysAgo: 20), item("old", daysAgo: 45), item("ancient", daysAgo: 90), item("undated", daysAgo: nil)]
    let r7 = ItemRetention.split(list, maxAgeDays: 7, now: now)
    expect(r7.kept.map(\.id) == ["new", "undated"] && r7.expired.map(\.id) == ["mid", "old", "ancient"])
    expect(ItemRetention.split(list, maxAgeDays: 30, now: now).kept.map(\.id) == ["new", "mid", "undated"])
    expect(ItemRetention.split(list, maxAgeDays: 60, now: now).kept.map(\.id) == ["new", "mid", "old", "undated"])
    expect(ItemRetention.days(0) == 30 && ItemRetention.days(45) == 30 && ItemRetention.days(7) == 7 && ItemRetention.days(60) == 60)
    // A feed whose items are all older than the window keeps its newest one (any order in the feed).
    let quiet = [item("q-old", daysAgo: 200), item("q-latest", daysAgo: 94), item("q-older", daysAgo: 150)]
    let rq = ItemRetention.split(quiet, maxAgeDays: 30, now: now)
    expect(rq.kept.map(\.id) == ["q-latest"] && rq.expired.map(\.id) == ["q-old", "q-older"], "\(rq.kept.map(\.id))")
    expect(ItemRetention.split([item("u", daysAgo: nil)], maxAgeDays: 7, now: now).kept.count == 1)
    expect(ItemRetention.split([], maxAgeDays: 7, now: now).kept.isEmpty)
}

test("timeline labels: Today, Yesterday, weekday + date, year outside current year, No date") {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "UTC")!
    let loc = Locale(identifier: "en_US")
    let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 10))!
    func d(_ y: Int, _ m: Int, _ day: Int, _ h: Int = 12) -> Date { cal.date(from: DateComponents(year: y, month: m, day: day, hour: h))! }
    expect(Timeline.label(for: d(2026, 12, 18, 0), now: now, calendar: cal, locale: loc) == "Today")
    expect(Timeline.label(for: d(2026, 12, 17, 23), now: now, calendar: cal, locale: loc) == "Yesterday")
    let older = Timeline.label(for: d(2026, 12, 15), now: now, calendar: cal, locale: loc)
    expect(older == "Tue, Dec 15", older)
    let lastYear = Timeline.label(for: d(2025, 12, 31), now: now, calendar: cal, locale: loc)
    expect(lastYear == "Wed, Dec 31, 2025", lastYear)
    expect(Timeline.label(for: nil, now: now, calendar: cal, locale: loc) == "No date")
}

test("provider ordering follows first appearance") {
    func src(_ n: String, _ p: String) -> FeedSource {
        FeedSource(name: n, url: URL(string: "https://e.com/\(n)")!, colorHex: "#000000", category: "News", provider: p)
    }
    let list = [src("a", "B"), src("b", "A"), src("c", "B"), src("d", "C")]
    expect(FeedProvider.ordered(list) == ["B", "A", "C"])
}

test("type ordering within a provider") {
    expect(FeedCategory.sorted(["News", "Security", "Releases", "Custom", "Status", "Other"]) ==
           ["Releases", "Status", "Security", "News", "Custom", "Other"])
}

test("moveProvider swaps whole groups") {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = SourceStore(directory: dir)
    let before = store.sources.map(\.name)
    store.moveProvider("Kubernetes", by: -1)
    expect(FeedProvider.ordered(store.sources).prefix(2) == ["Kubernetes", "Claude"], "\(FeedProvider.ordered(store.sources))")
    expect(Set(store.sources.map(\.name)) == Set(before))
    store.moveProvider("Kubernetes", by: -1)  // already first: no change
    expect(FeedProvider.ordered(store.sources).first == "Kubernetes")
    expect(SourceStore(directory: dir).sources.map(\.name) == store.sources.map(\.name), "persisted")
}

test("moveProvider(to:) reorders whole groups by drag target") {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = SourceStore(directory: dir)
    let start = FeedProvider.ordered(store.sources)
    let count = store.sources.count
    store.moveProvider(start[0], to: start[2])          // move right: lands at target's slot
    expect(FeedProvider.ordered(store.sources) == [start[1], start[2], start[0]] + start[3...], "\(FeedProvider.ordered(store.sources))")
    store.moveProvider(start[0], to: start[1])          // move left: lands before target
    expect(FeedProvider.ordered(store.sources) == [start[0], start[1], start[2]] + start[3...], "\(FeedProvider.ordered(store.sources))")
    store.moveProvider(start[0], to: start[0])          // no-op
    store.moveProvider("Nope", to: start[0])            // unknown: no-op
    expect(FeedProvider.ordered(store.sources) == start)
    expect(store.sources.count == count, "no sources lost")
    expect(FeedProvider.ordered(SourceStore(directory: dir).sources) == start, "persisted")
}

test("incident state from status-page summaries") {
    let html = "<p> <small>Dec <var data-var='date'> 9</var>, <var data-var='time'>02:12</var> UTC</small><br> <strong>Resolved</strong> - Fixed. </p>"
        + "<p> <small>Dec <var data-var='date'> 9</var>, <var data-var='time'>01:17</var> UTC</small><br> <strong>Identified</strong> - Found it. </p>"
    expect(IncidentState.parse(summary: FeedParser.plainText(fromHTML: html)) == .resolved, FeedParser.plainText(fromHTML: html))
    expect(IncidentState.parse(summary: "Dec 18, 15:32 UTC Monitoring - A fix has been implemented") == .monitoring)
    expect(IncidentState.parse(summary: "Dec 18, 15:10 UTC Investigating - We are looking") == .investigating)
    expect(IncidentState.parse(summary: "Dec 18, 15:10 UTC Update - Still working") == .update)
    expect(IncidentState.parse(summary: "Dec 20, 08:00 UTC In progress - Maintenance started") == .inProgress)
    expect(IncidentState.parse(summary: "Resolved - no timestamp") == .resolved)
    expect(IncidentState.parse(summary: "This release resolved - a bug") == nil, "not at the start")
    expect(IncidentState.parse(summary: "v1.2.3 Fixed bugs") == nil)
    expect(IncidentState.parse(summary: "") == nil)
    expect(IncidentState.investigating.isOpen && IncidentState.identified.isOpen && IncidentState.monitoring.isOpen && IncidentState.update.isOpen)
    expect(!IncidentState.resolved.isOpen && !IncidentState.postmortem.isOpen && !IncidentState.inProgress.isOpen)
    expect(IncidentState.inProgress.label == "In progress" && IncidentState.resolved.label == "Resolved")
}

// MARK: Live (opt-in)

if ProcessInfo.processInfo.environment["FEEDER_LIVE"] == "1" {
    let sem = DispatchSemaphore(value: 0)
    Task {
        for s in SourceStore.defaults {
            do {
                let feed = try await FeedService().fetchFeed(url: s.url, sourceID: s.id)
                print("LIVE \(s.name): \(feed.items.count) items; first: \(feed.items.first?.title ?? "-")")
                expect(feed.items.count > 0, "\(s.name) has items")
            } catch {
                failed += 1
                print("LIVE \(s.name): FAILED \(error)")
            }
        }
        sem.signal()
    }
    sem.wait()
}

print("\n\(passed) checks passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
