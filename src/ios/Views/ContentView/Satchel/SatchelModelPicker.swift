import SwiftUI

/// The one place a model is chosen for a chat: pinned models first, in the
/// user's order, then everything else, with the chat's thinking level below.
struct SatchelModelPicker: View {
    let sessionId: String?
    /// The chat's session if it has one, or the one a send is creating right
    /// now. Never creates one: a pick on a draft is kept for the send.
    var existingSessionId: (() async -> String?)?
    /// A pick on a chat with no session yet, kept on the draft.
    var onDraftChoice: ((SessionModelSource) -> Void)?
    /// A model already picked on the draft, so its row shows the tick.
    var draftEntryId: String?

    @ObservedObject private var store = ProviderConfigStore.shared
    @ObservedObject private var models = SatchelModels.shared
    @Environment(\.dismiss) private var dismiss
    /// The id of a session a send has created for this draft.
    @State private var madeSessionId: String?
    @State private var thinkingShown: ThinkingLevel?

    private var liveSessionId: String? { sessionId ?? madeSessionId }
    private var current: ModelEntry? {
        if let entry = SatchelModels.currentEntry(for: liveSessionId) { return entry }
        guard liveSessionId == nil else { return nil }
        if let draftEntryId, let entry = store.entry(for: draftEntryId) { return entry }
        return models.startEntry()
    }

