//
//  SatchelDriveViews.swift
//  Satchel
//
//  What the browser shows around "Do it in the browser": the composer that
//  starts a task, the banner and step line while a model works in the tab,
//  the question before anything that cannot be undone, and the result.
//

import SwiftUI
import UIKit
import WebKit

// MARK: - Composer

/// Opened by the browser's Ask button. Two ways to have a model help with
/// the page: in this tab while you watch, or from a chat in the background.
struct SatchelAskComposer: View {
    @ObservedObject var pool: BrowserTabPool
    @ObservedObject var manager: BrowserUseManager
    let tabId: Int
    /// Opened by Follow Up: start on the chat this tab's last task was in.
    var continuing: Bool = false
    @ObservedObject private var providers = ProviderConfigStore.shared
    @ObservedObject private var driver = SatchelDriver.shared
    @Environment(\.dismiss) private var dismiss
    @AppStorage("satchel.browser.askInBrowser") private var inBrowser = true
    @AppStorage("satchel.browser.anySite") private var anySite = false
    @State private var task = ""
    /// The chat the task goes to; nil is a new chat.
    @State private var targetId: String?
    /// A chat made here only so a model could be chosen for it. It is still
    /// "New chat" as far as the reader is concerned.
    @State private var madeChatId: String?
    @State private var chats: [ChatSession] = []
    @State private var showChatList = false
    @State private var showModelPicker = false
    @State private var confirming = false
    @FocusState private var taskFocused: Bool

    private var modelName: String { SatchelModelName.full(for: targetId, store: providers) }

    private var site: String? {
        guard let url = URL(string: manager.currentURL), url.scheme == "http" || url.scheme == "https",
              let host = url.host?.lowercased() else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// The chat an artifact page belongs to, read from its address.
    private var owningChatId: String? {
        guard let url = URL(string: manager.currentURL), url.scheme == "minis", url.host == "session" else { return nil }
        return url.pathComponents.dropFirst().first
    }

    private var trimmedTask: String { task.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(spacing: 8) {
                        modeCard(title: "In the browser", detail: "It works in this tab while you watch",
                                 symbol: "cursorarrow.rays", selected: inBrowser) { inBrowser = true }
                        modeCard(title: "From chat", detail: "It works in the background and tells you when it has finished",
                                 symbol: "bubble.left.and.text.bubble.right", selected: !inBrowser) { inBrowser = false }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        caption("What should it do?")
                        TextField("For example: find the cheapest direct flight and put it in a table",
                                  text: $task, axis: .vertical)
                            .lineLimit(3...7)
                            .focused($taskFocused)
                            .padding(12)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color(UIColor.secondarySystemBackground)))
                    }

