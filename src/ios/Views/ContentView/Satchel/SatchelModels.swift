import SwiftUI

/// Pinned models and the defaults for new chats.
///
/// A pinned model is one the user keeps at the top of every place a model is
/// chosen, in an order they set. The same order is the order models are tried
/// in when one is unavailable, if that option is on. Model groups, which the
/// app is built on, stay underneath: with the fallback option on, the pinned
/// list is mirrored into one group so the existing failover does the work.
@MainActor
final class SatchelModels: ObservableObject {
    static let shared = SatchelModels()

    /// The group the pinned list is mirrored into for failover.
    static let groupId = "satchel-pinned"

    enum StartOn: String, CaseIterable, Identifiable {
        case lastUsed, topPinned
        var id: String { rawValue }
        var title: String { self == .lastUsed ? "Last used" : "Top pinned" }
    }

    private enum Key {
        static let pinned = "satchel.models.pinned"
        static let startOn = "satchel.models.startOn"
        static let thinking = "satchel.models.thinking"
        static let fallsBack = "satchel.models.fallsBack"
        static let lastUsed = "satchel.models.lastUsed"
    }

    @Published private(set) var pinned: [String]
    @Published var startOn: StartOn {
        didSet { UserDefaults.standard.set(startOn.rawValue, forKey: Key.startOn) }
    }
    /// The thinking level a new chat starts on.
    @Published var defaultThinking: ThinkingLevel {
        didSet { UserDefaults.standard.set(defaultThinking.rawValue, forKey: Key.thinking) }
    }
    /// When a model is unavailable, try the next pinned one.
    @Published var fallsBack: Bool {
        didSet {
            UserDefaults.standard.set(fallsBack, forKey: Key.fallsBack)
            syncGroup()
        }
    }

    private init() {
        let defaults = UserDefaults.standard
        pinned = defaults.stringArray(forKey: Key.pinned) ?? []
        startOn = StartOn(rawValue: defaults.string(forKey: Key.startOn) ?? "") ?? .lastUsed
        defaultThinking = ThinkingLevel(rawValue: defaults.string(forKey: Key.thinking) ?? "") ?? .off
        fallsBack = defaults.bool(forKey: Key.fallsBack)
    }

    // MARK: Where a new chat starts

    /// The model last chosen or started on, if it can still be used.
    var lastUsedEntry: ModelEntry? {
        guard let id = UserDefaults.standard.string(forKey: Key.lastUsed),
              let entry = ProviderConfigStore.shared.entry(for: id), Self.isUsable(entry) else { return nil }
        return entry
    }

    func noteUsed(_ entry: ModelEntry) {
        UserDefaults.standard.set(entry.id, forKey: Key.lastUsed)
    }

    /// The model a chat not yet started will begin on, as far as is known
    /// without looking through old chats.
    func startEntry() -> ModelEntry? {
        let top = pinnedEntries().first
        return startOn == .lastUsed ? (lastUsedEntry ?? top) : (top ?? lastUsedEntry)
    }

    // MARK: Pins

    func isPinned(_ entry: ModelEntry) -> Bool { pinned.contains(entry.id) }

    func toggle(_ entry: ModelEntry) {
        if let index = pinned.firstIndex(of: entry.id) {
            pinned.remove(at: index)
        } else {
            pinned.append(entry.id)
        }
        save()
    }

    /// Pins several models at once, in the order given, after any already
    /// pinned. Used when models are chosen while setting the app up.
    func pin(_ ids: [String]) {
        let fresh = ids.filter { !pinned.contains($0) }
        guard !fresh.isEmpty else { return }
        pinned.append(contentsOf: fresh)
        save()
    }

    /// Makes sure the group that mirrors the pinned list exists, and that the
    /// parts of the app still built on groups (sub agents, scheduled tasks,
    /// "is the app set up yet") use it when they have nothing else.
    func adoptAsDefault() {
        let store = ProviderConfigStore.shared
        if store.group(for: Self.groupId) == nil {
            store.addGroup(ModelGroup(id: Self.groupId, name: "Pinned",
                                      memberEntryIds: pinnedEntries().map(\.id), strategy: .fallback))
        }
        if store.defaultPrimaryGroupId == nil {
            store.defaultPrimaryGroupId = Self.groupId
        }
    }