    /// Shown inside the navigation stack its presenter provides. Three
    /// things, top to bottom: the pinned models, thinking, everything else.
    var body: some View {
        List {
            pinnedSection
            thinkingSection
            // The model above plans; this one can be handed the routine
            // parts. Shown here so a second model at work is never a surprise.
            Section {
                NavigationLink {
                    SatchelModelChooser(title: "Routine Work", noneTitle: "Same as the Chat",
                                        noneDetail: "No separate model. Routine work runs on the chat's own model.",
                                        noneGroupId: nil,
                                        groupId: Binding(get: { store.defaultSubGroupId },
                                                         set: { store.defaultSubGroupId = $0 }))
                } label: {
                    LabeledContent("Routine Work") {
                        Text(verbatim: models.label(forGroup: store.defaultSubGroupId, none: "Same as the Chat"))
                    }
                }
            } footer: {
                Text("The model sub agents use for routine jobs the chat's model hands off. Applies to every chat.")
            }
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
        .satchelModelRefresh()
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
        guard let made = await existingSessionId?() else { return nil }
        madeSessionId = made
        return made
    }

    private func pick(_ entry: ModelEntry) {
        SatchelHaptics.tick()
        Task {
            if let id = liveSessionId {
                await models.select(entry, sessionId: id)
            } else if let made = await existingSessionId?() {
                madeSessionId = made
                await models.select(entry, sessionId: made)
            } else {
                // No session yet: keep the pick on the draft; the send creates it.
                onDraftChoice?(models.source(for: entry))
            }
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
        .satchelModelRefresh()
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
                    SatchelModelChooser(title: "Routine Work", noneTitle: "Same as the Chat",
                                        noneDetail: "No separate model. Routine work runs on the chat's own model.",
                                        noneGroupId: nil,
                                        groupId: Binding(get: { store.defaultSubGroupId },
                                                         set: { store.defaultSubGroupId = $0 }))
                } label: {
                    LabeledContent("Routine Work") {
                        Text(verbatim: models.label(forGroup: store.defaultSubGroupId, none: "Same as the Chat"))
                    }
                }
                NavigationLink {
                    SatchelModelChooser(title: "Hard Work", noneTitle: "Top Pinned Model",
                                        noneDetail: "Follows the first model in your pinned list.",
                                        noneGroupId: SatchelModels.groupId,
                                        groupId: Binding(get: { store.defaultPrimaryGroupId },
                                                         set: { newValue in
                                                             if newValue == SatchelModels.groupId { models.adoptAsDefault() }
                                                             store.defaultPrimaryGroupId = newValue
                                                         }))
                } label: {
                    LabeledContent("Hard Work") {
                        Text(verbatim: models.label(forGroup: store.defaultPrimaryGroupId, none: "Top Pinned Model"))
                    }
                }
            } header: {
                Text("Handed-Off Work")
            } footer: {
                Text("When a model hands part of a job to a sub agent, it can ask for a lighter model for simple, checkable work, or a stronger one for hard reasoning. These are the models it gets. Otherwise the sub agent runs on the chat's own model. Routine Work is also used to name chats and tidy voice input. A sub agent you have given its own model, in Settings under Sub Agents, always uses that.")
            }

            Section {
                let callable = store.agentLoopModelEntryIds.compactMap { store.entry(for: $0) }
                ForEach(callable) { entry in
                    Text(verbatim: entry.model.displayName)
                        .lineLimit(1)
                }
                .onDelete { offsets in
                    let gone = Set(offsets.map { callable[$0].id })
                    store.agentLoopModelEntryIds.removeAll { gone.contains($0) }
                }
                // A group added the old way still counts until it is removed.
                let groups = store.agentLoopGroupIds.compactMap { store.group(for: $0) }
                ForEach(groups) { group in
                    LabeledContent {
                        Text("Group")
                    } label: {
                        Text(verbatim: group.name)
                    }
                }
                .onDelete { offsets in
                    let gone = Set(offsets.map { groups[$0].id })
                    store.agentLoopGroupIds.removeAll { gone.contains($0) }
                }
                NavigationLink {
                    SatchelCallableModelsView()
                } label: {
                    Label(callable.isEmpty && groups.isEmpty ? "Choose Models" : "Change Models", systemImage: "plus")
                }
            } header: {
                Text("Models a Chat Can Call")
            } footer: {
                Text("A chat's model can ask one of these for a single answer in the middle of a job, mostly for something it cannot do itself, such as making an image or reading speech. It can see only the models listed here, so an empty list means it has none to call. This is separate from handing a task to a sub agent, which uses the models above. Swipe to remove.")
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
        .satchelModelRefresh()
    }
}


// MARK: - Choosing one model for a job

/// Picks one exact model where the app underneath wants a group: pinned
/// models first, then every other model by provider. The choice is stored as
/// that model's own one-model group.
struct SatchelModelChooser: View {
    let title: String
    /// The choice that names no model, such as "Auto" or "Same as the Chat".
    let noneTitle: String
    let noneDetail: String
    /// What the no-model choice stores.
    let noneGroupId: String?
    @Binding var groupId: String?
    @ObservedObject private var store = ProviderConfigStore.shared
    @ObservedObject private var models = SatchelModels.shared
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        let needle = query.trimmingCharacters(in: .whitespaces)
        let chosen = models.soloEntry(for: groupId)
        let pinned = models.pinnedEntries()
        List {
            if needle.isEmpty {
                Section {
                    row(title: noneTitle, detail: noneDetail, selected: groupId == noneGroupId) {
                        groupId = noneGroupId
                    }
                    // A group set up the old way stays chosen until changed.
                    if let groupId, groupId != noneGroupId, !SatchelModels.isSolo(groupId),
                       let group = store.group(for: groupId) {
                        row(title: group.name, detail: "A model group", selected: true) {}
                    }
                }
                if !pinned.isEmpty {
                    Section {
                        ForEach(pinned) { entry in
                            row(title: entry.model.displayName, detail: nil, selected: entry.id == chosen?.id) {
                                groupId = models.soloGroupId(for: entry)
                            }
                        }
                    } header: {
                        Text("Pinned Models")
                    }
                }
            }
            ForEach(models.sections(), id: \.provider.id) { section in
                let entries = section.entries.filter { entry in
                    (needle.isEmpty && !pinned.contains { $0.id == entry.id })
                        || (!needle.isEmpty && entry.model.displayName.localizedCaseInsensitiveContains(needle))
                }
                if !entries.isEmpty {
                    Section {
                        ForEach(entries) { entry in
                            row(title: entry.model.displayName, detail: nil, selected: entry.id == chosen?.id) {
                                groupId = models.soloGroupId(for: entry)
                            }
                        }
                    } header: {
                        Text(verbatim: section.provider.label)
                    }
                }
            }
        }
        .searchable(text: $query, prompt: "Search models")
        .navigationTitle(Text(verbatim: title))
        .navigationBarTitleDisplayMode(.inline)
        .satchelModelRefresh()
    }

