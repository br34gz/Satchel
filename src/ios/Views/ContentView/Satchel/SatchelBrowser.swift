//
//  SatchelBrowser.swift
//  Satchel
//
//  The browser opened from the chat list. It is built on the same tab pool
//  and web views the agent's browser tool uses, with its own interface:
//  the address bar and controls at the bottom, bars that get out of the way
//  while reading, a grid of tabs, and a start page of recent artifacts and
//  favourites. Tabs are remembered between visits.
//

import SwiftUI
import UIKit
import WebKit

// MARK: - Links

extension Notification.Name {
    /// Open the URL carried as the notification's object in the browser.
    static let satchelOpenInBrowser = Notification.Name("satchelOpenInBrowser")
}

enum SatchelBrowserLink {
    /// The address the browser can load for `url`: web pages as they are, and
    /// a file an agent made as `minis://session/<chat>/<area>/<path>`, which
    /// names that one chat's copy. Nil for anything else.
    static func browsable(_ url: URL) -> URL? {
        switch url.scheme?.lowercased() {
        case "http", "https", "minis":
            return url
        case "file":
            let base = AIChatViewModel.minisPersistentBase.resolvingSymlinksInPath().path
            let path = url.resolvingSymlinksInPath().path
            guard path.hasPrefix(base + "/") else { return nil }
            let relative = String(path.dropFirst(base.count + 1))
            guard let encoded = relative.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
            return URL(string: "minis://session/" + encoded)
        default:
            return nil
        }
    }

    /// Ask the app to show `url` in the browser. False when it cannot be shown there.
    @discardableResult
    static func open(_ url: URL) -> Bool {
        guard let target = browsable(url) else { return false }
        NotificationCenter.default.post(name: .satchelOpenInBrowser, object: target)
        return true
    }

    /// What typing `text` into the address bar should load: the address
    /// itself when it looks like one, otherwise a web search for it.
    static func address(from text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.contains("://") { return trimmed }
        if !trimmed.contains(" ") {
            // The name before any port or path.
            let host = trimmed.prefix { $0 != "/" && $0 != ":" }.lowercased()
            let isAddress = !host.isEmpty && host.allSatisfy { $0.isNumber || $0 == "." } && host.contains(".")
            // A server on this device or the local network, such as one
            // started in the terminal, speaks plain http.
            if host == "localhost" || host.hasSuffix(".local") || isAddress {
                return "http://" + trimmed
            }
            if trimmed.contains(".") { return trimmed }
        }
        return SatchelSearchEngine.current.address(for: trimmed)
    }

    /// The short name of where a page is: the site, or the file's name.
    static func place(_ address: String) -> String {
        guard let url = URL(string: address) else { return address }
        if url.scheme == "minis" || url.isFileURL { return url.lastPathComponent }
        let host = url.host ?? address
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

// MARK: - Store

struct SatchelFavourite: Codable, Identifiable, Equatable {
    var id: String
    var title: String
    var url: String
    var hasIcon: Bool
}

/// Constants kept outside the store, which lives on the main actor, so
/// anything may read them.
enum SatchelBrowserKeys {
    static let reopenTabs = "satchel.browser.reopenTabs"
    static let favourites = "satchel.browser.favourites"
    static let tabs = "satchel.browser.tabs"
    static let selectedTab = "satchel.browser.selectedTab"
    static let autoReload = "satchel.browser.autoReload"
    static let enabledAddons = "satchel.browser.enabledAddons"
    static let blockTrackers = "satchel.browser.blockTrackers"
    /// How many tabs the user's browser may hold.
    static let tabLimit = 5
}

/// What the browser remembers: favourites with their site icons, and the
/// tabs that were open.
@MainActor
final class SatchelBrowserStore: ObservableObject {
    static let shared = SatchelBrowserStore()


    @Published private(set) var favourites: [SatchelFavourite] = []
    /// The favourite being renamed. The box is shown by the browser itself.
    @Published var renaming: SatchelFavourite?
    /// The width pages are laid out at; 0 fits the screen.
    @Published var pageWidth: Int = 0

    private var icons: [String: UIImage] = [:]
    private let defaults = UserDefaults.standard

    private init() {
        if let data = defaults.data(forKey: SatchelBrowserKeys.favourites),
           let saved = try? JSONDecoder().decode([SatchelFavourite].self, from: data) {
            favourites = saved
        }
    }

    // MARK: Favourites

    func favourite(for address: String) -> SatchelFavourite? {
        favourites.first { $0.url == address }
    }

    /// Gives a favourite the user's own name. An empty name is ignored.
    func rename(_ favourite: SatchelFavourite, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let index = favourites.firstIndex(where: { $0.id == favourite.id }) else { return }
        favourites[index].title = name
        persistFavourites()
    }

    func remove(_ favourite: SatchelFavourite) {
        favourites.removeAll { $0.id == favourite.id }
        icons[favourite.id] = nil
        try? FileManager.default.removeItem(at: iconFile(favourite.id))
        persistFavourites()
    }

    /// Adds the page as a favourite, then fetches its icon: the one the page
    /// declares when there is one, the site's favicon.ico otherwise.
    func add(title: String, address: String, webView: WKWebView?) {
        guard favourite(for: address) == nil else { return }
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let entry = SatchelFavourite(id: UUID().uuidString,
                                     title: name.isEmpty ? SatchelBrowserLink.place(address) : name,
                                     url: address, hasIcon: false)
        favourites.append(entry)
        persistFavourites()

        guard let page = URL(string: address), page.scheme == "http" || page.scheme == "https" else { return }
        let fallback = URL(string: "/favicon.ico", relativeTo: page)?.absoluteURL
        let id = entry.id
        let script = """
        (function(){var l=document.querySelector('link[rel="apple-touch-icon"],link[rel="apple-touch-icon-precomposed"]')\
        ||document.querySelector('link[rel~="icon"]');return l?l.href:'';})()
        """
        if let webView {
            webView.evaluateJavaScript(script) { [weak self] result, _ in
                let declared = (result as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) }
                let candidates = [declared, fallback].compactMap { $0 }
                Task { @MainActor [weak self] in
                    await self?.fetchIcon(for: id, from: candidates)
                }
            }
        } else if let fallback {
            Task { await fetchIcon(for: id, from: [fallback]) }
        }
    }

    func icon(for favourite: SatchelFavourite) -> UIImage? {
        guard favourite.hasIcon else { return nil }
        if let cached = icons[favourite.id] { return cached }
        guard let image = UIImage(contentsOfFile: iconFile(favourite.id).path) else { return nil }
        icons[favourite.id] = image
        return image
    }

    private func fetchIcon(for id: String, from candidates: [URL]) async {
        for url in candidates where url.scheme == "http" || url.scheme == "https" {
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  data.count < 2_000_000,
                  let image = UIImage(data: data), image.size.width >= 16,
                  let png = image.pngData() else { continue }
            try? png.write(to: iconFile(id))
            icons[id] = image
            if let index = favourites.firstIndex(where: { $0.id == id }) {
                favourites[index].hasIcon = true
                persistFavourites()
            }
            return
        }
    }

    private func iconFile(_ id: String) -> URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SatchelFavicons", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent(id + ".png")
    }

