//
//  SatchelDriver.swift
//  Satchel
//
//  "Do it in the browser": a model works in the tab the user is looking at.
//
//  A chat's browser tool acts on whichever browser the chat holds. For the
//  length of one task the chat is pointed at the user's browser and lent one
//  tab in it. The pool's own rule, that an agent may use only tabs it owns,
//  then keeps it out of every other tab. Before each of its actions the
//  driver is asked first (BrowserTabPool.actionGate): that is where the site
//  limit is enforced and where it pauses before anything that looks like
//  paying or booking.
//

import Combine
import SwiftUI
import UIKit
import WebKit

extension Notification.Name {
    /// Open the chat whose id is the notification's object.
    static let satchelOpenChat = Notification.Name("satchelOpenChat")
}

@MainActor
final class SatchelDriver: ObservableObject {
    static let shared = SatchelDriver()

    enum Phase: Equatable {
        case starting
        case driving
        /// The user took over; the model waits.
        case paused
        case finished
        case stopped
        case failed(String)
    }

    enum Leash: Equatable {
        case site(String)
        case anywhere
    }

    enum Decision {
        case allow, deny, takeOver
    }

    /// Something the model wants to press that cannot be undone.
    struct Approval: Identifiable {
        let id = UUID()
        let label: String
        let site: String
    }

    /// Where the model last clicked, in the page's own coordinates.
    struct Click: Equatable {
        let id: UUID
        let x: CGFloat
        let y: CGFloat
    }

    /// A task handed to a chat to do in the background.
    struct Sent: Identifiable {
        let id = UUID()
        let sessionId: String
        let modelName: String
    }

    /// nil when nothing is being driven and there is no result to show.
    @Published private(set) var phase: Phase? {
        didSet {
            guard phase != oldValue else { return }
            switch phase {
            case .finished: SatchelHaptics.done()
            case .failed: SatchelHaptics.failed()
            case .paused, .stopped: SatchelHaptics.firm()
            default: break
            }
        }
    }
    @Published private(set) var modelName = ""
    @Published private(set) var tabId: Int?
    @Published private(set) var sessionId: String?
    @Published private(set) var stepText = ""
    @Published private(set) var stepCount = 0
    @Published private(set) var startedAt: Date?
    @Published private(set) var finishedAt: Date?
    @Published private(set) var summary = ""
    @Published private(set) var resultLink: SatchelArtifactLink?
    @Published private(set) var usedBrowser = false
    @Published private(set) var click: Click?
    @Published var approval: Approval?
    @Published var sent: Sent?

    private weak var pool: BrowserTabPool?
    private var chat: AIChatViewModel?
    private var chatsOwnPool: BrowserTabPool?
    private var leash: Leash = .anywhere
    private var watchers = Set<AnyCancellable>()
    private var approvalContinuation: CheckedContinuation<Decision, Never>?
    private var messagesBefore = 0
    /// The chat each tab's tasks go to, so a follow-up continues it.
    private var chatByTab: [Int: String] = [:]

    private static let confirmedKey = "satchel.browser.confirmedModels"

    private init() {}

    var isActive: Bool {
        phase == .starting || phase == .driving || phase == .paused
    }

    func isDriving(tab id: Int) -> Bool { isActive && tabId == id }

    func chatId(forTab id: Int) -> String? { chatByTab[id] }

    // MARK: First-time confirmation, per model

    func hasConfirmed(_ model: String) -> Bool {
        (UserDefaults.standard.stringArray(forKey: Self.confirmedKey) ?? []).contains(model)
    }

    func markConfirmed(_ model: String) {
        var known = UserDefaults.standard.stringArray(forKey: Self.confirmedKey) ?? []
        guard !known.contains(model) else { return }
        known.append(model)
        UserDefaults.standard.set(known, forKey: Self.confirmedKey)
    }

    // MARK: Finding the chat

    /// The chat's live state: the one in memory, loaded from disk if it was
    /// not, or a brand-new chat when `sessionId` is nil. The same steps the
    /// Shortcuts actions take before sending into a chat that is not open.
    private func resolveChat(_ sessionId: String?) async -> AIChatViewModel? {
        if let sessionId {
            let (cached, isNew) = ViewModelCache.shared.getOrCreate(for: sessionId)
            if isNew { await cached.loadSession() }
            return cached
        }
        let draft = ViewModelCache.shared.createDraft()
        _ = await draft.ensureSessionReturningId()
        guard let id = draft.sessionId else { return nil }
        ViewModelCache.shared.cacheDraft(draft, sessionId: id)
        return draft
    }