                    if inBrowser, let site {
                        VStack(alignment: .leading, spacing: 6) {
                            caption("Where it may go")
                            Picker("Where it may go", selection: $anySite) {
                                Text(verbatim: "Only \(site)").tag(false)
                                Text("Any site").tag(true)
                            }
                            .pickerStyle(.segmented)
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        caption("Chat and model")
                        VStack(spacing: 0) {
                            Menu {
                                Button {
                                    targetId = madeChatId
                                } label: {
                                    Label("New Chat", systemImage: isNewChat ? "checkmark" : "plus.bubble")
                                }
                                if !suggestedChats.isEmpty {
                                    Section("Recent") {
                                        ForEach(suggestedChats) { chat in
                                            Button {
                                                targetId = chat.id
                                            } label: {
                                                if chat.id == targetId {
                                                    Label(Self.title(of: chat), systemImage: "checkmark")
                                                } else {
                                                    Text(verbatim: Self.title(of: chat))
                                                }
                                            }
                                        }
                                    }
                                }
                                Section {
                                    Button {
                                        showChatList = true
                                    } label: {
                                        Label("Choose a Chat", systemImage: "list.bullet")
                                    }
                                }
                            } label: {
                                settingRow("Chat", value: chatName, symbol: "chevron.up.chevron.down")
                            }
                            .accessibilityLabel(Text("Chat"))
                            .accessibilityValue(Text(verbatim: chatName))
                            Divider().padding(.leading, 14)
                            Button {
                                showModelPicker = true
                            } label: {
                                settingRow("Model", value: modelName, symbol: "chevron.right")
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text("Model"))
                            .accessibilityValue(Text(verbatim: modelName))
                        }
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color(UIColor.secondarySystemBackground)))
                    }

                    Text(inBrowser
                         ? "It stops and asks before paying, booking or sending anything. The screen stays on while it works, and Satchel needs to stay open."
                         : (isNewChat
                            ? "It gets a picture of this page and works in a tab of its own. Read the result in the chat."
                            : "It gets a picture of this page and carries on in that chat, with what was said there before."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(16)
            }
            .navigationTitle("Ask")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(inBrowser ? "Start" : "Send") { go() }
                        .fontWeight(.semibold)
                        .disabled(trimmedTask.isEmpty || (inBrowser && driver.isActive))
                }
            }
            .onAppear {
                // A new chat unless this is a follow-up to the task just done.
                if targetId == nil, continuing { targetId = driver.chatId(forTab: tabId) ?? owningChatId }
                taskFocused = true
            }
            .task {
                let all = await ChatStore.shared.listSessions(limit: 60)
                chats = all.filter { !$0.isChild }
            }
            .sheet(isPresented: $showChatList) {
                SatchelChatChooser(chats: chats.filter { $0.id != madeChatId }, selectedId: isNewChat ? nil : targetId) { id in
                    targetId = id
                }
            }
            .sheet(isPresented: $showModelPicker) {
                NavigationStack {
                    SessionModelPicker(sessionId: targetId, existingSessionId: {
                        await newChatId()
                    })
                }
                .presentationDetents([.large])
            }
            .alert(Text(verbatim: "Let \(modelName) use this tab?"), isPresented: $confirming) {
                Button("Start") { startDriving() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("It can click, type and move between pages in this tab, signed in as you. It cannot see or touch your other tabs. It asks before paying, booking or sending anything, but keep an eye on it where money is involved. You can take over or stop at any time.")
            }
        }
        .presentationDetents([.medium, .large])
    }

    /// Picking a model needs a chat to set it on, so a new chat is made then.
    private func newChatId() async -> String {
        if let targetId { return targetId }
        let draft = ViewModelCache.shared.createDraft()
        let id = await draft.ensureSessionReturningId(reason: .intent)
        ViewModelCache.shared.cacheDraft(draft, sessionId: id)
        madeChatId = id
        targetId = id
        return id
    }

    private var isNewChat: Bool { targetId == nil || targetId == madeChatId }

    private var chatName: String {
        guard !isNewChat, let id = targetId else { return "New chat" }
        if let chat = chats.first(where: { $0.id == id }) { return Self.title(of: chat) }
        return "Earlier chat"
    }

    /// The chat this tab's last task was in and the chat that made this page
    /// come first, then the most recent.
    private var suggestedChats: [ChatSession] {
        let usable = chats.filter { $0.id != madeChatId }
        let first = [driver.chatId(forTab: tabId), owningChatId].compactMap { $0 }
        let lead = first.compactMap { id in usable.first(where: { $0.id == id }) }
        let rest = usable.filter { chat in !lead.contains(where: { $0.id == chat.id }) }
        return Array((lead + rest).prefix(6))
    }

    static func title(of chat: ChatSession) -> String {
        let title = (chat.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? "Untitled chat" : title
    }

    private func settingRow(_ label: String, value: String, symbol: String) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: label)
                .foregroundStyle(Color(UIColor.label))
            Spacer(minLength: 8)
            Text(verbatim: value)
                .foregroundStyle(Color(UIColor.secondaryLabel))
                .lineLimit(1)
                .truncationMode(.middle)
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color(UIColor.tertiaryLabel))
        }
        .font(.system(size: 15))
        .padding(.horizontal, 14)
        .frame(minHeight: 48)
        .contentShape(Rectangle())
    }

    private func caption(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Color(UIColor.secondaryLabel))
    }

    private func modeCard(title: String, detail: String, symbol: String, selected: Bool,
                          action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(selected ? Color.white : Color(UIColor.label))
                    .frame(width: 40, height: 40)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(selected ? Color.accentColor : Color(UIColor.tertiarySystemFill)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color(UIColor.label))
                    Text(verbatim: detail)
                        .font(.system(size: 13))
                        .foregroundStyle(Color(UIColor.secondaryLabel))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22))
                    .foregroundStyle(selected ? Color.accentColor : Color(UIColor.tertiaryLabel))
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(selected ? Color.accentColor.opacity(0.14) : Color(UIColor.secondarySystemBackground)))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(selected ? Color.accentColor : Color.clear, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private func go() {
        if inBrowser {
            if driver.hasConfirmed(modelName) {
                startDriving()
            } else {
                confirming = true
            }
            return
        }
        let text = trimmedTask
        let title = manager.pageTitle
        let address = manager.currentURL
        let target = targetId
        manager.webView.takeSnapshot(with: nil) { image, _ in
            SatchelDriver.shared.sendToChat(task: text, title: title, address: address,
                                            picture: image, targetSessionId: target)
        }
        dismiss()
    }

    private func startDriving() {
        driver.markConfirmed(modelName)
        let leash: SatchelDriver.Leash
        if let site, !anySite {
            leash = .site(site)
        } else {
            leash = .anywhere
        }
        driver.start(task: trimmedTask, pool: pool, tabId: tabId, title: manager.pageTitle,
                     address: manager.currentURL, targetSessionId: targetId, leash: leash)
        dismiss()
    }
}