    private func persistFavourites() {
        if let data = try? JSONEncoder().encode(favourites) {
            defaults.set(data, forKey: SatchelBrowserKeys.favourites)
        }
    }

    // MARK: Tabs

    var reopensTabs: Bool {
        defaults.object(forKey: SatchelBrowserKeys.reopenTabs) as? Bool ?? true
    }

    /// Records which pages are open. A pool with no tabs is not recorded:
    /// tabs can be dropped by the system under memory pressure, and that
    /// should not wipe what was open.
    func saveTabs(from pool: BrowserTabPool) {
        guard !pool.tabs.isEmpty else { return }
        let addresses = pool.tabs.map { $0.manager.currentURL }
        let selected = pool.tabs.firstIndex { $0.id == pool.selectedTabId } ?? 0
        defaults.set(addresses, forKey: SatchelBrowserKeys.tabs)
        defaults.set(selected, forKey: SatchelBrowserKeys.selectedTab)
    }

    /// Sets the pool up as the user's own browser and, when it has no tabs,
    /// brings back the ones that were open last time.
    func restoreIfNeeded(into pool: BrowserTabPool) {
        pool.keepsIdleTabs = true
        pool.maxTabsOverride = SatchelBrowserKeys.tabLimit
        guard pool.tabs.isEmpty else { return }
        let saved = (defaults.stringArray(forKey: SatchelBrowserKeys.tabs) ?? []).prefix(SatchelBrowserKeys.tabLimit)
        if reopensTabs, saved.contains(where: { !$0.isEmpty }) {
            for address in saved {
                _ = pool.newTab(url: address.isEmpty ? nil : address)
            }
            let selected = defaults.integer(forKey: SatchelBrowserKeys.selectedTab)
            if selected >= 0, selected < pool.tabs.count {
                pool.selectedTabId = pool.tabs[selected].id
            }
        }
        if pool.tabs.isEmpty { pool.ensureTabForUI() }
    }
}

// MARK: - Bars that hide while reading

/// Hides the browser's bars when the page is dragged up to read on, and
/// brings them back when it is dragged down again or reaches the top. It
/// follows the finger (the scroll view's own pan), not the scroll position,
/// so a page that moves by itself never hides or shows anything.
@MainActor
final class SatchelBarsController: NSObject, ObservableObject {
    @Published var hidden = false
    private weak var watched: UIScrollView?
    /// Pull down at the top of a page to reload it.
    var onRefresh: (() -> Void)?
    private weak var refresher: UIRefreshControl?

    func attach(to scrollView: UIScrollView) {
        guard watched !== scrollView else { return }
        watched?.panGestureRecognizer.removeTarget(self, action: #selector(panned(_:)))
        watched = scrollView
        scrollView.panGestureRecognizer.addTarget(self, action: #selector(panned(_:)))
        if scrollView.refreshControl == nil {
            let control = UIRefreshControl()
            scrollView.refreshControl = control
        }
        // A tab's page outlives this view, so its control may still point
        // at an earlier controller.
        scrollView.refreshControl?.removeTarget(nil, action: nil, for: .valueChanged)
        scrollView.refreshControl?.addTarget(self, action: #selector(pulled(_:)), for: .valueChanged)
        refresher = scrollView.refreshControl
    }

    @objc private func pulled(_ control: UIRefreshControl) {
        SatchelHaptics.firm()
        onRefresh?()
        // The spinner goes when the page has loaded (finishRefresh), or
        // after a while if the page never says so.
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak control] in
            control?.endRefreshing()
        }
    }

    /// The page has loaded: put the spinner away, not so fast that it blinks.
    func finishRefresh() {
        guard let control = refresher, control.isRefreshing else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak control] in
            control?.endRefreshing()
        }
    }

    func show() {
        if hidden { hidden = false }
    }

    @objc private func panned(_ pan: UIPanGestureRecognizer) {
        guard pan.state == .changed || pan.state == .ended,
              let scrollView = pan.view as? UIScrollView else { return }
        let moved = pan.translation(in: scrollView).y
        let room = scrollView.contentSize.height - scrollView.bounds.height
        if scrollView.contentOffset.y <= 0 || moved > 30 {
            show()
        } else if moved < -40, room > 160, !hidden {
            hidden = true
        }
    }
}

// MARK: - Browser