    // MARK: Do it in the browser

    func start(task: String, pool: BrowserTabPool, tabId: Int, title: String, address: String,
               targetSessionId: String?, leash: Leash) {
        guard !isActive else { return }
        reset()
        phase = .starting
        self.pool = pool
        self.tabId = tabId
        self.leash = leash
        startedAt = Date()
        stepText = "Getting ready"
        Task { @MainActor in
            guard let vm = await resolveChat(targetSessionId), let id = vm.sessionId else {
                phase = .failed("Could not start a chat for this task.")
                return
            }
            guard !vm.isProcessing else {
                phase = .failed("That chat is busy with another request. Try again when it has finished.")
                return
            }
            guard pool.tabs.contains(where: { $0.id == tabId }) else {
                phase = .failed("That tab was closed.")
                return
            }
            chat = vm
            sessionId = id
            chatByTab[tabId] = id
            modelName = SatchelModelName.full(for: id)
            messagesBefore = vm.messages.count

            chatsOwnPool = vm.browserTabPool
            pool.lend(tabId: tabId, to: id)
            pool.popupOwner = id
            pool.actionGate = { [weak self] input, manager in
                guard let self else { return nil }
                return await self.check(input, manager: manager)
            }
            vm.browserTabPool = pool
            IdleTimerLease.set(.browserDriving, held: true, reason: "a model is working in the browser")

            watch(vm)
            phase = .driving
            vm.send(overrideText: Self.message(task: task, title: title, address: address, leash: leash))
        }
    }

    private static func message(task: String, title: String, address: String, leash: Leash) -> String {
        var lines = [task, ""]
        lines.append("You are working in the browser tab I have open and am watching: "
                     + (title.isEmpty ? address : "\(title) (\(address))") + ".")
        lines.append("Use your browser tool in that tab. It is already your current tab, so act there rather than opening the page again.")
        lines.append("If a page opens a link in a new tab, that tab is yours too: list your tabs and switch to it.")
        switch leash {
        case .site(let host):
            lines.append("Stay on \(host). Do not go to other sites.")
        case .anywhere:
            lines.append("You may go to other sites if the task needs them.")
        }
        lines.append("Before you pay, book, place an order, or send or submit anything in my name, stop and ask me first.")
        lines.append("If I asked for results, save them as a file and link it in your reply.")
        return lines.joined(separator: "\n")
    }

