//
//  SatchelBrowserExtras.swift
//  Satchel
//
//  What ties the browser to the chats: asking a model about the page on
//  screen, seeing and taking over the tabs chats have open, and add-ons,
//  the small scripts and styles a model can build for pages you visit.
//

import SwiftUI
import UIKit
import WebKit

// MARK: - Model names

/// The full name of the model a chat uses, as the composer's picker shows it.
/// The browser always names the exact model: "Free" and the version are the
/// part that says how capable the thing driving a tab is.
@MainActor
enum SatchelModelName {
    static func full(for sessionId: String?, store: ProviderConfigStore = .shared) -> String {
        let display = SessionModelDisplay(store: store, draftGroupId: nil)
        return display.resolvedDetail(for: sessionId)?.modelName ?? display.displayName(for: sessionId)
    }
}

// MARK: - Ask about this page

/// A message for a chat, staged from outside it. The app opens the chat (a
/// new one when `sessionId` is nil) with this in its composer, ready to send.
struct SatchelAskRequest {
    let sessionId: String?
    let text: String
    let attachments: [InputAttachment]
}

extension Notification.Name {
    static let satchelAskInChat = Notification.Name("satchelAskInChat")
}

/// Compose a question about the page on screen. It goes to a chat's composer
/// with a picture of the page attached, and the chat's own model answers it.
struct SatchelAskView: View {
    @ObservedObject var manager: BrowserUseManager
    @ObservedObject private var providers = ProviderConfigStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var message = ""
    @State private var includePicture = true
    @State private var includeText = false
    @State private var askToOpen = true
    @State private var chats: [ChatSession] = []
    /// The chat to send to; nil is a new chat.
    @State private var targetId: String?
    @State private var showModelPicker = false
    @State private var isPreparing = false
    @FocusState private var messageFocused: Bool

    private var modelName: String { SatchelModelName.full(for: targetId, store: providers) }

    /// The chat an artifact page belongs to, read from its address.
    private var owningChatId: String? {
        guard let url = URL(string: manager.currentURL), url.scheme == "minis", url.host == "session" else { return nil }
        return url.pathComponents.dropFirst().first
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("What do you want to ask or change?", text: $message, axis: .vertical)
                        .lineLimit(3...8)
                        .focused($messageFocused)
                }