struct SatchelBrowserView: View {
    @ObservedObject var pool: BrowserTabPool
    let onMenu: () -> Void
    let onSettings: () -> Void
    /// True where the browser is a sheet (iPad): the leading button then
    /// closes it instead of opening the chat list.
    var closes: Bool = false
    @ObservedObject private var store = SatchelBrowserStore.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if let manager = pool.activeManager {
                SatchelBrowserTab(pool: pool, manager: manager, onMenu: onMenu, onSettings: onSettings, closes: closes)
                    .id(pool.selectedTabId)
            } else {
                noTabs
            }
        }
        .background(Color(UIColor.systemBackground).ignoresSafeArea())
        .onAppear { store.restoreIfNeeded(into: pool) }
        .onDisappear { store.saveTabs(from: pool) }
        .onChange(of: pool.tabs.count) { _ in store.saveTabs(from: pool) }
        .onChange(of: pool.selectedTabId) { _ in store.saveTabs(from: pool) }
        .onChange(of: scenePhase) { phase in
            if phase != .active { store.saveTabs(from: pool) }
        }
    }

    /// Only seen if the system has dropped every tab.
    private var noTabs: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "globe")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Button("New Tab") {
                store.restoreIfNeeded(into: pool)
                if pool.tabs.isEmpty { _ = pool.newTab() }
            }
            .buttonStyle(.borderedProminent)
            Button(closes ? "Close" : "Chat List") { onMenu() }
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}

/// One tab, with the bars around it. A view of its own so it follows the
/// tab's page state (address, title, loading, history) as it changes.
private struct SatchelBrowserTab: View {
    @ObservedObject var pool: BrowserTabPool
    @ObservedObject var manager: BrowserUseManager
    let onMenu: () -> Void
    let onSettings: () -> Void
    var closes: Bool = false
    @ObservedObject private var store = SatchelBrowserStore.shared
    @ObservedObject private var history = BrowserHistoryStore.shared
    @ObservedObject private var addons = SatchelAddonStore.shared
    @ObservedObject private var driver = SatchelDriver.shared
    @StateObject private var bars = SatchelBarsController()
    @State private var addressText = ""
    @State private var showTabs = false
    @State private var showMore = false
    @State private var showHistory = false
    @State private var showAsk = false
    /// The Ask sheet was opened by Follow Up, to carry on the same chat.
    @State private var askContinues = false
    @State private var showAddons = false
    @State private var addonsMark = 0
    /// When the file behind this tab was last seen changed (artifact tabs).
    @State private var fileDate: Date?
    @AppStorage(SatchelBrowserKeys.autoReload) private var autoReload = true
    @FocusState private var addressFocused: Bool
    private let ticker = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    private var isBlank: Bool {
        manager.currentURL.isEmpty || manager.currentURL == "about:blank"
    }

    private var showsStartPage: Bool { isBlank && !manager.isLoading && !manager.satchelOpenedByPage }

    /// A tab a page has just opened, before its address is known.
    private var awaitsFirstPage: Bool { isBlank && manager.satchelOpenedByPage }

    /// A model is working in this tab.
    private var driven: Bool { driver.isDriving(tab: pool.selectedTabId) }

    /// The model has the page: the user's touches are held off it.
    private var locked: Bool { driven && driver.phase != .paused }

    /// A task in this tab has ended and its result is still showing.
    private var showsResult: Bool {
        // On whichever tab is showing: a result must not be missed because
        // the tab changed along the way.
        !driver.isActive && driver.phase != nil
    }

    /// The keyboard is up for a field on the page (not for the address).
    @State private var keyboardUp = false
    @State private var newName = ""

    /// While typing into a page the bars step aside: the keyboard has
    /// already taken half the screen.
    private var barsHidden: Bool {
        (bars.hidden || keyboardUp) && !addressFocused && !showsStartPage && !driven
    }

    private var pageTitle: String {
        let title = manager.pageTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? SatchelBrowserLink.place(manager.currentURL) : title
    }