    private func row(title: String, detail: String?, selected: Bool, pick: @escaping () -> Void) -> some View {
        Button {
            SatchelHaptics.tap()
            pick()
            dismiss()
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title)
                        .foregroundStyle(Color(UIColor.label))
                        .lineLimit(1)
                    if let detail {
                        Text(verbatim: detail)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}


// MARK: - Models a chat can call

/// Ticks the models a chat's own model may call for one answer. Every kind
/// of model is offered, not only ones that answer in text: image and speech
/// models are what this is mostly for.
struct SatchelCallableModelsView: View {
    @ObservedObject private var store = ProviderConfigStore.shared
    @ObservedObject private var models = SatchelModels.shared
    @State private var query = ""

    private var providers: [(provider: ProviderInstance, entries: [ModelEntry])] {
        store.instances.compactMap { instance in
            guard instance.isEnabled, instance.hasAnyCredential else { return nil }
            let entries = store.visibleEntries(for: instance.id)
                .sorted { $0.model.displayName.localizedCaseInsensitiveCompare($1.model.displayName) == .orderedAscending }
            return entries.isEmpty ? nil : (instance, entries)
        }
    }

    var body: some View {
        let needle = query.trimmingCharacters(in: .whitespaces)
        let chosen = Set(store.agentLoopModelEntryIds)
        let pinned = models.pinnedEntries()
        List {
            if needle.isEmpty, !pinned.isEmpty {
                Section {
                    ForEach(pinned) { entry in
                        row(entry, on: chosen.contains(entry.id))
                    }
                    if !pinned.allSatisfy({ chosen.contains($0.id) }) {
                        Button {
                            SatchelHaptics.tap()
                            for entry in pinned { store.addAgentLoopEntry(entry.id) }
                        } label: {
                            Label("Add All Pinned Models", systemImage: "pin")
                        }
                    }
                } header: {
                    Text("Pinned Models")
                }
            }
            ForEach(providers, id: \.provider.id) { section in
                let entries = section.entries.filter { entry in
                    (needle.isEmpty && !pinned.contains { $0.id == entry.id })
                        || (!needle.isEmpty && entry.model.displayName.localizedCaseInsensitiveContains(needle))
                }
                if !entries.isEmpty {
                    Section {
                        ForEach(entries) { entry in
                            row(entry, on: chosen.contains(entry.id))
                        }
                    } header: {
                        Text(verbatim: section.provider.label)
                    }
                }
            }
        }
        .searchable(text: $query, prompt: "Search models")
        .navigationTitle("Models a Chat Can Call")
        .navigationBarTitleDisplayMode(.inline)
        .satchelModelRefresh()
    }

    private func row(_ entry: ModelEntry, on: Bool) -> some View {
        Button {
            SatchelHaptics.tap()
            if on {
                store.agentLoopModelEntryIds.removeAll { $0 == entry.id }
            } else {
                store.addAgentLoopEntry(entry.id)
            }
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: entry.model.displayName)
                        .foregroundStyle(Color(UIColor.label))
                        .lineLimit(1)
                    SatchelModelTags(model: entry.model)
                }
                Spacer(minLength: 8)
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(on ? Color.accentColor : Color(UIColor.tertiaryLabel))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}


// MARK: - Refreshing the model lists

/// Pull down, or tap the button, to fetch every provider's models again.
/// On every screen where models are chosen or pinned.
struct SatchelModelRefresh: ViewModifier {
    @ObservedObject private var models = SatchelModels.shared

    func body(content: Content) -> some View {
        content
            .refreshable { await models.refreshAll() }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if models.isRefreshing {
                        ProgressView()
                    } else {
                        Button {
                            SatchelHaptics.tap()
                            Task { await models.refreshAll() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .accessibilityLabel(Text("Refresh Models"))
                    }
                }
            }
    }
}

extension View {
    func satchelModelRefresh() -> some View { modifier(SatchelModelRefresh()) }
}