                Section {
                    Picker("Send to", selection: $targetId) {
                        Text("New chat").tag(String?.none)
                        ForEach(chats) { chat in
                            Text(verbatim: chat.title ?? "Untitled chat").tag(String?.some(chat.id))
                        }
                    }
                    Button {
                        showModelPicker = true
                    } label: {
                        HStack {
                            Text("Model")
                                .foregroundStyle(Color(UIColor.label))
                            Spacer()
                            Text(verbatim: modelName)
                                .foregroundStyle(Color(UIColor.secondaryLabel))
                                .lineLimit(1)
                            if targetId != nil {
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Color(UIColor.tertiaryLabel))
                            }
                        }
                    }
                    .disabled(targetId == nil)
                } footer: {
                    Text(targetId == nil
                         ? "A new chat starts with your default model. You can change it in the chat before sending."
                         : "This is the model that chat uses. Changing it here changes it for the chat.")
                }

                Section {
                    Toggle("Attach a Picture of the Page", isOn: $includePicture)
                    Toggle("Include the Page's Text", isOn: $includeText)
                    Toggle(isOn: $askToOpen) {
                        Text(verbatim: "Ask \(modelName) to Open This Page")
                    }
                } footer: {
                    Text("With the last switch on, the model is given the address and opens the page in a tab of its own, signed in as you are. It never takes control of your tabs.")
                }
            }
            .navigationTitle("Ask About This Page")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Continue in Chat") { prepare() }
                        .disabled(isPreparing)
                }
            }
            .task {
                let recent = await ChatStore.shared.listSessions(limit: 30)
                chats = recent
                if targetId == nil, let owner = owningChatId, recent.contains(where: { $0.id == owner }) {
                    targetId = owner
                }
                messageFocused = true
            }
            .sheet(isPresented: $showModelPicker) {
                NavigationStack {
                    SessionModelPicker(sessionId: targetId)
                }
                .presentationDetents([.large])
            }
        }
    }

    /// Gathers the picture and text, then hands the lot to the chat.
    private func prepare() {
        isPreparing = true
        let web = manager.webView
        let target = targetId
        let address = addressForModel(target: target)
        let title = manager.pageTitle
        let question = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let wantsPicture = includePicture
        let wantsText = includeText
        let wantsOpen = askToOpen
        Task { @MainActor in
            var attachments: [InputAttachment] = []
            if wantsPicture, let image = await Self.picture(of: web),
               let data = image.jpegData(compressionQuality: 0.85) {
                let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                    .appendingPathComponent("SatchelAsk", isDirectory: true)
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let file = folder.appendingPathComponent("\(UUID().uuidString.prefix(8))_page.jpg")
                if (try? data.write(to: file)) != nil {
                    attachments.append(InputAttachment(fileName: "page.jpg", cacheURL: file, kind: .image))
                }
            }
            var text = question
            if !text.isEmpty { text += "\n\n" }
            text += "Page: " + (title.isEmpty ? address : "\(title) (\(address))")
            if wantsOpen {
                text += "\nOpen it in your browser if you need to look at it or try it."
            }
            if wantsText, let body = await Self.text(of: web) {
                let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    text += "\n\nText on the page:\n" + String(trimmed.prefix(6000))
                }
            }
            dismiss()
            NotificationCenter.default.post(
                name: .satchelAskInChat,
                object: SatchelAskRequest(sessionId: target, text: text, attachments: attachments))
        }
    }

    /// The page's address as the receiving chat should be given it: a file
    /// from that same chat in its own short form, anything else as it is.
    private func addressForModel(target: String?) -> String {
        let current = manager.currentURL
        guard let url = URL(string: current), url.scheme == "minis", url.host == "session" else { return current }
        let parts = Array(url.pathComponents.dropFirst())
        guard parts.count >= 3, parts[0] == target else { return current }
        return "minis://" + parts.dropFirst().joined(separator: "/")
    }

    private static func picture(of web: WKWebView) async -> UIImage? {
        await withCheckedContinuation { continuation in
            web.takeSnapshot(with: nil) { image, _ in
                continuation.resume(returning: image)
            }
        }
    }

    private static func text(of web: WKWebView) async -> String? {
        await withCheckedContinuation { continuation in
            web.evaluateJavaScript("document.body ? document.body.innerText : ''") { result, _ in
                continuation.resume(returning: result as? String)
            }
        }
    }
}

// MARK: - Tabs that chats have open

/// Under the user's own tabs: each chat that has a browser open, with the
/// model it is using, and its tabs. Tapping one shows it live.
struct SatchelChatTabsSection: View {
    let own: BrowserTabPool
    @ObservedObject private var providers = ProviderConfigStore.shared
    @State private var pools: [BrowserTabPool] = []
    @State private var titles: [String: String] = [:]
    @State private var watching: Watch?

    struct Watch: Identifiable {
        let id = UUID()
        let pool: BrowserTabPool
        let title: String
    }

    private static let columns = [GridItem(.adaptive(minimum: 150, maximum: 240), spacing: 14)]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(pools.indices, id: \.self) { index in
                group(pools[index])
            }
            if !pools.isEmpty {
                Text("Tabs under a chat were opened by that chat, using the model shown. A model works only in tabs of its own, never in yours.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear { refresh() }
        .sheet(item: $watching) { watch in
            SatchelWatchView(pool: watch.pool, chatTitle: watch.title)
        }
    }

    private func refresh() {
        let found = BrowserTabPoolRegistry.shared.livePools().filter { pool in
            pool !== own && pool.sessionId != nil && !pool.tabs.isEmpty
        }
        pools = found
        let ids = found.compactMap(\.sessionId)
        Task { @MainActor in
            for id in ids {
                if let chat = await ChatStore.shared.getSession(id) {
                    titles[id] = chat.title ?? "Untitled chat"
                }
            }
        }
    }

    private func group(_ pool: BrowserTabPool) -> some View {
        let sessionId = pool.sessionId
        let title = sessionId.flatMap { titles[$0] } ?? "Chat"
        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color(UIColor.label))
                    .lineLimit(1)
                Text(verbatim: SatchelModelName.full(for: sessionId, store: providers))
                    .font(.system(size: 12))
                    .foregroundStyle(Color(UIColor.secondaryLabel))
                    .lineLimit(1)
            }
            LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 18) {
                ForEach(pool.tabs) { tab in
                    card(tab, in: pool, chatTitle: title)
                }
            }
        }
    }

    private func card(_ tab: BrowserTabPool.Tab, in pool: BrowserTabPool, chatTitle: String) -> some View {
        let address = tab.manager.currentURL
        let name = tab.manager.pageTitle.isEmpty
            ? (address.isEmpty ? "New Tab" : SatchelBrowserLink.place(address))
            : tab.manager.pageTitle
        return Button {
            pool.selectedTabId = tab.id
            watching = Watch(pool: pool, title: chatTitle)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .topLeading) {
                    Color(UIColor.secondarySystemBackground)
                    Image(systemName: "globe")
                        .font(.system(size: 26))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    HStack(spacing: 4) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 10))
                        Text(verbatim: tab.inUse ? "Using now" : "Model tab")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .background(Capsule().fill(Color.accentColor.opacity(0.18)))
                    .padding(8)
                }
                .frame(height: 120)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(tab.inUse ? Color.accentColor : Color(UIColor.separator), lineWidth: tab.inUse ? 2 : 1))
                Text(verbatim: name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color(UIColor.label))
                    .lineLimit(1)
                Text(verbatim: address.isEmpty ? "Start page" : SatchelBrowserLink.place(address))
                    .font(.system(size: 12))
                    .foregroundStyle(Color(UIColor.secondaryLabel))
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
    }
}