    var body: some View {
        VStack(spacing: 0) {
            page
            BrowserDownloadBanner(manager: manager)
            if !barsHidden {
                chrome
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .overlay(alignment: .bottom) {
            if barsHidden { miniBar }
        }
        // With no page to go back to, a swipe in from the left edge opens
        // the chat list. Otherwise that swipe is the page's own "back".
        .overlay(alignment: .leading) {
            if !manager.canGoBack {
                Color.clear
                    .frame(width: 14)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 12).onEnded { value in
                        if value.translation.width > 40 { onMenu() }
                    })
            }
        }
        .animation(.easeOut(duration: 0.2), value: barsHidden)
        .onAppear {
            bars.attach(to: manager.webView.scrollView)
            bars.onRefresh = { [weak pool, weak manager] in
                pool?.touchActivity()
                manager?.reload()
            }
            addons.prepare(manager.webView)
            SatchelBackgroundAudio.shared.prepare(manager.webView)
            SatchelSteadyZoom.prepare(manager.webView)
            // A tab that loaded while it was not on screen has had no
            // add-ons yet. Each runs once per page, so this is safe to repeat.
            if !manager.isLoading {
                addons.run(on: manager.webView, address: manager.currentURL)
            }
        }
        .onChange(of: manager.currentURL) { _ in
            bars.show()
            fileDate = nil
            store.saveTabs(from: pool)
            // As early as the new page exists, not only once it has finished
            // loading: an add-on that hides or blocks things has to be in
            // place before the page draws them.
            addons.run(on: manager.webView, address: manager.currentURL)
        }
        // A page has finished loading: run the add-ons that apply to it.
        .onChange(of: manager.isLoading) { loading in
            if !loading {
                addons.run(on: manager.webView, address: manager.currentURL)
                bars.finishRefresh()
            }
        }
        // An artifact tab follows its file: when a chat rewrites the file,
        // the tab reloads by itself.
        .onReceive(ticker) { _ in reloadIfFileChanged() }
        .onChange(of: addressFocused) { focused in
            guard focused else { return }
            addressText = manager.currentURL
            // Select the whole address, so typing replaces it and one press
            // of delete clears it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                UIApplication.shared.sendAction(#selector(UIResponder.selectAll(_:)), to: nil, from: nil, for: nil)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardUp = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardUp = false
        }
        // Asked for here, not on the favourite: the screen of favourites over
        // a page goes away when the address loses the keyboard, and would
        // take the box with it.
        .onChange(of: store.renaming) { favourite in
            if let favourite { newName = favourite.title }
        }
        .alert("Rename Favourite", isPresented: Binding(get: { store.renaming != nil },
                                                        set: { if !$0 { store.renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) { store.renaming = nil }
            Button("Save") {
                if let favourite = store.renaming { store.rename(favourite, to: newName) }
                store.renaming = nil
            }
        } message: {
            Text("A short name shows in full under the icon.")
        }
        .sheet(isPresented: $showTabs) {
            SatchelBrowserTabsView(pool: pool)
        }
        .sheet(isPresented: $showMore) {
            SatchelBrowserMoreView(
                pool: pool,
                manager: manager,
                onFind: { after { findOnPage() } },
                onHistory: { after { showHistory = true } },
                onAddons: { after { showAddons = true } },
                onSettings: { after { onSettings() } })
        }
        .sheet(isPresented: $showAsk) {
            SatchelAskComposer(pool: pool, manager: manager, tabId: pool.selectedTabId, continuing: askContinues)
        }
        .sheet(item: $driver.approval) { approval in
            SatchelApprovalView(approval: approval, driver: driver)
        }
        .sheet(isPresented: $showAddons) {
            SatchelAddonsView()
        }
        // Add-ons were switched, changed or removed while the list was open:
        // load the page again so what is on screen matches the switches. An
        // add-on that already ran cannot be taken back out of a page, and a
        // changed one cannot be run over its old self.
        .onChange(of: showAddons) { showing in
            if showing {
                addonsMark = addons.mark
            } else {
                addons.reload()
                addons.installEverywhere()
                if addons.mark != addonsMark, !manager.currentURL.isEmpty {
                    manager.reload()
                }
            }
        }
        .sheet(isPresented: $showHistory) {
            BrowserHistoryView(historyStore: BrowserHistoryStore.shared) { address in
                manager.loadURL(address)
            }
        }
    }

    /// The system's find bar, over the keyboard, searching this page.
    private func findOnPage() {
        let web = manager.webView
        web.isFindInteractionEnabled = true
        web.becomeFirstResponder()
        web.findInteraction?.presentFindNavigator(showingReplace: false)
    }

    private func reloadIfFileChanged() {
        guard autoReload, !manager.isLoading,
              let url = URL(string: manager.currentURL), url.scheme == "minis",
              let file = AIChatViewModel.resolveMinisURL(url),
              let changed = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
        else {
            fileDate = nil
            return
        }
        if let known = fileDate, changed > known {
            manager.reload()
        }
        fileDate = changed
    }

    /// Pages visited before that match what is being typed, newest first.
    private var suggestions: [BrowserHistoryEntry] {
        let typed = addressText.trimmingCharacters(in: .whitespaces).lowercased()
        guard addressFocused, !typed.isEmpty, addressText != manager.currentURL else { return [] }
        var seen = Set<String>()
        var found: [BrowserHistoryEntry] = []
        for entry in history.entries {
            guard entry.url.lowercased().contains(typed) || entry.title.lowercased().contains(typed) else { continue }
            guard seen.insert(entry.url).inserted else { continue }
            found.append(entry)
            if found.count == 5 { break }
        }
        return found
    }

    /// Runs `action` once the More sheet has gone, so the next sheet can open.
    private func after(_ action: @escaping () -> Void) {
        showMore = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: action)
    }

    // MARK: Page

    private var page: some View {
        ZStack(alignment: .top) {
            if showsStartPage {
                SatchelBrowserStartView { address in
                    manager.loadURL(address)
                }
            } else {
                GeometryReader { geo in
                    let fit = geo.size.width
                    let width = store.pageWidth > 0 ? CGFloat(store.pageWidth) : fit
                    let scale = width > 0 ? fit / width : 1
                    BrowserWebView(manager: manager)
                        .frame(width: width, height: scale > 0 ? geo.size.height / scale : geo.size.height)
                        .scaleEffect(scale, anchor: .topLeading)
                        .frame(width: fit, height: geo.size.height, alignment: .topLeading)
                    // Where the model has just clicked.
                    if driven, let click = driver.click {
                        SatchelClickMark()
                            .position(x: click.x * scale, y: click.y * scale)
                            .id(click.id)
                    }
                }
                BrowserLoadErrorOverlay(manager: manager)
            }
            // Editing the address on a page: the page is covered and the
            // favourites are laid out to pick from. The start page already
            // shows them.
            if addressFocused, !isBlank, !driven {
                SatchelFavouritesCover(showsFavourites: suggestions.isEmpty, open: { address in
                    pool.touchActivity()
                    manager.loadURL(address)
                    addressFocused = false
                }, onDismiss: { addressFocused = false })
                .transition(.opacity)
            }
            if manager.isLoading || awaitsFirstPage {
                SatchelLoadingLine()
            }
            // Opened from a link: an empty page that is plainly on its way.
            if awaitsFirstPage {
                ProgressView()
                    .controlSize(.large)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(SatchelStyle.page)
                    .accessibilityLabel(Text("Loading"))
            }
            // A page that could not be opened says so, with a way to try again.
            if let failure = manager.loadError, !manager.isLoading {
                WebLoadErrorOverlay(error: failure) { manager.retryFailedLoad() }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(SatchelStyle.page)
            }
            if locked {
                // The model has the page. Touches stop here until the user
                // takes over.
                Color.clear
                    .contentShape(Rectangle())
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .onTapGesture {}
            }
            if driven {
                RoundedRectangle(cornerRadius: 0)
                    .stroke(driver.phase == .paused ? Color.orange : Color.accentColor, lineWidth: 3)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .allowsHitTesting(false)
                SatchelDriveBanner(driver: driver)
            } else if showsResult {
                SatchelDriveResult(
                    driver: driver,
                    onOpenLink: { url in
                        if let link = SatchelBrowserLink.browsable(url) { manager.loadURL(link.absoluteString) }
                    },
                    onFollowUp: {
                        driver.dismissResult()
                        askContinues = true
                        showAsk = true
                    })
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .overlay(alignment: .bottom) {
            if let sent = driver.sent {
                SatchelSentNotice(sent: sent, driver: driver)
            }
        }
    }

    // MARK: Bars

    private var chrome: some View {
        VStack(spacing: 2) {
            if driven {
                SatchelDriveStrip(driver: driver)
                    .padding(.bottom, 4)
            }
            ForEach(suggestions) { entry in
                Button {
                    pool.touchActivity()
                    manager.loadURL(entry.url)
                    addressFocused = false
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "clock")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: entry.title.isEmpty ? SatchelBrowserLink.place(entry.url) : entry.title)
                                .font(.system(size: 14))
                                .foregroundStyle(Color(UIColor.label))
                                .lineLimit(1)
                            Text(verbatim: entry.url)
                                .font(.system(size: 12))
                                .foregroundStyle(Color(UIColor.secondaryLabel))
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            HStack(spacing: 4) {
                barButton(closes ? "xmark" : "satchel.menu", label: closes ? "Close" : "Chat list") { onMenu() }
                    .frame(width: 44)
                addressField
                    .allowsHitTesting(!locked)
                    .opacity(locked ? 0.5 : 1)
                if driven {
                    Button {
                        driver.stop()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "stop.fill")
                                .font(.system(size: 12))
                            Text(verbatim: "Stop")
                                .font(.system(size: 15, weight: .semibold))
                        }
                        .foregroundStyle(Color.red)
                        .padding(.horizontal, 12)
                        .frame(height: 44)
                        .background(Capsule().fill(Color.red.opacity(0.16)))
                    }
                    .accessibilityLabel(Text("Stop the model"))
                } else if !isBlank && !addressFocused {
                    Button {
                        askContinues = false
                        showAsk = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 14))
                            Text(verbatim: "Ask")
                                .font(.system(size: 15, weight: .semibold))
                        }
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 12)
                        .frame(height: 44)
                        .background(Capsule().fill(Color.accentColor.opacity(0.16)))
                    }
                    .accessibilityLabel(Text("Ask about this page"))
                } else if addressFocused && !isBlank {
                    // Editing the address on a page: a way back to the page.
                    Button {
                        addressFocused = false
                    } label: {
                        Text("Cancel")
                            .font(.system(size: 16))
                            .foregroundStyle(Color(UIColor.label))
                            .padding(.horizontal, 8)
                            .frame(height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack(spacing: 0) {
                barButton("chevron.left", label: "Back", enabled: manager.canGoBack) {
                    pool.touchActivity()
                    manager.goBack()
                }
                barButton("chevron.right", label: "Forward", enabled: manager.canGoForward) {
                    pool.touchActivity()
                    manager.goForward()
                }
                barButton("plus", label: "New tab", enabled: pool.tabs.count < SatchelBrowserKeys.tabLimit) {
                    _ = pool.newTab()
                }
                Button {
                    showTabs = true
                } label: {
                    Text(verbatim: "\(pool.tabs.count)")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 22, height: 22)
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(lineWidth: 1.6))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(Text(verbatim: "Tabs, \(pool.tabs.count) open"))
                barButton("ellipsis", label: "More") { showMore = true }
            }
            .foregroundStyle(Color(UIColor.label))
            .disabled(locked)
            .opacity(locked ? 0.4 : 1)
        }
        .padding(.horizontal, 8)
        .padding(.top, 8)
        .padding(.bottom, 2)
        .background(Color(UIColor.secondarySystemBackground).ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Divider() }
    }