// MARK: - While it works

/// The banner over the page: which model has the tab, and the way to step in.
struct SatchelDriveBanner: View {
    @ObservedObject var driver: SatchelDriver

    var body: some View {
        let paused = driver.phase == .paused
        HStack(spacing: 10) {
            Image(systemName: paused ? "pause.circle" : "sparkles")
                .font(.system(size: 18))
                .foregroundStyle(paused ? Color.orange : Color.accentColor)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: driver.modelName.isEmpty ? "Starting" : driver.modelName)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color(UIColor.label))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(paused ? "Paused. This tab is yours." : "is driving this tab")
                    .font(.system(size: 12))
                    .foregroundStyle(Color(UIColor.secondaryLabel))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Button {
                if paused { driver.handBack() } else { driver.takeOver() }
            } label: {
                Text(paused ? "Hand Back" : "Take Over")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 12)
                    .frame(height: 36)
                    .background(Capsule().fill(paused ? Color.orange : Color.accentColor))
            }
            .disabled(driver.phase == .starting)
        }
        .padding(.leading, 14)
        .padding(.trailing, 10)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.regularMaterial))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
            .stroke(paused ? Color.orange : Color.accentColor, lineWidth: 1))
        .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
        .padding(.horizontal, 10)
        .padding(.top, 8)
    }
}

/// The line above the address bar: what it is doing now, how many steps in,
/// and how long it has been going.
struct SatchelDriveStrip: View {
    @ObservedObject var driver: SatchelDriver

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(driver.phase == .paused ? Color.orange : Color.accentColor)
                .frame(width: 8, height: 8)
                .modifier(SatchelPulse(active: driver.phase == .driving))
            Text(verbatim: driver.stepText.isEmpty ? "Working" : driver.stepText)
                .font(.system(size: 13))
                .foregroundStyle(Color(UIColor.label))
                .lineLimit(1)
            Spacer(minLength: 4)
            if let start = driver.startedAt {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(verbatim: "Step \(driver.stepCount) · " + Self.clock(context.date.timeIntervalSince(start)))
                        .font(.system(size: 12))
                        .monospacedDigit()
                        .foregroundStyle(Color(UIColor.secondaryLabel))
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color(UIColor.tertiarySystemFill)))
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        return "\(total / 60):" + String(format: "%02d", total % 60)
    }
}

/// A ring where the model has just clicked.
struct SatchelClickMark: View {
    @State private var grown = false

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.accentColor, lineWidth: 2)
                .background(Circle().fill(Color.accentColor.opacity(0.2)))
                .frame(width: 44, height: 44)
                .scaleEffect(grown ? 1 : 0.4)
                .opacity(grown ? 0 : 1)
            Circle()
                .fill(Color.accentColor)
                .frame(width: 10, height: 10)
                .opacity(grown ? 0 : 1)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            withAnimation(.easeOut(duration: 1.1)) { grown = true }
        }
    }
}

// MARK: - It asks first

/// Shown when the model is about to press something that cannot be undone.
struct SatchelApprovalView: View {
    let approval: SatchelDriver.Approval
    @ObservedObject var driver: SatchelDriver

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 20))
                    .foregroundStyle(Color.orange)
                Text("It is asking first")
                    .font(.system(size: 18, weight: .bold))
            }
            Text(verbatim: "\(driver.modelName) wants to press \u{201C}\(approval.label)\u{201D} on \(approval.site).")
                .font(.system(size: 15))
            Text("This looks like something that cannot be undone.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button {
                    driver.decide(.deny)
                } label: {
                    Text("Don't Allow")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(Color.white)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .background(Capsule().fill(Color.accentColor))
                }
                Button {
                    driver.decide(.takeOver)
                } label: {
                    Text("I'll Do It Myself")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color(UIColor.label))
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .overlay(Capsule().stroke(Color(UIColor.separator), lineWidth: 1))
                }
            }
            Button {
                driver.decide(.allow)
            } label: {
                Text("Allow This Once")
                    .font(.system(size: 14))
                    .foregroundStyle(Color(UIColor.secondaryLabel))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
        }
        .padding(20)
        .presentationDetents([.height(330)])
        .interactiveDismissDisabled()
    }
}

// MARK: - The result

/// Sits over the page once a task has ended: what happened, any file it
/// made, and where to go next.
struct SatchelDriveResult: View {
    @ObservedObject var driver: SatchelDriver
    let onOpenLink: (URL) -> Void
    let onFollowUp: () -> Void