/// A chat's browser, shown live, under a line that says which model is using
/// it. Taking over pauses the model until this is closed.
private struct SatchelWatchView: View {
    @ObservedObject var pool: BrowserTabPool
    let chatTitle: String
    @ObservedObject private var providers = ProviderConfigStore.shared
    @State private var tookOver = false

    private var chat: AIChatViewModel? {
        pool.sessionId.flatMap { ViewModelCache.shared.get(for: $0) }
    }

    var body: some View {
        BrowserSheetView(
            pool: pool,
            isAgentBusy: pool.isAgentBrowsing && !tookOver,
            onTakeover: {
                chat?.browserTakeoverActive = true
                tookOver = true
            })
            .safeAreaInset(edge: .top, spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: tookOver ? "hand.raised" : "sparkles")
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: SatchelModelName.full(for: pool.sessionId, store: providers))
                            .font(.system(size: 14, weight: .semibold))
                            .lineLimit(1)
                        Text(verbatim: tookOver
                             ? "Paused. You have this tab until you close it."
                             : "This tab belongs to \(chatTitle)")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.bar)
            }
            .onDisappear {
                if tookOver { chat?.resumeFromBrowserTakeover() }
            }
    }
}

// MARK: - Add-ons

/// A small script and stylesheet that changes pages you visit. A model
/// writes one as files in the shared folder; you switch it on here.
struct SatchelAddon: Identifiable, Equatable {
    /// The add-on's folder name.
    let id: String
    var name: String
    var summary: String
    /// Sites it applies to: "*" for all, otherwise names such as "example.com".
    var matches: [String]
    /// Servers it sends requests to, as the add-on declares them. Empty when
    /// it works entirely inside the page.
    var contacts: [String] = []
    var script: String
    var style: String

    var sitesText: String {
        matches.contains("*") || matches.isEmpty ? "All sites" : matches.joined(separator: ", ")
    }

    func applies(to address: String) -> Bool {
        guard let url = URL(string: address), url.scheme == "http" || url.scheme == "https",
              let host = url.host?.lowercased() else { return false }
        if matches.isEmpty || matches.contains("*") { return true }
        return matches.contains { pattern in
            let site = pattern.lowercased().replacingOccurrences(of: "*.", with: "")
            return host == site || host.hasSuffix("." + site)
        }
    }
}

@MainActor
final class SatchelAddonStore: ObservableObject {
    static let shared = SatchelAddonStore()

    @Published private(set) var addons: [SatchelAddon] = []
    @Published private(set) var enabled: Set<String> = []
    @Published var blocksTrackers: Bool {
        didSet { UserDefaults.standard.set(blocksTrackers, forKey: SatchelBrowserKeys.blockTrackers) }
    }

    private var lastScan = Date.distantPast
    private var trackerRules: WKContentRuleList?
    private var isCompiling = false

    /// Where add-ons live. To a model this is /var/minis/shared/addons.
    static var folder: URL {
        AIChatViewModel.minisSharedPersistentDir.appendingPathComponent("addons", isDirectory: true)
    }

