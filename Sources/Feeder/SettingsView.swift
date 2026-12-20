import FeederCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @State private var newName = ""
    @State private var newURL = ""
    @State private var newCategory = "News"
    @State private var newProvider = ""
    @State private var adding = false
    @State private var addError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Feeds").font(.headline)
            List {
                let providers = FeedProvider.ordered(model.sources)
                ForEach(Array(providers.enumerated()), id: \.element) { index, name in
                    let group = model.sources.filter { $0.displayProvider == name }
                    Section {
                        ForEach(group) { source in
                            SourceRow(source: source, providers: providers, model: model)
                        }
                        .onMove { model.moveWithin(ids: group.map(\.id), from: $0, to: $1) }
                    } header: {
                        HStack(spacing: 6) {
                            Text(name)
                            Spacer()
                            Button { model.moveProvider(name, by: -1) } label: { Image(systemName: "chevron.up") }
                                .disabled(index == 0)
                                .help("Move \(name) up")
                            Button { model.moveProvider(name, by: 1) } label: { Image(systemName: "chevron.down") }
                                .disabled(index == providers.count - 1)
                                .help("Move \(name) down")
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
            .frame(minHeight: 300)
            .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 8) {
                Text("Add feed").font(.headline)
                HStack {
                    TextField("Name (optional)", text: $newName).frame(width: 120)
                    TextField("https://example.com/feed.xml", text: $newURL)
                        .onSubmit(add)
                    ProviderField(provider: $newProvider, providers: FeedProvider.ordered(model.sources),
                                  placeholder: "Provider (auto)", commitOnEdit: true)
                    CategoryPicker(category: $newCategory)
                    Button(action: add) {
                        if adding { ProgressView().controlSize(.small) } else { Text("Add") }
                    }
                    .disabled(adding || newURL.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .textFieldStyle(.roundedBorder)
                if let addError {
                    Label(addError, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange)
                }
            }

            Divider()
            Picker("Refresh every", selection: $model.refreshMinutes) {
                Text("5 minutes").tag(5)
                Text("15 minutes").tag(15)
                Text("30 minutes").tag(30)
                Text("1 hour").tag(60)
            }
            .frame(width: 260)
            Picker("Keep items for", selection: $model.retentionDays) {
                ForEach(ItemRetention.choices, id: \.self) { Text("\($0) days").tag($0) }
            }
            .frame(width: 260)
            Toggle("Notify me about new items", isOn: $model.notificationsEnabled)

            Divider()
            AboutSection(feedCount: model.sources.count)
        }
        .padding(20)
        .frame(width: 700)
    }

    private func add() {
        guard !adding else { return }
        adding = true
        addError = nil
        Task {
            do {
                try await model.validateAndAdd(name: newName, urlString: newURL, category: newCategory, provider: newProvider)
                newName = ""
                newURL = ""
                newProvider = ""
            } catch {
                addError = error.localizedDescription
            }
            adding = false
        }
    }
}

private struct SourceRow: View {
    let source: FeedSource
    let providers: [String]
    let model: AppModel

    var body: some View {
        HStack(spacing: 10) {
            ColorPicker("", selection: Binding(
                get: { Color(hex: source.colorHex) },
                set: { var s = source; s.colorHex = $0.hexString; model.update(s) }
            ), supportsOpacity: false)
            .labelsHidden()
            VStack(alignment: .leading, spacing: 1) {
                TextField("Name", text: Binding(
                    get: { source.name },
                    set: { var s = source; s.name = $0; model.update(s) }
                ))
                .textFieldStyle(.plain)
                .font(.system(size: 13, weight: .medium))
                Text(source.url.absoluteString).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            ProviderField(provider: Binding(
                get: { source.displayProvider },
                set: { var s = source; s.provider = $0; model.update(s) }
            ), providers: providers, placeholder: "Provider")
            CategoryPicker(category: Binding(
                get: { source.category },
                set: { var s = source; s.category = $0; model.update(s) }
            ))
            Toggle("", isOn: Binding(
                get: { source.isEnabled },
                set: { var s = source; s.isEnabled = $0; model.update(s) }
            ))
            .labelsHidden().toggleStyle(.switch).controlSize(.small)
            Button(role: .destructive) { model.remove(id: source.id) } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .contextMenu {
            Button("Copy Feed URL") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(source.url.absoluteString, forType: .string)
            }
        }
    }
}

/// Picker of known categories plus "Custom…", which reveals a text field (applied on Return).
struct CategoryPicker: View {
    @Binding var category: String
    @State private var custom: Bool
    @State private var draft: String
    private static let customTag = "__custom__"

    init(category: Binding<String>) {
        _category = category
        let c = FeedCategory.normalize(category.wrappedValue)
        let isCustom = !(FeedCategory.known + [FeedCategory.other]).contains(c)
        _custom = State(initialValue: isCustom)
        _draft = State(initialValue: isCustom ? c : "")
    }

    var body: some View {
        HStack(spacing: 4) {
            Picker("", selection: Binding(
                get: { custom ? Self.customTag : FeedCategory.normalize(category) },
                set: { v in
                    if v == Self.customTag { custom = true } else { custom = false; category = v }
                }
            )) {
                ForEach(FeedCategory.known + [FeedCategory.other], id: \.self) { Text($0).tag($0) }
                Divider()
                Text("Custom…").tag(Self.customTag)
            }
            .labelsHidden()
            .frame(width: 110)
            if custom {
                TextField("Type", text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 90)
                    .onSubmit { category = draft }
            }
        }
    }
}


/// Provider text field with a menu of existing providers. Edits apply on Return (or live when `commitOnEdit`).
struct ProviderField: View {
    @Binding var provider: String
    let providers: [String]
    var placeholder = "Provider"
    var commitOnEdit = false
    @State private var draft = ""

    var body: some View {
        HStack(spacing: 2) {
            TextField(placeholder, text: $draft)
                .textFieldStyle(.roundedBorder)
                .frame(width: 110)
                .onSubmit { provider = draft.trimmingCharacters(in: .whitespaces) }
                .onChange(of: draft) { _, v in if commitOnEdit { provider = v } }
            Menu {
                ForEach(providers, id: \.self) { p in
                    Button(p) { draft = p; provider = p }
                }
            } label: {
                Image(systemName: "chevron.down.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 22)
            .help("Choose an existing provider")
        }
        .onAppear { draft = provider }
        .onChange(of: provider) { _, v in if v != draft { draft = v } }
    }
}

/// About: what the app is, its version, and where its data lives.
private struct AboutSection: View {
    let feedCount: Int

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "dev"
        let build = info?["CFBundleVersion"] as? String
        return build.map { "\(short) (\($0))" } ?? short
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(.tint)
                .frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("About Feeder").font(.headline)
                    Text("Version \(version)").font(.caption).foregroundStyle(.secondary)
                }
                Text("A desktop widget and menu-bar reader for RSS and Atom feeds, grouped by provider and type, with notifications for new items.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Created by Tamir Sagi, 2026").font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    Text("\(feedCount) feeds").font(.caption).foregroundStyle(.secondary)
                    Button("Show data folder") {
                        NSWorkspace.shared.activateFileViewerSelecting([AppPaths.supportDirectory.appendingPathComponent("sources.json")])
                    }
                    .buttonStyle(.link).font(.caption)
                }
            }
        }
    }
}
