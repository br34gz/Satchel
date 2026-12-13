import SwiftUI

/// The one place a model is chosen for a chat: pinned models first, in the
/// user's order, then everything else, with the chat's thinking level below.
struct SatchelModelPicker: View {
    let sessionId: String?
    var ensureSessionId: (() async -> String)?

    @ObservedObject private var store = ProviderConfigStore.shared
    @ObservedObject private var models = SatchelModels.shared
    @Environment(\.dismiss) private var dismiss
    /// The chat's id once it exists. A chat not yet started gets one the
    /// first time something is chosen here.
    @State private var madeSessionId: String?
    @State private var thinkingShown: ThinkingLevel?

    private var liveSessionId: String? { sessionId ?? madeSessionId }
    private var current: ModelEntry? {
        SatchelModels.currentEntry(for: liveSessionId) ?? (liveSessionId == nil ? models.startEntry() : nil)
    }

    /// Shown inside the navigation stack its presenter provides. Three
    /// things, top to bottom: the pinned models, thinking, everything else.
    var body: some View {
        List {
            pinnedSection
            thinkingSection
            Section {
                NavigationLink {
                    SatchelAllModelsView(currentId: current?.id, title: "More Models") { entry in pick(entry) }
                } label: {
                    HStack {
                        Text("More Models")
                        Spacer()
                        Text(verbatim: allSummary)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Model")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button("Close") { dismiss() }
            }
        }
    }

    // MARK: Sections

    /// The most pinned models shown here, so thinking and More Models stay
    /// on screen. Any beyond this are at the top of More Models.
    private static let pinnedShown = 6

    @ViewBuilder
    private var pinnedSection: some View {
        let pinned = models.pinnedEntries()
        let head = Array(pinned.prefix(Self.pinnedShown))
        // The chat's own model is always in view, pinned or not.
        let extra: [ModelEntry] = current.map { now in head.contains { $0.id == now.id } ? [] : [now] } ?? []
        let rows = head + extra
        Section {
            if rows.isEmpty {
                Text("Nothing pinned yet. Open More Models and tap the pin on the ones you use.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(rows) { entry in
                    Button {
                        pick(entry)
                    } label: {
                        HStack(spacing: 10) {
                            Text(verbatim: entry.model.displayName)
                                .foregroundStyle(Color(UIColor.label))
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            if entry.id == current?.id {
                                Image(systemName: "checkmark")
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .frame(minHeight: 34)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(entry.id == current?.id ? .isSelected : [])
                }
            }
        } header: {
            Text("Pinned Models")
        } footer: {
            if pinned.count > head.count {
                Text(verbatim: "\(pinned.count - head.count) more pinned in More Models.")
            }
        }
    }

    private var allSummary: String {
        let sections = models.sections()
        let count = sections.reduce(0) { $0 + $1.entries.count }
        if sections.count == 1 { return "\(sections[0].provider.label) · \(count)" }
        return "\(sections.count) providers · \(count)"
    }

    // MARK: Thinking

    private var thinkingLevels: [ThinkingLevel] {
        guard let current else { return [.off, .low, .medium, .high] }
        return [.off] + current.selectableThinkingLevels.filter { $0 != .off }
    }

    private var thinkingNow: ThinkingLevel {
        if let thinkingShown { return thinkingShown }
        if let id = liveSessionId, let level = store.inferenceConfig(for: id)?.thinkingLevel { return level }
        return liveSessionId == nil ? models.defaultThinking : .off
    }

    /// One plain row with a menu, the same control Settings uses.
    private var thinkingSection: some View {
        let levels = thinkingLevels
        let choice = Binding<ThinkingLevel>(get: { thinkingNow }, set: { setThinking($0) })
        return Section {
            if levels.count < 2 {
                HStack {
                    Label("Thinking", systemImage: "lightbulb")
                    Spacer()
                    Text("Not on this model").foregroundStyle(.secondary)
                }
            } else {
                Picker(selection: choice) {
                    ForEach(levels, id: \.self) { level in
                        Text(verbatim: level == .off ? "Off" : level.displayName).tag(level)
                    }
                } label: {
                    Label("Thinking", systemImage: thinkingNow == .off ? "lightbulb" : "lightbulb.fill")
                }
                .pickerStyle(.menu)
            }
        } footer: {
            Text(verbatim: "For this chat. New chats start on \(models.defaultThinking == .off ? "Off" : models.defaultThinking.displayName), set in Settings.")
        }
    }

    // MARK: Actions

    private func resolvedSessionId() async -> String? {
        if let id = liveSessionId { return id }
        guard let made = await ensureSessionId?() else { return nil }
        madeSessionId = made
        return made
    }

    private func pick(_ entry: ModelEntry) {
        SatchelHaptics.tick()
        Task {
            guard let id = await resolvedSessionId() else { return }
            await models.select(entry, sessionId: id)
            dismiss()
        }
    }

    private func setThinking(_ level: ThinkingLevel) {
        SatchelHaptics.tick()
        thinkingShown = level
        Task {
            guard let id = await resolvedSessionId() else { return }
            models.setThinking(level, sessionId: id)
        }
    }
}

/// One model: a tick when it is the chat's, its name, and a pin.
struct SatchelModelRow: View {
    let entry: ModelEntry
    let isCurrent: Bool
    let showsTags: Bool
    let showsProvider: Bool
    /// Less space above and below, for the short list in a chat's picker.
    var compact: Bool = false
    /// nil where there is nothing to choose, only pins to set.
    let onPick: (() -> Void)?
    @ObservedObject private var models = SatchelModels.shared

    var body: some View {
        HStack(spacing: 10) {
            if onPick != nil {
                Image(systemName: "checkmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .opacity(isCurrent ? 1 : 0)
                    .frame(width: 20)
                    .accessibilityHidden(true)
            }
            Button {
                onPick?()
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    Text(verbatim: entry.model.displayName)
                        .foregroundStyle(Color(UIColor.label))
                        .lineLimit(1)
                    if showsProvider, let provider = ProviderConfigStore.shared.instance(for: entry.providerInstanceId) {
                        Text(verbatim: provider.label)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if showsTags { SatchelModelTags(model: entry.model) }
                }
                .frame(maxWidth: .infinity, minHeight: compact ? 30 : 36, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .disabled(onPick == nil)
            .accessibilityAddTraits(isCurrent ? .isSelected : [])
            Button {
                SatchelHaptics.tap()
                models.toggle(entry)
            } label: {
                let pinned = models.isPinned(entry)
                Image(systemName: pinned ? "pin.fill" : "pin")
                    .foregroundStyle(pinned ? Color.accentColor : Color(UIColor.tertiaryLabel))
                    .frame(width: 44, height: compact ? 34 : 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text(verbatim: (models.isPinned(entry) ? "Unpin " : "Pin ") + entry.model.displayName))
        }
        .listRowInsets(compact ? EdgeInsets(top: 2, leading: 16, bottom: 2, trailing: 8) : nil)
    }
}

/// What a model can take in: one row of pills, never more.
struct SatchelModelTags: View {
    let model: LLMModel

    var body: some View {
        HStack(spacing: 6) {
            ForEach(SatchelModels.tags(for: model), id: \.self) { tag in
                Text(verbatim: tag)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .background(Capsule().fill(Color(UIColor.tertiarySystemFill)))
            }
        }
        .frame(height: 22)
    }
}

/// Every model, by provider, with a pin on each.
struct SatchelAllModelsView: View {
    var currentId: String?
    /// nil when opened from Settings: pins can be set, nothing is chosen.
    var title: String = "All Models"
    var onPick: ((ModelEntry) -> Void)?
    @ObservedObject private var store = ProviderConfigStore.shared
    @ObservedObject private var models = SatchelModels.shared
    @State private var query = ""

    var body: some View {
        let needle = query.trimmingCharacters(in: .whitespaces)
        List {
            if onPick != nil, needle.isEmpty {
                Section {
                    NavigationLink {
                        SatchelModelsSettingsView()
                    } label: {
                        Label("Manage Pinned Models", systemImage: "pin")
                    }
                } footer: {
                    Text("Tap a model to use it in this chat. Tap its pin to keep it in the short list. Manage Pinned Models sets their order and what a new chat starts with.")
                }
            }
            ForEach(models.sections(), id: \.provider.id) { section in
                let shown = needle.isEmpty ? section.entries : section.entries.filter {
                    $0.model.displayName.localizedCaseInsensitiveContains(needle)
                        || $0.model.id.localizedCaseInsensitiveContains(needle)
                }
                if !shown.isEmpty {
                    Section {
                        ForEach(shown) { entry in
                            SatchelModelRow(entry: entry, isCurrent: entry.id == currentId,
                                            showsTags: true, showsProvider: false,
                                            onPick: handler(for: entry))
                        }
                    } header: {
                        Text(verbatim: "\(section.provider.label) · \(section.entries.count)")
                    }
                }
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: Text("Search models"))
        .navigationTitle(Text(verbatim: title))
        .navigationBarTitleDisplayMode(.inline)
    }
}

extension SatchelAllModelsView {
    fileprivate func handler(for entry: ModelEntry) -> (() -> Void)? {
        guard let onPick else { return nil }
        return { onPick(entry) }
    }
}

/// Settings: the pinned order and what a new chat starts with.
struct SatchelModelsSettingsView: View {
    @ObservedObject private var store = ProviderConfigStore.shared
    @ObservedObject private var models = SatchelModels.shared

    var body: some View {
        let pinned = models.pinnedEntries()
        List {
            Section {
                ForEach(pinned) { entry in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(verbatim: entry.model.displayName)
                            .lineLimit(1)
                        SatchelModelTags(model: entry.model)
                    }
                    .padding(.vertical, 2)
                }
                .onMove { models.move(from: $0, to: $1) }
                .onDelete { models.unpin(at: $0) }
                NavigationLink {
                    SatchelAllModelsView()
                } label: {
                    Label(pinned.isEmpty ? "Pin Models" : "Pin More Models", systemImage: "plus")
                }
            } header: {
                Text("Pinned")
            } footer: {
                Text("Pinned models come first wherever a model is chosen, in this order. Hold a row and drag to reorder. Swipe to unpin.")
            }

            Section {
                Picker("New Chats Start On", selection: $models.startOn) {
                    ForEach(SatchelModels.StartOn.allCases) { choice in
                        Text(choice.title).tag(choice)
                    }
                }
                Picker("Thinking", selection: $models.defaultThinking) {
                    Text("Off").tag(ThinkingLevel.off)
                    Text("Low").tag(ThinkingLevel.low)
                    Text("Medium").tag(ThinkingLevel.medium)
                    Text("High").tag(ThinkingLevel.high)
                }
                Toggle("If a Model Is Unavailable, Try the Next Pinned One", isOn: $models.fallsBack)
                    .disabled(pinned.count < 2 && !models.fallsBack)
            } header: {
                Text("Defaults")
            } footer: {
                Text("Thinking applies to every new chat. A model that cannot think that hard uses the nearest level it has. Changing thinking inside a chat changes that chat only. Trying the next pinned model needs at least two pinned, and applies to chats on a pinned model.")
            }

            Section {
                NavigationLink {
                    ModelGroupsView()
                } label: {
                    Label("Model Groups", systemImage: "square.stack.3d.up")
                }
            } header: {
                Text("Advanced")
            } footer: {
                Text("Groups share work across several models, and hold the models used for voice. Most people never need them.")
            }
        }
        .navigationTitle("Models")
        .navigationBarTitleDisplayMode(.inline)
    }
}