    private var headline: String {
        let time: String
        if let start = driver.startedAt, let end = driver.finishedAt {
            time = SatchelDriveStrip.clock(end.timeIntervalSince(start))
        } else {
            time = ""
        }
        switch driver.phase {
        case .finished:
            let steps = driver.stepCount == 1 ? "1 step" : "\(driver.stepCount) steps"
            return time.isEmpty ? "Done, \(steps)" : "Done in \(time), \(steps)"
        case .stopped:
            return "Stopped"
        case .failed:
            return "Could not do it"
        default:
            return ""
        }
    }

    private var detail: String {
        switch driver.phase {
        case .failed(let reason):
            return reason
        case .finished:
            if !driver.usedBrowser {
                let note = "It answered without using the browser."
                return driver.summary.isEmpty ? note : note + " " + driver.summary
            }
            return driver.summary
        default:
            return ""
        }
    }

    var body: some View {
        let failed: Bool = { if case .failed = driver.phase { return true }; return false }()
        let tint: Color = driver.phase == .finished ? .green : (failed ? .orange : Color(UIColor.secondaryLabel))
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: driver.phase == .finished ? "checkmark.circle" : (failed ? "exclamationmark.triangle" : "stop.circle"))
                    .font(.system(size: 18))
                    .foregroundStyle(tint)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: headline)
                        .font(.system(size: 14, weight: .semibold))
                    if !driver.modelName.isEmpty {
                        Text(verbatim: driver.modelName)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                Button {
                    driver.dismissResult()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 36, height: 36)
                }
                .accessibilityLabel(Text("Dismiss"))
            }
            if !detail.isEmpty {
                Text(verbatim: detail)
                    .font(.system(size: 14))
                    .lineLimit(8)
            }
            if driver.phase == .finished, driver.sessionId != nil {
                Text("This is the start of the reply. The whole of it, and every step, is in the chat.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            if let link = driver.resultLink {
                Button {
                    onOpenLink(link.url)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: link.symbol)
                            .foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: link.title)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Color(UIColor.label))
                                .lineLimit(1)
                            Text(verbatim: "\(link.kindLabel) · Tap to open")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 52)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(UIColor.tertiarySystemFill)))
                }
                .buttonStyle(.plain)
            }
            HStack(spacing: 8) {
                if let id = driver.sessionId {
                    Button("Read Full Reply") {
                        driver.dismissResult()
                        NotificationCenter.default.post(name: .satchelOpenChat, object: id)
                    }
                    .buttonStyle(.borderedProminent)
                }
                Button("Follow Up") { onFollowUp() }
                    .buttonStyle(.bordered)
            }
            .controlSize(.regular)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.regularMaterial))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(tint.opacity(0.7), lineWidth: 1))
        .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
        .padding(.horizontal, 10)
        .padding(.top, 8)
    }
}

/// After "From chat": where the task went, with a way to go and look.
struct SatchelSentNotice: View {
    let sent: SatchelDriver.Sent
    @ObservedObject var driver: SatchelDriver

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: 18))
                .foregroundStyle(Color.green)
            VStack(alignment: .leading, spacing: 1) {
                Text("Sent to a chat")
                    .font(.system(size: 14, weight: .semibold))
                Text(verbatim: "\(sent.modelName) is working in the background")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Button("Open Chat") {
                driver.sent = nil
                NotificationCenter.default.post(name: .satchelOpenChat, object: sent.sessionId)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            Button {
                driver.sent = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 36)
            }
            .accessibilityLabel(Text("Dismiss"))
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.regularMaterial))
        .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
    }
}


/// Every chat, to send a task to one of them.
struct SatchelChatChooser: View {
    let chats: [ChatSession]
    let selectedId: String?
    let onChoose: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        let needle = query.trimmingCharacters(in: .whitespaces)
        let shown = needle.isEmpty ? chats : chats.filter {
            SatchelAskComposer.title(of: $0).localizedCaseInsensitiveContains(needle)
        }
        NavigationStack {
            List {
                if shown.isEmpty {
                    Text(needle.isEmpty ? "No chats yet." : "No chat matches.")
                        .foregroundStyle(.secondary)
                }
                ForEach(shown) { chat in
                    Button {
                        onChoose(chat.id)
                        dismiss()
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: SatchelAskComposer.title(of: chat))
                                    .foregroundStyle(Color(UIColor.label))
                                    .lineLimit(1)
                                Text(chat.updatedAt, style: .relative)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 8)
                            if chat.id == selectedId {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                    }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: Text("Search chats"))
            .navigationTitle("Send to a Chat")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}