    // MARK: Fetching the providers' lists again

    /// True while the providers are being asked for their models.
    @Published private(set) var isRefreshing = false

    /// Asks every signed-in provider for its current list of models, so a
    /// model a provider has just added can be found without a trip to the
    /// provider's own screen.
    func refreshAll() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        let store = ProviderConfigStore.shared
        for instance in store.instances where instance.isEnabled && instance.hasAnyCredential {
            _ = await store.refreshModels(for: instance, caller: "satchel(model lists)")
        }
        syncGroup()
    }

    // MARK: One model where the app wants a group
    //
    // Sub agents, delegated work, titles and voice tidying are all built on
    // groups. To let one exact model be chosen for them, each such model gets
    // a group of its own, holding only it. These are kept out of the Model
    // Groups screen: the user chose a model, not a group.

    static let soloPrefix = "satchel-model-"

    static func isSolo(_ groupId: String) -> Bool { groupId.hasPrefix(soloPrefix) }

    /// The one-model group for `entry`, made if it is not there yet.
    func soloGroupId(for entry: ModelEntry) -> String {
        let id = Self.soloPrefix + entry.id
        let store = ProviderConfigStore.shared
        if store.group(for: id) == nil {
            store.addGroup(ModelGroup(id: id, name: entry.model.displayName,
                                      memberEntryIds: [entry.id], strategy: .fallback))
        }
        return id
    }

    /// The model a group id stands for, when it is a one-model group.
    func soloEntry(for groupId: String?) -> ModelEntry? {
        guard let groupId, Self.isSolo(groupId),
              let member = ProviderConfigStore.shared.group(for: groupId)?.memberEntryIds.first else { return nil }
        return ProviderConfigStore.shared.entry(for: member)
    }

    /// What to call a group choice in a settings row.
    func label(forGroup groupId: String?, none: String) -> String {
        guard let groupId else { return none }
        if let entry = soloEntry(for: groupId) { return entry.model.displayName }
        if groupId == Self.groupId { return "Top Pinned Model" }
        return ProviderConfigStore.shared.group(for: groupId)?.name ?? none
    }

    func move(from source: IndexSet, to destination: Int) {
        var shown = pinnedEntries().map(\.id)
        shown.move(fromOffsets: source, toOffset: destination)
        // Pins whose model is not on this device right now keep their place
        // at the end, so they return if the provider comes back.
        pinned = shown + pinned.filter { !shown.contains($0) }
        save()
    }

    func unpin(at offsets: IndexSet) {
        let shown = pinnedEntries().map(\.id)
        let gone = Set(offsets.map { shown[$0] })
        pinned.removeAll { gone.contains($0) }
        save()
    }

    /// The pinned models that can be used now, in the user's order.
    func pinnedEntries() -> [ModelEntry] {
        let store = ProviderConfigStore.shared
        return pinned.compactMap { store.entry(for: $0) }.filter { Self.isUsable($0) }
    }

    private func save() {
        UserDefaults.standard.set(pinned, forKey: Key.pinned)
        syncGroup()
    }

    // MARK: Every model

    /// A model the agent can talk to: visible, on a provider that is switched
    /// on and signed in, and answering in text.
    static func isUsable(_ entry: ModelEntry) -> Bool {
        guard !entry.isHidden,
              let instance = ProviderConfigStore.shared.instance(for: entry.providerInstanceId),
              instance.isEnabled, instance.hasAnyCredential else { return false }
        return answersInText(entry.model)
    }

    static func answersInText(_ model: LLMModel) -> Bool {
        let produced: ModelModality = [.imageOutput, .audioOutput, .videoOutput]
        if let override = model.modalityOverride, !override.isDisjoint(with: produced) { return false }
        return model.capabilities.supportedModalities.isDisjoint(with: produced)
    }

    /// Every usable model, by provider, each provider's models A to Z.
    func sections() -> [(provider: ProviderInstance, entries: [ModelEntry])] {
        let store = ProviderConfigStore.shared
        return store.instances.compactMap { instance in
            guard instance.isEnabled, instance.hasAnyCredential else { return nil }
            let entries = store.visibleEntries(for: instance.id)
                .filter { Self.answersInText($0.model) }
                .sorted { $0.model.displayName.localizedCaseInsensitiveCompare($1.model.displayName) == .orderedAscending }
            return entries.isEmpty ? nil : (instance, entries)
        }
    }

    /// What a model can take in, as at most three short labels.
    static func tags(for model: LLMModel) -> [String] {
        let takes = model.capabilities.supportedModalities
        var tags: [String] = []
        if takes.contains(.imageInput) { tags.append("Images") }
        if takes.contains(.pdfInput) { tags.append("PDF") }
        if takes.contains(.videoInput) { tags.append("Video") }
        if takes.contains(.audioInput) { tags.append("Audio") }
        if tags.isEmpty { tags.append("Text") }
        return Array(tags.prefix(3))
    }

    // MARK: Choosing

    /// How a chat is tied to `entry`: through the pinned group when failover
    /// is on and the model is pinned, directly otherwise.
    func source(for entry: ModelEntry) -> SessionModelSource {
        if fallsBack, isPinned(entry), ProviderConfigStore.shared.group(for: Self.groupId) != nil {
            return .group(groupId: Self.groupId, resolvedEntryId: entry.id)
        }
        return .directEntry(modelEntryId: entry.id)
    }

    /// `level` as near as `entry` can do it: the level itself, else the
    /// highest it has below that, else the lowest it has.
    static func nearest(_ level: ThinkingLevel, for entry: ModelEntry) -> ThinkingLevel {
        guard level != .off else { return .off }
        let levels = entry.selectableThinkingLevels.filter { $0 != .off }
        guard !levels.isEmpty else { return .off }
        if levels.contains(level) { return level }
        return levels.last(where: { $0 <= level }) ?? levels[0]
    }

    /// Puts chat `sessionId` on `entry`. The chat keeps the thinking level it
    /// had, as near as the new model can do it.
    func select(_ entry: ModelEntry, sessionId: String) async {
        let store = ProviderConfigStore.shared
        let existing = store.binding(for: sessionId)
        store.setBinding(SessionModelBinding(sessionId: sessionId,
                                             primarySource: source(for: entry),
                                             subModelSource: existing?.subModelSource),
                         for: sessionId)
        let had: ThinkingLevel? = store.inferenceConfig(for: sessionId)?.thinkingLevel
        var config = store.inferenceConfig(for: sessionId) ?? SessionInferenceConfig()
        config.thinkingLevel = Self.nearest(had ?? defaultThinking, for: entry)
        store.setInferenceConfig(config, for: sessionId)
        noteUsed(entry)
        NotificationCenter.default.post(name: .sessionModelBindingChanged, object: nil,
                                        userInfo: ["sessionId": sessionId])
        await ChatStore.shared.updateSessionModelId(sessionId, modelId: entry.model.id)
    }

    func setThinking(_ level: ThinkingLevel, sessionId: String) {
        let store = ProviderConfigStore.shared
        var config = store.inferenceConfig(for: sessionId) ?? SessionInferenceConfig()
        config.thinkingLevel = level
        store.setInferenceConfig(config, for: sessionId)
        NotificationCenter.default.post(name: .sessionModelBindingChanged, object: nil,
                                        userInfo: ["sessionId": sessionId])
    }

    /// The model a chat is on now.
    static func currentEntry(for sessionId: String?) -> ModelEntry? {
        let store = ProviderConfigStore.shared
        guard let sessionId, let binding = store.binding(for: sessionId) else { return nil }
        switch binding.primarySource {
        case .directEntry(let id, _): return store.entry(for: id)
        case .group(_, let id): return store.entry(for: id)
        }
    }

    // MARK: The group underneath

    /// Keeps the failover group equal to the pinned list. It is made when
    /// failover is first switched on, and kept after that so chats tied to it
    /// are never left pointing at nothing.
    private func syncGroup() {
        let store = ProviderConfigStore.shared
        let ids = pinnedEntries().map(\.id)
        if var group = store.group(for: Self.groupId) {
            guard group.memberEntryIds != ids else { return }
            group.memberEntryIds = ids
            store.updateGroup(group)
        } else if fallsBack, !ids.isEmpty {
            store.addGroup(ModelGroup(id: Self.groupId, name: "Pinned", memberEntryIds: ids, strategy: .fallback))
        }
    }
}