    /// What a model is told when asked to build one.
    static let buildPrompt = """
    Build a Satchel browser add-on.

    Save it in /var/minis/shared/addons/<short-name>/ with these files:
    - addon.json: {"name": "...", "description": "one line", "matches": ["example.com"], "contacts": []}. Use ["*"] in matches for every site.
    - script.js: JavaScript run after each matching page loads (optional).
    - style.css: CSS added to each matching page (optional).

    Keep it small and self-contained. Make network requests only if the add-on cannot do its job without them, and then list every server it contacts in "contacts" (for example ["api.example.com"]); I am shown that list before I switch it on. Send nothing about me or the page beyond what the job needs.

    Before you start: if this is a big job (porting an existing extension, or more than a few hundred lines), do not begin building. Reply with a short plan, say what a smaller first version would do and what it would leave out, and wait for my answer. If it is small, go straight ahead.

    Do not copy another project's code wholesale. Read how it works and write the small part this add-on needs.

    Tell me when it is saved. I switch it on myself in the browser's Add-ons list.

    What I want:
    """

    private init() {
        let defaults = UserDefaults.standard
        enabled = Set(defaults.stringArray(forKey: SatchelBrowserKeys.enabledAddons) ?? [])
        blocksTrackers = defaults.bool(forKey: SatchelBrowserKeys.blockTrackers)
        reload()
    }

    /// Reads the add-ons folder again. A new add-on arrives switched off: a
    /// model can write one, but only the user can turn it on.
    func reload() {
        lastScan = Date()
        let manager = FileManager.default
        let folders = (try? manager.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil)) ?? []
        var found: [SatchelAddon] = []
        for folder in folders {
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("addon.json")),
                  let info = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            let script = (try? String(contentsOf: folder.appendingPathComponent("script.js"), encoding: .utf8)) ?? ""
            let style = (try? String(contentsOf: folder.appendingPathComponent("style.css"), encoding: .utf8)) ?? ""
            guard !script.isEmpty || !style.isEmpty, script.utf8.count + style.utf8.count < 400_000 else { continue }
            let id = folder.lastPathComponent
            found.append(SatchelAddon(
                id: id,
                name: (info["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? id,
                summary: info["description"] as? String ?? "",
                matches: info["matches"] as? [String] ?? ["*"],
                contacts: info["contacts"] as? [String] ?? [],
                script: script,
                style: style))
        }
        addons = found.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func isEnabled(_ addon: SatchelAddon) -> Bool { enabled.contains(addon.id) }

    /// Changes when the set of switched-on add-ons, or what any of them
    /// contains, changes.
    var mark: Int {
        var hasher = Hasher()
        for addon in addons where enabled.contains(addon.id) {
            hasher.combine(addon.id)
            hasher.combine(addon.script)
            hasher.combine(addon.style)
            hasher.combine(addon.matches)
        }
        return hasher.finalize()
    }

    func setEnabled(_ addon: SatchelAddon, _ on: Bool) {
        if on { enabled.insert(addon.id) } else { enabled.remove(addon.id) }
        UserDefaults.standard.set(Array(enabled), forKey: SatchelBrowserKeys.enabledAddons)
    }

    func delete(_ addon: SatchelAddon) {
        try? FileManager.default.removeItem(at: Self.folder.appendingPathComponent(addon.id, isDirectory: true))
        setEnabled(addon, false)
        reload()
    }

    /// Runs the switched-on add-ons that apply to the page now in `webView`.
    /// Each runs once per page: a second call on the same page does nothing.
    func run(on webView: WKWebView, address: String) {
        if Date().timeIntervalSince(lastScan) > 2 { reload() }
        for addon in addons where enabled.contains(addon.id) && addon.applies(to: address) {
            let key = Self.literal(addon.id)
            var source = "(function(){window.__satchelAddons=window.__satchelAddons||{};"
            source += "if(window.__satchelAddons[\(key)]){return;}window.__satchelAddons[\(key)]=true;"
            if !addon.style.isEmpty {
                source += "var s=document.createElement('style');s.textContent=\(Self.literal(addon.style));"
                source += "(document.head||document.documentElement).appendChild(s);"
            }
            source += "})();"
            if !addon.script.isEmpty {
                source += "\n(function(){if(window.__satchelAddons[\(key)]==='ran'){return;}"
                source += "window.__satchelAddons[\(key)]='ran';try{\n\(addon.script)\n}catch(e){console.error('Satchel add-on',e);}})();"
            }
            webView.evaluateJavaScript(source, completionHandler: nil)
        }
    }

    /// A JavaScript expression for `text`, safe to paste into a script.
    private static func literal(_ text: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [text]),
              let json = String(data: data, encoding: .utf8) else { return "''" }
        return "(\(json)[0])"
    }