    private func barButton(_ symbol: String, label: String, enabled: Bool = true,
                           action: @escaping () -> Void) -> some View {
        Button(action: { SatchelHaptics.tap(); action() }) {
            Group {
                if symbol == "satchel.menu" {
                    SatchelMenuGlyph()
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: 18))
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .foregroundStyle(enabled ? Color(UIColor.label) : Color(UIColor.tertiaryLabel))
        .disabled(!enabled)
        .accessibilityLabel(Text(verbatim: label))
    }

    private var addressField: some View {
        HStack(spacing: 8) {
            Image(systemName: manager.currentURL.hasPrefix("https://") ? "lock.fill"
                  : (isBlank ? "magnifyingglass"
                     : (manager.currentURL.hasPrefix("http://") ? "exclamationmark.triangle.fill" : "doc")))
                .font(.system(size: 13))
                // A page sent in the clear is marked: a model may be typing into it.
                .foregroundStyle(manager.currentURL.hasPrefix("http://") && !isBlank ? SatchelStyle.warning : SatchelStyle.secondaryText)
                .accessibilityLabel(Text(manager.currentURL.hasPrefix("https://") ? "Secure" : (manager.currentURL.hasPrefix("http://") ? "Not secure" : "Address")))
            ZStack(alignment: .leading) {
                TextField("Search or enter address", text: $addressText)
                    .font(.system(size: 16))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.webSearch)
                    .submitLabel(.go)
                    .focused($addressFocused)
                    .onSubmit {
                        if let address = SatchelBrowserLink.address(from: addressText) {
                            pool.touchActivity()
                            manager.loadURL(address)
                        }
                        addressFocused = false
                    }
                    .opacity(addressFocused || isBlank ? 1 : 0)
                if !addressFocused && !isBlank {
                    (Text(verbatim: pageTitle).fontWeight(.semibold)
                     + Text(verbatim: "  " + SatchelBrowserLink.place(manager.currentURL))
                        .font(.system(size: 13))
                        .foregroundColor(Color(UIColor.secondaryLabel)))
                        .font(.system(size: 15))
                        .lineLimit(1)
                        .allowsHitTesting(false)
                }
            }
            if addressFocused {
                Button {
                    addressText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(width: 36, height: 36)
                }
                .accessibilityLabel(Text("Clear"))
            } else if !isBlank {
                Button {
                    pool.touchActivity()
                    SatchelHaptics.tap()
                    if manager.isLoading { manager.stopLoading() } else { manager.reload() }
                } label: {
                    Image(systemName: manager.isLoading ? "xmark" : "arrow.clockwise")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Color(UIColor.label))
                        .frame(width: 36, height: 36)
                }
                .accessibilityLabel(Text(manager.isLoading ? "Stop" : "Reload"))
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .frame(height: 44)
        .background(Capsule().fill(Color(UIColor.tertiarySystemFill)))
        .contentShape(Capsule())
        .onTapGesture { addressFocused = true }
    }

    /// What stays on screen while the bars are away: tap it to bring them back.
    private var miniBar: some View {
        Button {
            bars.show()
        } label: {
            Text(verbatim: pageTitle)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color(UIColor.label))
                .lineLimit(1)
                .padding(.horizontal, 14)
                .frame(minWidth: 44, minHeight: 32)
                .background(Capsule().fill(.ultraThinMaterial))
                .frame(maxWidth: 240)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text("Show toolbar"))
        .transition(.opacity)
    }
}

