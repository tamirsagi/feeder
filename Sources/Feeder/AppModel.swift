import AppKit
import Combine
import FeederCore
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published private(set) var sources: [FeedSource]
    @Published private(set) var items: [UUID: [FeedItem]] = [:]
    @Published private(set) var errors: [UUID: String] = [:]
    @Published private(set) var readIDs: Set<String> = []
    @Published private(set) var isLoading = false
    @Published private(set) var lastUpdated: Date?
    /// nil means "All" providers.
    @Published private(set) var selectedProvider: String?
    /// nil means all types of the selected provider.
    @Published private(set) var selectedType: String?
    @Published var refreshMinutes: Int {
        didSet {
            UserDefaults.standard.set(refreshMinutes, forKey: "refreshMinutes")
            scheduleTimer()
        }
    }

    /// Items older than this many days (7, 30 or 60) are removed from lists, counts and read state.
    @Published var retentionDays: Int {
        didSet {
            UserDefaults.standard.set(retentionDays, forKey: "retentionDays")
            applyRetention()
        }
    }

    /// Post a macOS notification when a refresh brings new items.
    @Published var notificationsEnabled: Bool {
        didSet {
            UserDefaults.standard.set(notificationsEnabled, forKey: "notify")
            if notificationsEnabled { Notifier.shared.requestAuthorization() }
        }
    }

    private let store: SourceStore
    private let readStore: ReadStateStore
    private let seenStore = SeenStore()
    /// Last fetched items per source, before the retention filter (so a longer retention shows older items again).
    private var fetched: [UUID: [FeedItem]] = [:]
    private let service = FeedService()
    private var timer: Timer?
    private var loadingCount = 0

    init() {
        store = SourceStore()
        readStore = ReadStateStore()
        sources = store.sources
        selectedProvider = UserDefaults.standard.string(forKey: "selProvider")
        selectedType = UserDefaults.standard.string(forKey: "selType")
        let saved = UserDefaults.standard.integer(forKey: "refreshMinutes")
        refreshMinutes = [5, 15, 30, 60].contains(saved) ? saved : 15
        retentionDays = ItemRetention.days(UserDefaults.standard.integer(forKey: "retentionDays"))
        UserDefaults.standard.register(defaults: ["notify": true])
        notificationsEnabled = UserDefaults.standard.bool(forKey: "notify")
        readIDs = readStore.readIDs
        validateSelection()
        scheduleTimer()
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                self?.refresh()
            }
        }
    }

    var enabledSources: [FeedSource] { sources.filter(\.isEnabled) }

    // MARK: Providers, types and selection

    var providers: [String] { FeedProvider.ordered(enabledSources) }

    func sources(provider: String, type: String? = nil) -> [FeedSource] {
        enabledSources.filter { $0.displayProvider == provider && (type == nil || $0.displayCategory == type) }
    }

    func source(id: UUID) -> FeedSource? { sources.first { $0.id == id } }

    func types(of provider: String) -> [String] {
        FeedCategory.sorted(sources(provider: provider).map(\.displayCategory))
    }

    func color(of provider: String) -> Color {
        Color(hex: sources(provider: provider).first?.colorHex ?? "#888888")
    }

    func unreadCount(provider: String, type: String? = nil) -> Int {
        sources(provider: provider, type: type).reduce(0) { $0 + unreadCount(for: $1.id) }
    }

    /// Incident state of an item, only for feeds of type Status.
    func incident(_ item: FeedItem, source: FeedSource) -> IncidentState? {
        source.displayCategory == "Status" ? IncidentState.parse(summary: item.summary) : nil
    }

    /// Unresolved incidents in a provider's Status feeds (or one type of it).
    func openIncidents(provider: String, type: String? = nil) -> Int {
        sources(provider: provider, type: type)
            .filter { $0.displayCategory == "Status" }
            .reduce(0) { n, s in n + (items[s.id] ?? []).filter { incident($0, source: s)?.isOpen == true }.count }
    }

    func select(provider: String?, type: String? = nil) {
        selectedProvider = provider
        selectedType = provider == nil ? nil : type
        validateSelection()
    }

    private func validateSelection() {
        // Always one provider selected (no "All providers" view); fall back to the first one.
        if selectedProvider.map({ sources(provider: $0).isEmpty }) ?? true {
            selectedProvider = providers.first
            selectedType = nil
        }
        if let p = selectedProvider, let t = selectedType, sources(provider: p, type: t).isEmpty { selectedType = nil }
        UserDefaults.standard.set(selectedProvider, forKey: "selProvider")
        UserDefaults.standard.set(selectedType, forKey: "selType")
    }

    /// Items of one provider+type, merged across its sources, newest first.
    func mergedItems(provider: String, type: String) -> [(item: FeedItem, source: FeedSource)] {
        sources(provider: provider, type: type)
            .flatMap { s in (items[s.id] ?? []).map { (item: $0, source: s) } }
            .sorted { ($0.item.published ?? .distantPast) > ($1.item.published ?? .distantPast) }
    }

    /// Sources shown by the current selection.
    var scopeSources: [FeedSource] {
        guard let p = selectedProvider else { return enabledSources }
        return sources(provider: p, type: selectedType)
    }

    var scopeUnread: Int { scopeSources.reduce(0) { $0 + unreadCount(for: $1.id) } }

    var scopeDescription: String {
        if let p = selectedProvider { return selectedType.map { "\(p) \($0)" } ?? p }
        return "everything"
    }

    // MARK: Refresh

    func refresh(only ids: [UUID]? = nil, isRetry: Bool = false) {
        let targets = enabledSources.filter { ids == nil || ids!.contains($0.id) }
        guard !targets.isEmpty else { return }
        loadingCount += 1
        isLoading = true
        Task {
            let results = await service.fetchAll(targets)
            for (id, result) in results {
                switch result {
                case .items(let list):
                    fetched[id] = list
                    let kept = retain(list)
                    items[id] = kept
                    errors[id] = nil
                    notifyNew(source: id, list: kept)
                case .failure(let message):
                    errors[id] = message
                }
            }
            if results.values.contains(where: { if case .items = $0 { return true } else { return false } }) {
                lastUpdated = Date()
            }
            loadingCount -= 1
            isLoading = loadingCount > 0
            let failed = results.compactMap { id, r -> UUID? in if case .failure = r { return id } else { return nil } }
            if !failed.isEmpty, !isRetry {
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                refresh(only: failed, isRetry: true)
            }
        }
    }

    /// Items not in the source's previous fetch, unread and from the last 3 days (an old item that
    /// reappears, or a feed re-enabled after a long time, doesn't flood the screen). First fetch is only a baseline.
    private func notifyNew(source id: UUID, list: [FeedItem]) {
        guard let fresh = seenStore.recordAndDiff(source: id, items: list), notificationsEnabled,
              let src = source(id: id), src.isEnabled else { return }
        let cutoff = Date().addingTimeInterval(-3 * 24 * 3600)
        let new = fresh.filter { !readIDs.contains($0.id) && ($0.published ?? Date()) > cutoff }
        if !new.isEmpty { Notifier.shared.post(source: src, newItems: new) }
    }

    /// Keeps items within the retention window and forgets read state of the ones that expired.
    private func retain(_ list: [FeedItem]) -> [FeedItem] {
        let (kept, expired) = ItemRetention.split(list, maxAgeDays: retentionDays)
        let stale = expired.map(\.id).filter { readIDs.contains($0) }
        if !stale.isEmpty {
            readStore.mark(stale, read: false)
            readIDs.subtract(stale)
        }
        return kept
    }

    private func applyRetention() {
        for (id, list) in fetched { items[id] = retain(list) }
    }

    private func scheduleTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: TimeInterval(refreshMinutes * 60), repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    // MARK: Reading state

    func isRead(_ item: FeedItem) -> Bool { readIDs.contains(item.id) }

    func unreadCount(for id: UUID) -> Int {
        (items[id] ?? []).filter { !readIDs.contains($0.id) }.count
    }

    var totalUnread: Int { enabledSources.reduce(0) { $0 + unreadCount(for: $1.id) } }

    func setRead(_ list: [FeedItem], read: Bool) {
        let ids = list.map(\.id)
        readStore.mark(ids, read: read)
        if read { readIDs.formUnion(ids) } else { readIDs.subtract(ids) }
    }

    /// Marks every item of one provider (all its types) as read.
    func markAllRead(provider: String) {
        setRead(sources(provider: provider).flatMap { items[$0.id] ?? [] }, read: true)
    }

    func markAllRead() {
        setRead(scopeSources.flatMap { items[$0.id] ?? [] }, read: true)
    }

    func markRead(itemID: String) {
        readStore.mark([itemID], read: true)
        readIDs.insert(itemID)
    }

    func open(_ item: FeedItem) {
        if let link = item.link { NSWorkspace.shared.open(link) }
        setRead([item], read: true)
    }

    // MARK: Sources

    private func commit() {
        sources = store.sources
        validateSelection()
    }

    func validateAndAdd(name: String, urlString: String, category: String, provider: String) async throws {
        var text = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.lowercased().hasPrefix("feed://") {
            text = "https://" + text.dropFirst("feed://".count)
        } else if text.lowercased().hasPrefix("feed:") {
            text = String(text.dropFirst("feed:".count))
        }
        if !text.contains("://") { text = "https://" + text }
        guard let url = URL(string: text), let host = url.host, !host.isEmpty else {
            throw FeedParserError.invalid("That does not look like a valid URL")
        }
        if sources.contains(where: { $0.url == url }) {
            throw FeedParserError.invalid("This feed is already in your list")
        }
        let parsed: ParsedFeed
        do {
            parsed = try await service.fetchFeed(url: url, sourceID: UUID())
        } catch {
            throw FeedParserError.invalid("Could not load a feed from this URL: \(FeedService.message(for: error))")
        }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let finalName = !trimmed.isEmpty ? trimmed : (parsed.title ?? host)
        store.add(name: finalName, url: url, category: category, provider: provider.trimmingCharacters(in: .whitespaces))
        commit()
        refresh()
    }

    func remove(id: UUID) {
        store.remove(id: id)
        seenStore.forget(source: id)
        items[id] = nil
        fetched[id] = nil
        errors[id] = nil
        commit()
    }

    func update(_ source: FeedSource) {
        let wasEnabled = self.source(id: source.id)?.isEnabled ?? false
        store.update(source)
        commit()
        if source.isEnabled && !wasEnabled { refresh(only: [source.id]) }
    }

    func moveProvider(_ name: String, by delta: Int) {
        store.moveProvider(name, by: delta)
        commit()
    }

    func moveProvider(_ name: String, to target: String) {
        store.moveProvider(name, to: target)
        commit()
    }

    func moveWithin(ids: [UUID], from: IndexSet, to: Int) {
        store.moveWithin(ids: ids, from: from, to: to)
        commit()
    }
}
