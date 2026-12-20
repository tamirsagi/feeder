import FeederCore
import SwiftUI

/// The feed UI shared by the desktop widget and the menu bar popover.
struct FeedView: View {
    @ObservedObject var model: AppModel
    var footer: AnyView? = nil

    private let perSectionInAll = 5
    /// "provider|type" sections expanded in place by "Show N more".
    @State private var expanded: Set<String> = []

    var body: some View {
        VStack(spacing: 0) {
            header
            chips
            Divider().opacity(0.4)
            content
            if let footer {
                Divider().opacity(0.4)
                footer
            }
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Feeder").font(.system(size: 17, weight: .bold, design: .rounded))
                TimelineView(.periodic(from: .now, by: 30)) { _ in
                    Text(updatedText).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button { model.markAllRead() } label: {
                Image(systemName: "checkmark.circle")
            }
            .help("Mark \(model.scopeDescription) as read")
            .disabled(model.scopeUnread == 0)
            Button { model.refresh() } label: {
                SpinningIcon(systemName: "arrow.clockwise", spinning: model.isLoading)
            }
            .help("Refresh")
        }
        .buttonStyle(.plain)
        .font(.system(size: 14, weight: .medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 8)
    }

    private var updatedText: String {
        guard let d = model.lastUpdated else { return model.isLoading ? "Loading…" : "Not updated yet" }
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        return "Updated " + f.localizedString(for: d, relativeTo: Date())
    }

    // MARK: Chips

    private var chips: some View {
        VStack(spacing: 0) {
            ChipRow {
                ForEach(model.providers, id: \.self) { p in
                    Chip(title: p, color: model.color(of: p), unread: model.unreadCount(provider: p),
                         selected: model.selectedProvider == p, openIncidents: model.openIncidents(provider: p)) {
                        model.select(provider: p)
                    }
                    .contextMenu {
                        Button("Mark All \(p) as Read") { model.markAllRead(provider: p) }
                            .disabled(model.unreadCount(provider: p) == 0)
                    }
                    // Drag a provider chip onto another to reorder (saved, same order as Settings).
                    .draggable(p)
                    .dropDestination(for: String.self) { names, _ in
                        guard let name = names.first, model.providers.contains(name), name != p else { return false }
                        withAnimation(.easeInOut(duration: 0.2)) { model.moveProvider(name, to: p) }
                        return true
                    }
                }
            }
            if let p = model.selectedProvider {
                ChipRow {
                    Chip(title: "All", color: nil, unread: model.unreadCount(provider: p),
                         selected: model.selectedType == nil, small: true) {
                        model.select(provider: p)
                    }
                    ForEach(model.types(of: p), id: \.self) { t in
                        Chip(title: t, color: nil, unread: model.unreadCount(provider: p, type: t),
                             selected: model.selectedType == t, small: true,
                             openIncidents: model.openIncidents(provider: p, type: t)) {
                            model.select(provider: p, type: t)
                        }
                    }
                }
            }
        }
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        if model.enabledSources.isEmpty {
            EmptyState(icon: "tray", title: "No feeds enabled", message: "Add or enable a feed in Settings.")
        } else if let p = model.selectedProvider, let t = model.selectedType {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    typeBody(provider: p, type: t, limit: nil)
                }
                .padding(.vertical, 6)
            }
        } else if let p = model.selectedProvider {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    providerSections(p)
                }
                .padding(.bottom, 8)
            }
        }
    }

    @ViewBuilder private func providerSections(_ provider: String) -> some View {
        ForEach(model.types(of: provider), id: \.self) { type in
            TypeHeader(name: type, unread: model.unreadCount(provider: provider, type: type))
            typeBody(provider: provider, type: type, limit: perSectionInAll)
        }
    }

    private func sectionKey(_ provider: String, _ type: String) -> String { "\(provider)|\(type)" }

    /// Items of one provider+type. Releases from several sources get one sub-section per source
    /// (different projects' versions don't mix); other types are merged newest first, with source tags.
    @ViewBuilder private func typeBody(provider: String, type: String, limit: Int?) -> some View {
        let srcs = model.sources(provider: provider, type: type)
        ForEach(srcs.filter { model.errors[$0.id] != nil }) { s in
            ErrorRow(message: srcs.count > 1 ? "\(s.name): \(model.errors[s.id] ?? "")" : (model.errors[s.id] ?? "")) {
                model.refresh(only: [s.id])
            }
        }
        if FeedCategory.normalize(type) == "Releases" && srcs.count > 1 {
            ForEach(srcs) { s in
                SourceHeader(name: s.name, color: Color(hex: s.colorHex), unread: model.unreadCount(for: s.id))
                let entries = (model.items[s.id] ?? [])
                    .sorted { ($0.published ?? .distantPast) > ($1.published ?? .distantPast) }
                    .map { (item: $0, source: s) }
                itemList(entries, key: "\(sectionKey(provider, type))|\(s.id)", limit: limit,
                         tagged: false, hasError: model.errors[s.id] != nil, accent: Color(hex: s.colorHex))
            }
        } else {
            itemList(model.mergedItems(provider: provider, type: type), key: sectionKey(provider, type), limit: limit,
                     tagged: srcs.count > 1, hasError: srcs.contains { model.errors[$0.id] != nil },
                     accent: model.color(of: provider))
        }
    }

    @ViewBuilder private func itemList(_ entries: [(item: FeedItem, source: FeedSource)], key: String, limit: Int?,
                                       tagged: Bool, hasError: Bool, accent: Color) -> some View {
        if entries.isEmpty && !hasError {
            Text(model.isLoading ? "Loading…" : "No items")
                .font(.callout).foregroundStyle(.secondary)
                .padding(.horizontal, 16).padding(.vertical, 8)
        }
        let isExpanded = expanded.contains(key)
        let shown = (limit == nil || isExpanded) ? entries : Array(entries.prefix(limit!))
        // Timeline: a day header whenever the day changes (lists are newest first).
        let now = Date()
        let labels = shown.map { Timeline.label(for: $0.item.published, now: now) }
        ForEach(Array(shown.enumerated()), id: \.element.item.id) { i, entry in
            if i == 0 || labels[i] != labels[i - 1] {
                DayHeader(title: labels[i])
            }
            ItemRow(item: entry.item, color: Color(hex: entry.source.colorHex), isRead: model.isRead(entry.item),
                    tag: tagged ? entry.source.name : nil, incident: model.incident(entry.item, source: entry.source),
                    model: model)
        }
        if let limit, entries.count > limit {
            // Expand in place: the section stays under its header instead of switching to a single list.
            Button(isExpanded ? "Show less" : "Show \(entries.count - limit) more") {
                withAnimation(.easeInOut(duration: 0.2)) {
                    if isExpanded { expanded.remove(key) } else { expanded.insert(key) }
                }
            }
                .buttonStyle(.plain)
                .font(.caption.weight(.medium))
                .foregroundStyle(accent)
                .padding(.horizontal, 16).padding(.vertical, 4)
        }
    }
}