/// A thin line that runs across the top of the page while it loads.
private struct SatchelLoadingLine: View {
    var body: some View {
        TimelineView(.animation) { context in
            GeometryReader { geo in
                let cycle = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.2) / 1.2
                let progress = CGFloat(cycle)
                let width = geo.size.width * 0.3
                Rectangle()
                    .fill(Color.accentColor)
                    .frame(width: width)
                    .offset(x: (geo.size.width + width) * progress - width)
            }
        }
        .frame(height: 2)
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Start page

/// Covers the page while its address is being edited, with the favourites
/// to pick from: an icon and a short name each, so two from one site can be
/// told apart.
private struct SatchelFavouritesCover: View {
    /// False once something is typed: matches from history take over.
    let showsFavourites: Bool
    let open: (String) -> Void
    let onDismiss: () -> Void
    @ObservedObject private var store = SatchelBrowserStore.shared

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6, alignment: .top), count: 5)

    var body: some View {
        ZStack(alignment: .top) {
            Color(UIColor.systemBackground)
                .contentShape(Rectangle())
                .onTapGesture { onDismiss() }
            if showsFavourites, !store.favourites.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Favourites")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(Color(UIColor.label))
                            .padding(.horizontal, 12)
                        LazyVGrid(columns: columns, spacing: 16) {
                            ForEach(store.favourites) { favourite in
                                tile(favourite)
                            }
                        }
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(Color(UIColor.secondarySystemBackground)))
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 22)
                    .padding(.bottom, 20)
                }
            } else if showsFavourites {
                Text("No favourites yet. Open a page, then choose Favourite from the menu.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(32)
                    .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func tile(_ favourite: SatchelFavourite) -> some View {
        Button {
            SatchelHaptics.tap()
            open(favourite.url)
        } label: {
            VStack(spacing: 6) {
                Group {
                    if let icon = store.icon(for: favourite) {
                        Image(uiImage: icon)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .padding(8)
                    } else {
                        Text(verbatim: String(favourite.title.prefix(1)).uppercased())
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(Color(UIColor.label))
                    }
                }
                .frame(width: 60, height: 60)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(UIColor.tertiarySystemBackground)))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color(UIColor.separator).opacity(0.5), lineWidth: 0.5))
                Text(verbatim: favourite.title)
                    .font(.system(size: 12))
                    .foregroundStyle(Color(UIColor.secondaryLabel))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: favourite.title))
        .modifier(SatchelFavouriteMenu(favourite: favourite))
    }
}

/// A new tab: recent artifacts to open, then favourites.
private struct SatchelBrowserStartView: View {
    let open: (String) -> Void
    @ObservedObject private var store = SatchelBrowserStore.shared
    @StateObject private var library = SatchelArtifactsModel()