    // MARK: Tracker blocking

    private static let trackerSites = [
        "doubleclick.net", "googlesyndication.com", "googleadservices.com", "google-analytics.com",
        "googletagmanager.com", "googletagservices.com", "adservice.google.com", "connect.facebook.net",
        "scorecardresearch.com", "taboola.com", "outbrain.com", "criteo.com", "criteo.net",
        "hotjar.com", "amazon-adsystem.com", "adnxs.com", "rubiconproject.com", "pubmatic.com",
        "quantserve.com", "moatads.com",
    ]

    /// Applies the tracker setting to a tab's web view: adds the block list
    /// when it is on, takes it away when it is off.
    func prepare(_ webView: WKWebView) {
        let controller = webView.configuration.userContentController
        guard blocksTrackers else {
            if let trackerRules { controller.remove(trackerRules) }
            return
        }
        if let trackerRules {
            controller.add(trackerRules)
            return
        }
        guard !isCompiling else { return }
        isCompiling = true
        let rules = Self.trackerSites.map { site -> [String: Any] in
            let escaped = site.replacingOccurrences(of: ".", with: "\\.")
            let trigger: [String: Any] = [
                "url-filter": "^https?://([^/]*\\.)?\(escaped)[:/]",
                "load-type": ["third-party"],
            ]
            let action: [String: Any] = ["type": "block"]
            return ["trigger": trigger, "action": action]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: rules),
              let json = String(data: data, encoding: .utf8) else {
            isCompiling = false
            return
        }
        WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "satchel-trackers", encodedContentRuleList: json
        ) { [weak self, weak webView] list, _ in
            Task { @MainActor [weak self, weak webView] in
                guard let self else { return }
                self.isCompiling = false
                self.trackerRules = list
                if let list, self.blocksTrackers {
                    webView?.configuration.userContentController.add(list)
                }
            }
        }
    }
}

/// The list of add-ons, with a switch each, and a way to ask for a new one.
struct SatchelAddonsView: View {
    @ObservedObject private var store = SatchelAddonStore.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("Block Trackers", isOn: $store.blocksTrackers)
                } header: {
                    Text("Built in")
                } footer: {
                    Text("Stops requests to well-known advertising and tracking services. Applies to pages opened from now on.")
                }

                Section {
                    if store.addons.isEmpty {
                        Text("No add-ons yet. An add-on is a small script or style that changes pages you visit, such as hiding a banner or restyling a site.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(store.addons) { addon in
                        Toggle(isOn: Binding(
                            get: { store.isEnabled(addon) },
                            set: { store.setEnabled(addon, $0) })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: addon.name)
                                if !addon.summary.isEmpty {
                                    Text(verbatim: addon.summary)
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                                Text(verbatim: addon.sitesText)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                if !addon.contacts.isEmpty {
                                    Label {
                                        Text(verbatim: "Contacts " + addon.contacts.joined(separator: ", "))
                                    } icon: {
                                        Image(systemName: "network")
                                    }
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                                }
                            }
                        }
                        .swipeActions {
                            Button(role: .destructive) {
                                store.delete(addon)
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                } header: {
                    Text("Yours")
                } footer: {
                    Text("A new add-on arrives switched off. Switch it on once you are happy with what it does. Add-ons run in your browser only, not in tabs a model opens.")
                }

                Section {
                    Button {
                        dismiss()
                        NotificationCenter.default.post(
                            name: .satchelAskInChat,
                            object: SatchelAskRequest(sessionId: nil, text: SatchelAddonStore.buildPrompt, attachments: []))
                    } label: {
                        Label("Build an Add-on", systemImage: "sparkles")
                    }
                } footer: {
                    Text("Opens a new chat with the instructions filled in. Choose the model there, say what you want, and send.")
                }
            }
            .navigationTitle("Add-ons")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear { store.reload() }
        }
    }
}
