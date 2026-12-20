import Foundation

public struct FeedSource: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var url: URL
    public var colorHex: String
    public var isEnabled: Bool
    public var category: String
    public var provider: String

    public init(id: UUID = UUID(), name: String, url: URL, colorHex: String, isEnabled: Bool = true, category: String = "", provider: String = "") {
        self.category = category
        self.provider = provider
        self.id = id
        self.name = name
        self.url = url
        self.colorHex = colorHex
        self.isEnabled = isEnabled
    }

    enum CodingKeys: String, CodingKey { case id, name, url, colorHex, isEnabled, category, provider }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        url = try c.decode(URL.self, forKey: .url)
        colorHex = try c.decode(String.self, forKey: .colorHex)
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        category = try c.decodeIfPresent(String.self, forKey: .category) ?? ""
        provider = try c.decodeIfPresent(String.self, forKey: .provider) ?? ""
    }

    /// Category used for grouping; empty becomes "Other".
    public var displayCategory: String { FeedCategory.normalize(category) }

    /// Provider used for grouping; derived from the URL when not set.
    public var displayProvider: String {
        let t = provider.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? FeedProvider.derive(from: url) : t
    }

    /// Host shown under the source name, without a leading "www.".
    public var domain: String {
        let host = url.host ?? url.absoluteString
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

public struct FeedItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let link: URL?
    public let published: Date?
    public let summary: String
    public var sourceID: UUID

    public init(id: String, title: String, link: URL?, published: Date?, summary: String, sourceID: UUID) {
        self.id = id
        self.title = title
        self.link = link
        self.published = published
        self.summary = summary
        self.sourceID = sourceID
    }
}

public struct ParsedFeed: Sendable {
    public var title: String?
    public var items: [FeedItem]
}

public enum FeedProvider {
    /// "github.com/<owner>/..." gives the owner; anything else gives the host without "www.".
    public static func derive(from url: URL) -> String {
        let host = (url.host ?? url.absoluteString).lowercased()
        if host == "github.com" || host == "www.github.com" {
            if let owner = url.pathComponents.dropFirst().first, owner != "/" { return owner }
        }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// Providers in order of first appearance in the given list.
    public static func ordered(_ sources: [FeedSource]) -> [String] {
        var seen = Set<String>()
        return sources.map(\.displayProvider).filter { seen.insert($0).inserted }
    }
}

public enum FeedCategory {
    public static let known = ["Releases", "Status", "Security", "News"]
    public static let other = "Other"

    public static func normalize(_ raw: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return other }
        return known.first { $0.caseInsensitiveCompare(t) == .orderedSame } ?? t
    }

    /// Known categories first (fixed order), then custom ones alphabetically, "Other" last.
    public static func sorted(_ cats: [String]) -> [String] {
        var seen = Set<String>()
        let unique = cats.map(normalize).filter { seen.insert($0).inserted }
        func rank(_ c: String) -> Int {
            if let i = known.firstIndex(of: c) { return i }
            return c == other ? known.count + 1 : known.count
        }
        return unique.sorted {
            let (a, b) = (rank($0), rank($1))
            return a != b ? a < b : $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }
    }
}

public enum FeedPalette {
    public static let colors = ["#D97757", "#5B8DEF", "#E5534B", "#3FB68B", "#A06CD5", "#E2A93B", "#2BB0C9", "#E15A97",
                                "#8BC34A", "#FF8A3D", "#4F6BED", "#B0845C"]

    public static func next(used: [String]) -> String {
        colors.first { c in !used.contains { $0.caseInsensitiveCompare(c) == .orderedSame } }
            ?? colors[used.count % colors.count]
    }
}

/// Display cleanup for release titles: GitHub tag names like "release-2.2.2" read as "2.2.2".
public enum ReleaseTitle {
    public static func display(_ title: String) -> String {
        let t = title.trimmingCharacters(in: .whitespaces)
        guard t.lowercased().hasPrefix("release-") else { return title }
        let rest = String(t.dropFirst("release-".count))
        return rest.first?.isNumber == true ? rest : title
    }
}

/// How long items are kept: items published longer ago than this are dropped. Items without a date are kept.
public enum ItemRetention {
    public static let choices = [7, 30, 60]
    public static let defaultDays = 30

    public static func days(_ raw: Int) -> Int { choices.contains(raw) ? raw : defaultDays }

    /// Splits items into (kept, expired) for a maximum age in days. The newest dated item is always kept,
    /// so a quiet feed (e.g. a project that releases every few months) still shows its latest entry.
    public static func split(_ items: [FeedItem], maxAgeDays: Int, now: Date = Date()) -> (kept: [FeedItem], expired: [FeedItem]) {
        let cutoff = now.addingTimeInterval(-Double(maxAgeDays) * 24 * 3600)
        let newestID = items.filter { $0.published != nil }.max { $0.published! < $1.published! }?.id
        var kept: [FeedItem] = [], expired: [FeedItem] = []
        for i in items {
            if let d = i.published, d < cutoff, i.id != newestID { expired.append(i) } else { kept.append(i) }
        }
        return (kept, expired)
    }
}

/// Day labels for the item timeline: "Today", "Yesterday", then weekday + date ("Mon, Dec 15"),
/// with the year added outside the current year. Undated items go under "No date".
public enum Timeline {
    public static let noDate = "No date"

    public static func label(for date: Date?, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> String {
        guard let date else { return noDate }
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let y = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: y) { return "Yesterday" }
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = locale
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        f.setLocalizedDateFormatFromTemplate(sameYear ? "EEEMMMd" : "EEEMMMdyyyy")
        return f.string(from: date)
    }
}

/// Latest state of a status-page incident (Atlassian Statuspage `history.rss`, used by Claude and GitHub status).
/// Each item's description lists updates newest first, e.g. "Dec 18, 15:59 UTC Resolved - The issue ...",
/// so the first update's label is the current state.
public enum IncidentState: String, CaseIterable, Sendable {
    case investigating, identified, monitoring, update, resolved, postmortem
    case scheduled, inProgress, verifying, completed

    public var label: String {
        switch self {
        case .inProgress: return "In progress"
        default: return rawValue.prefix(1).uppercased() + rawValue.dropFirst()
        }
    }

    /// An incident that is not resolved yet. Maintenance states never count as open.
    public var isOpen: Bool { [.investigating, .identified, .monitoring, .update].contains(self) }

    public var isMaintenance: Bool { [.scheduled, .inProgress, .verifying, .completed].contains(self) }

    private static let pattern = try! NSRegularExpression(
        pattern: "^(?:[A-Za-z]{3}\\s+\\d{1,2},\\s+\\d{1,2}:\\d{2}\\s+[A-Z]{2,5}\\s+)?"
            + "(Investigating|Identified|Monitoring|Update|Resolved|Postmortem|Scheduled|In progress|Verifying|Completed)\\s+-\\s",
        options: [.caseInsensitive])

    /// State from an item's plain-text summary; nil when it does not start like a status-page update.
    public static func parse(summary: String) -> IncidentState? {
        let s = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        let ns = s as NSString
        guard let m = pattern.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let word = ns.substring(with: m.range(at: 1)).lowercased()
        return word == "in progress" ? .inProgress : IncidentState(rawValue: word)
    }
}