    private var pages: [SatchelArtifact] {
        Array(library.artifacts.filter { $0.kind == .page }.prefix(6))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(verbatim: "Browser")
                    .font(SatchelUI.wordmarkFont(size: 28))
                    .padding(.top, 8)

                if !pages.isEmpty {
                    heading("Recent artifacts")
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 240), spacing: 14)],
                              alignment: .leading, spacing: 16) {
                        ForEach(pages) { item in
                            artifactTile(item)
                        }
                    }
                }

                heading("Favourites")
                if store.favourites.isEmpty {
                    Text("Open a page, then choose Add to Favourites from the menu.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 72, maximum: 96), spacing: 10)],
                              alignment: .leading, spacing: 16) {
                        ForEach(store.favourites) { favourite in
                            favouriteTile(favourite)
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task { await library.load() }
    }

    private func heading(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Color(UIColor.secondaryLabel))
            .padding(.top, 6)
            .accessibilityAddTraits(.isHeader)
    }

    private func artifactTile(_ item: SatchelArtifact) -> some View {
        Button {
            if let link = SatchelBrowserLink.browsable(item.url) {
                open(link.absoluteString)
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                SatchelArtifactThumbnail(item: item, height: 100)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                Text(verbatim: item.displayTitle)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color(UIColor.label))
                    .lineLimit(1)
                if !item.sessionTitle.isEmpty {
                    Text(verbatim: item.sessionTitle)
                        .font(.system(size: 12))
                        .foregroundStyle(Color(UIColor.secondaryLabel))
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
    }

    private func favouriteTile(_ favourite: SatchelFavourite) -> some View {
        Button {
            open(favourite.url)
        } label: {
            VStack(spacing: 6) {
                Group {
                    if let icon = store.icon(for: favourite) {
                        Image(uiImage: icon)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .padding(8)
                    } else {
                        Text(verbatim: String(favourite.title.prefix(1)).uppercased())
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(Color(UIColor.label))
                    }
                }
                .frame(width: 60, height: 60)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(UIColor.secondarySystemBackground)))
                Text(verbatim: favourite.title)
                    .font(.system(size: 12))
                    .foregroundStyle(Color(UIColor.secondaryLabel))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .modifier(SatchelFavouriteMenu(favourite: favourite))
    }
}

/// Hold a favourite to rename or remove it. Used wherever favourites are
/// shown, so the same choices are in both places.
private struct SatchelFavouriteMenu: ViewModifier {
    let favourite: SatchelFavourite
    @ObservedObject private var store = SatchelBrowserStore.shared

    func body(content: Content) -> some View {
        content
            .contextMenu {
                Button {
                    store.renaming = favourite
                } label: {
                    Label("Rename", systemImage: "pencil")
                }
                Button(role: .destructive) {
                    store.remove(favourite)
                } label: {
                    Label("Remove", systemImage: "trash")
                }
            }
    }
}

// MARK: - Tabs

/// Every open tab as a picture of its page.
private struct SatchelBrowserTabsView: View {
    @ObservedObject var pool: BrowserTabPool
    @Environment(\.dismiss) private var dismiss
    @State private var pictures: [Int: UIImage] = [:]

    private static let columns = [GridItem(.adaptive(minimum: 150, maximum: 240), spacing: 14)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 18) {
                        ForEach(pool.tabs) { tab in
                            card(tab)
                        }
                    }
                    // Tabs that chats have open, each under its chat and model.
                    SatchelChatTabsSection(own: pool)
                }
                .padding(16)
            }
            .navigationTitle("Tabs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    _ = pool.newTab()
                    dismiss()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(Color(UIColor.label))
                        .frame(width: 60, height: 60)
                        .background(Circle().fill(Color(UIColor.secondarySystemBackground)))
                }
                .disabled(pool.tabs.count >= SatchelBrowserKeys.tabLimit)
                .accessibilityLabel(Text("New tab"))
                .padding(.bottom, 8)
            }
            .onAppear { takePictures() }
        }
    }

    private func card(_ tab: BrowserTabPool.Tab) -> some View {
        let address = tab.manager.currentURL
        let title = tab.manager.pageTitle.isEmpty
            ? (address.isEmpty ? "New Tab" : SatchelBrowserLink.place(address))
            : tab.manager.pageTitle
        let selected = tab.id == pool.selectedTabId
        return Button {
            pool.selectedTabId = tab.id
            dismiss()
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack {
                    Color(UIColor.secondarySystemBackground)
                    if let picture = pictures[tab.id] {
                        Image(uiImage: picture)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    } else {
                        Image(systemName: address.isEmpty ? "plus.square.dashed" : "globe")
                            .font(.system(size: 26))
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(height: 170)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(selected ? Color.accentColor : Color(UIColor.separator), lineWidth: selected ? 2 : 1))
                Text(verbatim: title)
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
        .overlay(alignment: .topTrailing) {
            Button {
                close(tab.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(Color.black.opacity(0.55)))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(Text("Close tab"))
        }
    }

    private func close(_ id: Int) {
        SatchelHaptics.firm()
        _ = pool.closeTab(id: id)
        pictures[id] = nil
        // Never leave the browser with nothing in it.
        if pool.tabs.isEmpty { _ = pool.newTab() }
    }

    private func takePictures() {
        for tab in pool.tabs where !tab.manager.currentURL.isEmpty {
            let id = tab.id
            tab.manager.webView.takeSnapshot(with: nil) { image, _ in
                if let image { pictures[id] = image }
            }
        }
    }
}

// MARK: - More

private struct SatchelBrowserMoreView: View {
    @ObservedObject var pool: BrowserTabPool
    @ObservedObject var manager: BrowserUseManager
    let onFind: () -> Void
    let onHistory: () -> Void
    let onAddons: () -> Void
    let onSettings: () -> Void
    @ObservedObject private var store = SatchelBrowserStore.shared
    @AppStorage(SatchelBrowserKeys.reopenTabs) private var reopenTabs = true
    @AppStorage(SatchelBrowserKeys.autoReload) private var autoReload = true
    @AppStorage(SatchelBackgroundAudio.key) private var backgroundAudio = true
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false
    @State private var showsDownloads = false

    private var address: String { manager.currentURL }
    private var hasPage: Bool { !address.isEmpty && address != "about:blank" }

    var body: some View {
        NavigationStack {
            List {
                // What people reach for most, as large buttons at the top.
                Section {
                    HStack(spacing: 8) {
                        if let favourite = store.favourite(for: address) {
                            tile("Favourite", symbol: "star.fill", tint: .yellow) {
                                SatchelHaptics.tap()
                                store.remove(favourite)
                            }
                        } else {
                            tile("Favourite", symbol: "star") {
                                SatchelHaptics.tap()
                                store.add(title: manager.pageTitle, address: address, webView: manager.webView)
                            }
                            .disabled(!hasPage)
                        }
                        if let url = shareURL {
                            ShareLink(item: url) {
                                tileLabel("Share", symbol: "square.and.arrow.up", tint: .accentColor)
                            }
                            .buttonStyle(.plain)
                        } else {
                            tile("Share", symbol: "square.and.arrow.up") {}
                                .disabled(true)
                        }
                        tile("Find", symbol: "magnifyingglass") {
                            SatchelHaptics.tap()
                            onFind()
                        }
                        .disabled(!hasPage)
                        tile(copied ? "Copied" : "Copy Link", symbol: copied ? "checkmark" : "link") {
                            UIPasteboard.general.string = address
                            SatchelHaptics.tap()
                            copied = true
                        }
                        .disabled(!hasPage)
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }

                Section {
                    Button {
                        onHistory()
                    } label: {
                        row("History", symbol: "clock.arrow.circlepath")
                    }
                    Button {
                        onAddons()
                    } label: {
                        row("Add-ons", symbol: "puzzlepiece.extension")
                    }
                    Button {
                        SatchelHaptics.tap()
                        showsDownloads = true
                    } label: {
                        row("Downloads", symbol: "arrow.down.circle")
                    }
                    .sheet(isPresented: $showsDownloads) {
                        BrowserDownloadPanelSheet(sessionId: SatchelDownloads.sessionId) { _ in }
                    }
                }

                Section {
                    Picker(selection: $store.pageWidth) {
                        Text("Fit to Screen").tag(0)
                        Text("Phone").tag(390)
                        Text("Tablet").tag(820)
                        Text("Desktop").tag(1280)
                    } label: {
                        row("Page Width", symbol: "arrow.left.and.right")
                    }
                    .pickerStyle(.menu)
                    Toggle(isOn: $autoReload) {
                        row("Reload When a Chat Edits the File", symbol: "arrow.clockwise")
                    }
                    Toggle(isOn: $reopenTabs) {
                        row("Reopen Tabs Next Time", symbol: "square.on.square")
                    }
                    Toggle(isOn: $backgroundAudio) {
                        row("Keep Playing in the Background", symbol: "speaker.wave.2")
                    }
                    Button {
                        onSettings()
                    } label: {
                        row("Browser Settings", symbol: "gearshape")
                    }
                } footer: {
                    Text("Page Width lays every tab out as a phone, tablet or desktop would see it, scaled to fit this screen. Background playing applies to pages opened after it is switched.")
                }

                Section {
                    Button(role: .destructive) {
                        SatchelHaptics.firm()
                        _ = pool.closeTab(id: pool.selectedTabId)
                        if pool.tabs.isEmpty { _ = pool.newTab() }
                        dismiss()
                    } label: {
                        Label("Close This Tab", systemImage: "xmark")
                    }
                }
            }
            // A solid sheet: at half height the system's glass let the page
            // show through and the first rows could not be read.
            .scrollContentBackground(.hidden)
            .background(Color(UIColor.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle(Text(verbatim: hasPage ? SatchelBrowserLink.place(address) : "Browser"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .satchelSolidSheet()
    }

    private var shareURL: URL? {
        guard hasPage, let url = URL(string: address), url.scheme == "http" || url.scheme == "https" else { return nil }
        return url
    }

    private func row(_ title: LocalizedStringKey, symbol: String) -> some View {
        Label {
            Text(title).foregroundStyle(Color(UIColor.label))
        } icon: {
            Image(systemName: symbol)
        }
    }

    private func tileLabel(_ title: LocalizedStringKey, symbol: String, tint: Color) -> some View {
        VStack(spacing: 7) {
            Image(systemName: symbol)
                .font(.system(size: 20))
                .foregroundStyle(tint)
                .frame(height: 24)
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color(UIColor.label))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 72)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill(Color(UIColor.secondarySystemGroupedBackground)))
        .contentShape(Rectangle())
    }

    private func tile(_ title: LocalizedStringKey, symbol: String, tint: Color = .accentColor,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            tileLabel(title, symbol: symbol, tint: tint)
        }
        .buttonStyle(.plain)
    }
}

private extension View {
    /// An opaque sheet background where the system allows setting one.
    @ViewBuilder
    func satchelSolidSheet() -> some View {
        if #available(iOS 16.4, *) {
            presentationBackground(Color(UIColor.systemGroupedBackground))
        } else {
            self
        }
    }
}


// MARK: - Search engine

/// Where the address bar sends words that are not an address.
/// Chosen in Settings > Browser.
enum SatchelSearchEngine: String, CaseIterable, Identifiable {
    case google, duckDuckGo, bing, brave, startpage, ecosia, kagi

    static let key = "satchel.browser.searchEngine"

    var id: String { rawValue }

    var name: String {
        switch self {
        case .google: return "Google"
        case .duckDuckGo: return "DuckDuckGo"
        case .bing: return "Bing"
        case .brave: return "Brave Search"
        case .startpage: return "Startpage"
        case .ecosia: return "Ecosia"
        case .kagi: return "Kagi"
        }
    }

    /// The search page, to which the words are added as "q".
    private var base: String {
        switch self {
        case .google: return "https://www.google.com/search"
        case .duckDuckGo: return "https://duckduckgo.com/"
        case .bing: return "https://www.bing.com/search"
        case .brave: return "https://search.brave.com/search"
        case .startpage: return "https://www.startpage.com/sp/search"
        case .ecosia: return "https://www.ecosia.org/search"
        case .kagi: return "https://kagi.com/search"
        }
    }

    static var current: SatchelSearchEngine {
        UserDefaults.standard.string(forKey: key).flatMap(SatchelSearchEngine.init(rawValue:)) ?? .google
    }

    func address(for words: String) -> String? {
        var query = URLComponents(string: base)
        query?.queryItems = [URLQueryItem(name: "q", value: words)]
        return query?.url?.absoluteString
    }
}

/// The row in Settings > Browser that picks the search engine.
struct SatchelSearchEngineSection: View {
    @AppStorage(SatchelSearchEngine.key) private var engine = SatchelSearchEngine.google.rawValue

    var body: some View {
        Section {
            Picker("Search Engine", selection: $engine) {
                ForEach(SatchelSearchEngine.allCases) { choice in
                    Text(verbatim: choice.name).tag(choice.rawValue)
                }
            }
        } footer: {
            Text("Used when you type words into the address bar. Models searching the web for a chat are not affected.")
        }
    }
}