/// Sub-header for one source inside a Releases section.
private struct SourceHeader: View {
    let name: String
    let color: Color
    let unread: Int

    var body: some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 1.5).fill(color).frame(width: 3, height: 12)
            Text(name).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
            if unread > 0 {
                Text("\(unread)").font(.caption2.weight(.semibold)).foregroundStyle(color)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 1)
    }
}

// MARK: - Components

private struct Chip: View {
    let title: String
    let color: Color?
    let unread: Int
    let selected: Bool
    var small = false
    /// Unresolved status incidents: shown as a red warning badge.
    var openIncidents = 0
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let color { Circle().fill(color).frame(width: 7, height: 7) }
                Text(title).lineLimit(1)
                if openIncidents > 0 {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: small ? 9 : 10, weight: .bold))
                        .foregroundStyle(.red)
                        .help(openIncidents == 1 ? "1 open incident" : "\(openIncidents) open incidents")
                }
                if unread > 0 {
                    Text("\(unread)")
                        .font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Capsule().fill((color ?? .accentColor).opacity(selected ? 0.9 : 0.25)))
                        .foregroundStyle(selected ? Color.white : Color.primary)
                }
            }
            .font(.system(size: small ? 11 : 12, weight: .medium))
            .padding(.horizontal, 10).padding(.vertical, small ? 3 : 5)
            .background(Capsule().fill(selected ? Color.primary.opacity(0.14) : Color.primary.opacity(0.05)))
            .overlay(Capsule().strokeBorder(selected ? (color ?? .accentColor).opacity(0.6) : .clear, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// Horizontally scrollable row with trailing room and a fade so the last chip is never clipped.
/// A plain mouse wheel (vertical only) scrolls it sideways; trackpad swipes work in either direction.
private struct ChipRow<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HorizontalWheelScroll {
            HStack(spacing: 6) { content }
                .padding(.leading, 16)
                .padding(.trailing, 32)
                .padding(.vertical, 4)
                .fixedSize()
        }
        .mask(
            HStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 20)
            }
        )
    }
}

/// AppKit-backed horizontal scroller: SwiftUI's horizontal ScrollView ignores vertical mouse-wheel input on macOS.
private struct HorizontalWheelScroll<Content: View>: NSViewRepresentable {
    @ViewBuilder let content: Content

    final class Coordinator {
        let host = NSHostingController(rootView: AnyView(EmptyView()))
        init() { host.sizingOptions = [] }

        /// SwiftUI's own measurement of the chips (NSHostingView.fittingSize is zero once sizingOptions is empty).
        func contentSize() -> CGSize {
            host.sizeThatFits(in: CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude))
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WheelScrollView {
        let scroll = WheelScrollView()
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        scroll.hasVerticalScroller = false
        scroll.horizontalScrollElasticity = .allowed
        scroll.verticalScrollElasticity = .none
        scroll.documentView = context.coordinator.host.view
        return scroll
    }