    /// Follows the chat while it works: a step line for the strip, and the
    /// end of the run.
    private func watch(_ vm: AIChatViewModel) {
        watchers.removeAll()
        vm.$isProcessing
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] processing in
                if !processing { self?.finish() }
            }
            .store(in: &watchers)
        Timer.publish(every: 0.7, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                self?.refresh()
            }
            .store(in: &watchers)
    }

    private func refresh() {
        guard let chat, isActive else { return }
        var count = 0
        var latest = ""
        for message in chat.messages.dropFirst(messagesBefore) where message.role == .assistant {
            for block in message.blocks where block.toolUseId != nil {
                count += 1
                if case .browserTool = block.kind { usedBrowser = true }
                if let text = block.toolSummary, !text.isEmpty { latest = text }
            }
        }
        if count != stepCount { stepCount = count }
        if !latest.isEmpty, latest != stepText, phase == .driving { stepText = latest }
        // The chat never started: no provider, or the send was refused.
        if let startedAt, phase == .driving, !chat.isProcessing,
           chat.messages.count <= messagesBefore, Date().timeIntervalSince(startedAt) > 10 {
            release()
            phase = .failed("The chat did not start. Open it to check its model and provider.")
        }
    }

    private func finish() {
        guard isActive else { return }
        refresh()
        var text = ""
        if let chat, let last = chat.messages.dropFirst(messagesBefore).last(where: { $0.role == .assistant }) {
            // The answer is what was written after the last step. Text from
            // before that is the model thinking aloud along the way.
            var answer: [String] = []
            for block in last.blocks.reversed() {
                switch block.kind {
                case .text:
                    if !block.content.isEmpty { answer.insert(block.content, at: 0) }
                case .thinking, .info:
                    continue
                default:
                    break
                }
                if case .text = block.kind { continue }
                if case .thinking = block.kind { continue }
                if case .info = block.kind { continue }
                break
            }
            text = answer.joined(separator: "\n\n")
        }
        resultLink = SatchelArtifactLinks.links(in: text).first
        summary = Self.plain(text)
        finishedAt = Date()
        release()
        phase = .finished
    }

    /// The first few lines of a reply with its Markdown marks taken out.
    private static func plain(_ markdown: String) -> String {
        var text = hideArtifactLinkOnlyLines(markdown)
        text = text.replacingOccurrences(of: #"\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        text = text.replacingOccurrences(of: #"[*_`#>]"#, with: "", options: .regularExpression)
        let lines = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let joined = lines.prefix(4).joined(separator: " ")
        return joined.count > 260 ? String(joined.prefix(257)) + "..." : joined
    }

    // MARK: Control

    func takeOver() {
        guard phase == .driving else { return }
        chat?.browserTakeoverActive = true
        phase = .paused
        stepText = "Waiting for you"
    }

    func handBack() {
        guard phase == .paused else { return }
        chat?.resumeFromBrowserTakeover()
        phase = .driving
        stepText = "Carrying on"
    }

    func stop() {
        guard isActive else { return }
        let running = chat
        finishedAt = Date()
        release()
        running?.cancel()
        phase = .stopped
    }

    /// Clears a finished, stopped or failed result from the screen.
    func dismissResult() {
        guard !isActive else { return }
        phase = nil
    }

    /// Gives the tab back and points the chat at its own browser again.
    private func release() {
        watchers.removeAll()
        if let pending = approvalContinuation {
            approvalContinuation = nil
            approval = nil
            pending.resume(returning: .deny)
        }
        if let chat, chat.browserTakeoverActive { chat.resumeFromBrowserTakeover() }
        if let pool {
            if let sessionId { pool.reclaim(from: sessionId) }
            pool.actionGate = nil
            pool.popupOwner = nil
            if let chat, chat.browserTabPool === pool, let own = chatsOwnPool {
                chat.browserTabPool = own
            }
        }
        chatsOwnPool = nil
        click = nil
        IdleTimerLease.set(.browserDriving, held: false, reason: "browser task ended")
    }

    private func reset() {
        phase = nil
        modelName = ""
        tabId = nil
        sessionId = nil
        stepText = ""
        stepCount = 0
        startedAt = nil
        finishedAt = nil
        summary = ""
        resultLink = nil
        usedBrowser = false
        click = nil
        chat = nil
    }

    // MARK: The check before each action

    /// Returns nil to let the action run, or the reason it may not.
    private func check(_ input: BrowserActionInput, manager: BrowserUseManager?) async -> String? {
        usedBrowser = true
        // The model has moved to another of its tabs (one a page opened, or
        // one it opened): what the user is watching moves with it.
        if let manager, let pool,
           let acting = pool.tabs.first(where: { $0.manager === manager })?.id, acting != tabId {
            tabId = acting
            if let sessionId { chatByTab[acting] = sessionId }
            pool.selectedTabId = acting
        }

        if case .site(let host) = leash, input.action == .navigate || input.action == .newTab,
           let raw = input.url, !raw.isEmpty,
           let target = URL(string: raw.contains("://") ? raw : "https://" + raw),
           target.scheme != "minis", let targetHost = target.host?.lowercased(),
           !(targetHost == host || targetHost.hasSuffix("." + host) || host.hasSuffix("." + targetHost)) {
            return "The user limited this task to \(host). Do not open other sites. If one is needed, stop and ask them."
        }

        guard input.action == .click || input.action == .type, let web = manager?.webView else { return nil }
        let target = await Self.describe(input, in: web)
        if input.action == .click, let x = target.x, let y = target.y {
            click = Click(id: UUID(), x: x, y: y)
        }
        guard input.action == .click, Self.cannotBeUndone(target.label) else { return nil }

        let site = SatchelBrowserLink.place(manager?.currentURL ?? "")
        switch await ask(Approval(label: target.label, site: site)) {
        case .allow:
            return nil
        case .deny:
            return "The user did not allow pressing \"\(target.label)\". Do not try it again. Tell them what you have found and ask how they want to proceed."
        case .takeOver:
            takeOver()
            return "The user chose to do this step themselves. Wait for them to hand back, then carry on from the page as it then is."
        }
    }

    private func ask(_ request: Approval) async -> Decision {
        stepText = "Asking before it presses \(request.label)"
        return await withCheckedContinuation { continuation in
            approvalContinuation = continuation
            approval = request
            SatchelHaptics.attention()
        }
    }

    /// The user's answer to an approval.
    func decide(_ decision: Decision) {
        approval = nil
        guard let pending = approvalContinuation else { return }
        approvalContinuation = nil
        pending.resume(returning: decision)
    }

    private static let riskyWords = try? NSRegularExpression(
        pattern: #"\b(pay( now)?|payment|purchase|buy( now)?|book now|book (this|flight|flights|trip|room|ticket|tickets)|place (your )?order|complete (your )?(order|booking|purchase)|confirm (and pay|booking|order|purchase|payment)|check ?out|subscribe|donate|send money|transfer)\b"#,
        options: [.caseInsensitive])

    private static func cannotBeUndone(_ label: String) -> Bool {
        guard !label.isEmpty, let riskyWords else { return false }
        return riskyWords.firstMatch(in: label, range: NSRange(label.startIndex..., in: label)) != nil
    }

    /// What the action is aimed at: the control's words, and where it is.
    private static func describe(_ input: BrowserActionInput, in web: WKWebView) async -> (label: String, x: CGFloat?, y: CGFloat?) {
        let selector = jsLiteral(input.selector ?? "")
        let x = input.coordinateX.map(String.init) ?? "null"
        let y = input.coordinateY.map(String.init) ?? "null"
        let script = """
        (function(sel,x,y){var e=null;try{if(sel){e=document.querySelector(sel);}else if(x!==null&&y!==null){e=document.elementFromPoint(x,y);}}catch(err){}
        if(!e){return JSON.stringify({label:'',x:x,y:y});}
        var b=e.closest('button,a,input,[role=button]')||e;var r=b.getBoundingClientRect();
        var t=(b.innerText||b.value||b.getAttribute('aria-label')||'').replace(/\\s+/g,' ').trim().slice(0,80);
        return JSON.stringify({label:t,x:sel?r.left+r.width/2:x,y:sel?r.top+r.height/2:y});})(\(selector),\(x),\(y))
        """
        let raw: String? = await withCheckedContinuation { continuation in
            web.evaluateJavaScript(script) { result, _ in
                continuation.resume(returning: result as? String)
            }
        }
        guard let raw, let data = raw.data(using: .utf8),
              let info = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ("", nil, nil)
        }
        let px = (info["x"] as? NSNumber).map { CGFloat(truncating: $0) }
        let py = (info["y"] as? NSNumber).map { CGFloat(truncating: $0) }
        return (info["label"] as? String ?? "", px, py)
    }

    private static func jsLiteral(_ text: String) -> String {
        guard !text.isEmpty, let data = try? JSONSerialization.data(withJSONObject: [text]),
              let json = String(data: data, encoding: .utf8) else { return "null" }
        return "(\(json)[0])"
    }

    // MARK: Do it from chat

    /// Sends the task to a chat to work on in the background, in its own
    /// tab, with a picture of the page attached.
    func sendToChat(task: String, title: String, address: String, picture: UIImage?, targetSessionId: String?) {
        Task { @MainActor in
            guard let vm = await resolveChat(targetSessionId), let id = vm.sessionId else { return }
            if vm.isProcessing {
                for await processing in vm.$isProcessing.values where !processing { break }
            }
            if let data = picture?.jpegData(compressionQuality: 0.85) {
                vm.addDataAttachment(data: data, fileName: "page.jpg")
            }
            var text = task + "\n\nPage: " + (title.isEmpty ? address : "\(title) (\(address))")
            text += "\nOpen it in your browser if you need to look at it or try it."
            vm.send(overrideText: text)
            let model = SatchelModelName.full(for: id)
            sent = Sent(sessionId: id, modelName: model)
            // Tell the user when it has finished, wherever they are by then.
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if vm.isProcessing {
                for await processing in vm.$isProcessing.values where !processing { break }
            }
            let failed = vm.messages.last(where: { $0.role == .assistant })?.error != nil
            SatchelNotice.shared.show(
                title: failed ? "Could not finish" : "Finished",
                detail: task, footnote: model, sessionId: id, failed: failed)
        }
    }
}