    func updateNSView(_ scroll: WheelScrollView, context: Context) {
        let c = context.coordinator
        c.host.rootView = AnyView(content)
        c.host.view.setFrameSize(c.contentSize())
        scroll.clampOffset()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: WheelScrollView, context: Context) -> CGSize? {
        let c = context.coordinator
        c.host.rootView = AnyView(content)
        return CGSize(width: proposal.width ?? 300, height: c.contentSize().height)
    }
}

private final class WheelScrollView: NSScrollView {
    override func scrollWheel(with event: NSEvent) {
        // Mostly-horizontal input (trackpad swipe, Shift+wheel, tilt wheel): native handling.
        if abs(event.scrollingDeltaX) >= abs(event.scrollingDeltaY) {
            super.scrollWheel(with: event)
            return
        }
        // Mostly-vertical input: scroll sideways. Line-based mouse wheels get a larger step.
        let step = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 12
        scrollHorizontally(to: contentView.bounds.origin.x - step)
    }

    func clampOffset() {
        scrollHorizontally(to: contentView.bounds.origin.x)
    }

    private func scrollHorizontally(to x: CGFloat) {
        guard let doc = documentView else { return }
        let maxX = max(0, doc.frame.width - contentView.bounds.width)
        let clamped = min(max(0, x), maxX)
        guard clamped != contentView.bounds.origin.x else { return }
        contentView.scroll(to: NSPoint(x: clamped, y: contentView.bounds.origin.y))
        reflectScrolledClipView(contentView)
    }
}

private struct TypeHeader: View {
    let name: String
    let unread: Int

    var body: some View {
        HStack {
            Text(name.uppercased())
                .font(.system(size: 10, weight: .bold)).tracking(0.8)
                .foregroundStyle(.secondary)
            if unread > 0 { Text("\(unread)").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary) }
            Spacer()
        }
        .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 2)
    }
}

/// Day header in the item timeline ("Today", "Yesterday", "Mon, Dec 15").
private struct DayHeader: View {
    let title: String

    var body: some View {
        HStack(spacing: 6) {
            Text(title).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.tertiary)
            Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1)
        }
        .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 1)
    }
}

private struct ItemRow: View {
    let item: FeedItem
    let color: Color
    let isRead: Bool
    var tag: String? = nil
    var incident: IncidentState? = nil
    let model: AppModel
    @State private var hovering = false

    var body: some View {
        Button { model.open(item) } label: {
            HStack(alignment: .top, spacing: 8) {
                Circle().fill(isRead ? .clear : color).frame(width: 7, height: 7).padding(.top, 5)
                VStack(alignment: .leading, spacing: 3) {
                    Text(ReleaseTitle.display(item.title))
                        .font(.system(size: 13, weight: isRead ? .regular : .semibold))
                        .foregroundStyle(isRead ? .secondary : .primary)
                        .lineLimit(2)
                    if !item.summary.isEmpty && item.summary != item.title {
                        Text(item.summary).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(2)
                    }
                    let meta = [tag, item.published.map(Self.relative)].compactMap { $0 }.joined(separator: " · ")
                    if incident != nil || !meta.isEmpty {
                        HStack(spacing: 6) {
                            if let incident { IncidentBadge(state: incident) }
                            if !meta.isEmpty { Text(meta).font(.caption2).foregroundStyle(.tertiary) }
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(hovering ? 0.07 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6)
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Open") { model.open(item) }
            Button("Copy Link") {
                if let l = item.link {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(l.absoluteString, forType: .string)
                }
            }.disabled(item.link == nil)
            Button(isRead ? "Mark as Unread" : "Mark as Read") { model.setRead([item], read: !isRead) }
        }
    }

    private static let formatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        return f
    }()

    static func relative(_ d: Date) -> String { formatter.localizedString(for: d, relativeTo: Date()) }
}

/// Status-page incident state: red while open, green once resolved, blue for maintenance.
private struct IncidentBadge: View {
    let state: IncidentState

    private var color: Color {
        if state.isOpen { return .red }
        if state.isMaintenance { return state == .completed ? .green : .blue }
        return state == .postmortem ? .gray : .green
    }

    var body: some View {
        Text(state.label)
            .font(.system(size: 9.5, weight: .bold))
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(Capsule().fill(color.opacity(state.isOpen ? 0.9 : 0.18)))
            .foregroundStyle(state.isOpen ? Color.white : color)
    }
}

private struct ErrorRow: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(message).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            Spacer()
            Button("Retry", action: retry).buttonStyle(.link).font(.caption)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.12)))
        .padding(.horizontal, 16).padding(.vertical, 4)
    }
}

private struct EmptyState: View {
    let icon: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 6) {
            Spacer()
            Image(systemName: icon).font(.system(size: 30)).foregroundStyle(.tertiary)
            Text(title).font(.headline)
            Text(message).font(.callout).foregroundStyle(.secondary)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}

private struct SpinningIcon: View {
    let systemName: String
    let spinning: Bool
    @State private var angle = 0.0

    var body: some View {
        Image(systemName: systemName)
            .rotationEffect(.degrees(angle))
            .onAppear {
                if spinning { withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) { angle = 360 } }
            }
            .onChange(of: spinning) { _, on in
                if on {
                    withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) { angle = 360 }
                } else {
                    withAnimation(.default) { angle = 0 }
                }
            }
    }
}
