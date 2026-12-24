//
//  ContentView+Layout.swift
//  Minis - home screen (session list, navigation, settings entry)
//
//  ContentView, layout: `splitLayout` (NavigationSplitView for iPad / wide
//  windows), `stackLayout` (NavigationStack for iPhone / narrow windows) and
//  the split view's `detailView`. `body` picks one by width.
//
//  Map of the ContentView files: ContentView/ContentView.swift.
//

import SwiftUI

private let shareLog = AppLogger(category: "Share")
private let draftLog = AppLogger(category: "DraftSession")

extension ContentView {
    // MARK: - Split Layout (iPad / wide window)

    var splitLayout: some View {
        // [T-ios-gh29-font-scale-split-column] App-base font scale for the iPad
        // split view. `appFontScale()` is environment-based (`.dynamicTypeSize`),
        // and SwiftUI environment does NOT bridge across NavigationSplitView's
        // per-column UIHostingController boundaries — applying it on the
        // container (the previous GH#29 fix) left the column contents unscaled,
        // which is why the font slider still didn't take effect on iPad/Mac.
        // Apply it INSIDE each column instead so the modifier lands on the
        // hosting boundary's inner side and reaches the content. The earlier
        // session-switch / tap lag is a separate issue (ChatSession Array `==`
        // in SwiftUI's transaction flush; an A/B test confirmed the font
        // injection is not its cause), so per-column injection is safe here.
        NavigationSplitView(columnVisibility: $columnVisibility) {
            sessionList(useNavigationLinks: false)
                .appFontScale()
        } detail: {
            detailView
                .appFontScale()
        }
    }

    // MARK: - Stack Layout (iPhone / narrow window)

    var stackLayout: some View {
        NavigationStack(path: $navigationPath) {
            sessionList(useNavigationLinks: true)
                .navigationDestination(for: String.self) { id in
                    // `.id(id)` mirrors detailView (iPad): navigationDestination
                    // views are identified by stack depth, not path value, so
                    // replacing the top element in place (menu "New Chat" swaps
                    // [current] → [draft]) would otherwise reuse the old view's
                    // @StateObject vm and nothing visibly changes.
                    if id.hasPrefix("remote:") {
                        let parts = id.split(separator: ":", maxSplits: 2)
                        if parts.count == 3 {
                            AIChatView(sessionId: String(parts[2]), remoteDeviceId: String(parts[1]))
                                .id(id)
                        }
                    } else {
                        AIChatView(sessionId: Self.isNewSessionId(id) ? nil : id, draftId: Self.isNewSessionId(id) ? id : nil, initialGroupId: Self.extractGroupId(from: id))
                            .id(id)
                            .onAppear {
                                if currentStackSessionId != id {
                                    currentStackSessionId = id
                                    // [T-ios-stacknav-transition-attributegraph-race]
                                    // Keep the outgoing-id tracker in lockstep.
                                    // This branch fires exactly when the two
                                    // have DIVERGED — the "swallowed push left
                                    // currentStackSessionId set to a target
                                    // that never appeared" case documented on
                                    // the .moveInputToSession handler — and it
                                    // mounts a chat WITHOUT a navigationPath
                                    // change, so the observer that normally
                                    // maintains previousStackSessionId does not
                                    // run. Left unsynced, the next real
                                    // transition would suspend whichever id the
                                    // last observer pass recorded instead of
                                    // the vm actually on screen: the wrong vm
                                    // stalls and the real outgoing one keeps
                                    // publishing into its teardown.
                                    previousStackSessionId = id
                                }
                                SessionBadgeStore.shared.remove(.unread, for: id)
                                shareLog.info("🔄SESSION stackNav APPEAR id=\(id)")
                                HangDetector.mark("chat appear")  // [T-main-stall-marks]
                            }
                            .onDisappear {
                                shareLog.info("🔄SESSION stackNav DISAPPEAR id=\(id)")
                                HangDetector.mark("chat disappear")  // [T-main-stall-marks]
                            }
                    }
                }
        }
    }

    // MARK: - Drawer Layout (Satchel, iPhone / narrow window)

    @ViewBuilder
    var compactLayout: some View {
        if SatchelUI.usesDrawer {
            satchelDrawerLayout
        } else {
            stackLayout
        }
    }

    /// The chat fills the screen; the chat list slides in over it from the
    /// left and stops short of the right edge, so a strip of the chat stays
    /// visible and tapping it goes back.
    ///
    /// Built on the split view's parts: `detailView` shows whatever
    /// `selectedSessionId` names, and `isWideLayout` is held true so opening,
    /// creating and deleting chats all take the selection code paths. With no
    /// chat selected the list is shown, which is this layout's "home".
    var satchelDrawerLayout: some View {
        GeometryReader { geo in
            // During first-run setup the list is the whole screen.
            let onboarding = satchelIsOnboarding
            let drawerWidth = onboarding ? geo.size.width : max(260, min(geo.size.width - 64, 400))
            let isOpen = satchelDrawerOpen || (selectedSessionId == nil && satchelTool == nil)
            // Where the list sits: 0 is fully open, -(width + 24) is put away.
            // A drag moves it between the two.
            let drawerTravel = drawerWidth + 24
            let drawerOffset = min(0, max(-drawerTravel, (isOpen ? 0 : -drawerTravel) + satchelDrawerDrag))
            let drawerShown = Double(1 + drawerOffset / drawerTravel)
            ZStack(alignment: .leading) {
                satchelDetailArea(isCovered: isOpen)
                // A thin strip along the leading edge: swipe right to open.
                // Not over the browser, where that swipe goes back a page;
                // the browser opens the list itself when there is no page
                // to go back to.
                .overlay(alignment: .leading) {
                    Color.clear
                        .frame(width: satchelTool == .browser ? 0 : 24)
                        .contentShape(Rectangle())
                        // The list follows the finger, then settles open or
                        // shut depending on how far and how fast it was pulled.
                        .gesture(DragGesture(minimumDistance: 8)
                            .onChanged { value in
                                satchelDrawerDrag = max(0, value.translation.width)
                            }
                            .onEnded { value in
                                let opens = value.translation.width > 80 || value.predictedEndTranslation.width > 220
                                withAnimation(SatchelStyle.move) {
                                    satchelDrawerDrag = 0
                                    if opens { openSatchelDrawer() }
                                }
                            })
                }
                .accessibilityHidden(isOpen)

                Color.black.opacity(0.45 * drawerShown)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { satchelDrawerOpen = false }
                    .gesture(DragGesture(minimumDistance: 8)
                        .onChanged { value in
                            satchelDrawerDrag = min(0, value.translation.width)
                        }
                        .onEnded { value in
                            let closes = value.translation.width < -60 || value.predictedEndTranslation.width < -200
                            withAnimation(SatchelStyle.move) {
                                satchelDrawerDrag = 0
                                if closes { satchelDrawerOpen = false }
                            }
                        })
                    .allowsHitTesting(isOpen)
                    .accessibilityHidden(true)

                NavigationStack {
                    sessionList(useNavigationLinks: true)
                        .appFontScale()
                }
                // The app's name, level with the bar's buttons and at the
                // leading edge. (A bar title is always centred, so it is
                // drawn over the bar instead.)
                .overlay(alignment: .topLeading) {
                    if !isSelecting, UIDevice.current.userInterfaceIdiom != .pad {
                        Text(verbatim: "Satchel")
                            .font(SatchelUI.wordmarkFont(size: 26))
                            .foregroundStyle(Color(UIColor.label))
                            .padding(.leading, 20)
                            .frame(height: 44)
                            .allowsHitTesting(false)
                            .accessibilityAddTraits(.isHeader)
                    }
                }
                .frame(width: drawerWidth)
                // The list is a panel with rounded trailing corners and a
                // faint line along that edge, so it and the strip of chat
                // beside it read as two panels. Both run to the screen's top
                // and bottom, past the safe areas.
                .mask {
                    SatchelPanelShape(radius: onboarding ? 0 : SatchelUI.panelCornerRadius)
                        .ignoresSafeArea()
                }
                .overlay {
                    SatchelPanelEdge(radius: SatchelUI.panelCornerRadius)
                        .stroke(Color(UIColor.separator), lineWidth: onboarding ? 0 : 1)
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                }
                .offset(x: drawerOffset)
                .allowsHitTesting(isOpen)
                .accessibilityHidden(!isOpen)
            }
            .animation(SatchelStyle.move, value: isOpen)
            .onChange(of: selectedSessionId) { newValue in
                satchelDrawerOpen = false
                // Opening a chat puts the tool away.
                if newValue != nil { satchelTool = nil }
            }
        }
    }

    /// What fills the screen beside the list: a chat, or a tool in its place.
    @ViewBuilder
    func satchelDetailArea(isCovered: Bool) -> some View {
        switch satchelTool {
        case .some(.terminal):
            NavigationStack {
                ISHTerminalView(onMenu: { openSatchelDrawer() }, isCovered: isCovered)
            }
        case .some(.browser):
            SatchelBrowserView(pool: browserPool,
                               onMenu: { openSatchelDrawer() },
                               onSettings: { activeToolSheet = .browserManagement })
        case .none:
            NavigationStack {
                detailView
                    .appFontScale()
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button {
                                openSatchelDrawer()
                            } label: {
                                Image(systemName: "line.3.horizontal")
                            }
                            .accessibilityLabel(Text("Menu"))
                        }
                    }
            }
        }
    }

    /// The browser as a sheet (iPad).
    var satchelBrowserSheet: some View {
        SatchelBrowserView(pool: browserPool,
                           onMenu: { activeToolSheet = nil },
                           onSettings: { activeToolSheet = .browserManagement },
                           closes: true)
            .modifier(WideSheetSizingModifier())
    }

    /// The browser's app-wide handlers, on whichever layout is showing.
    func satchelHooked<Content: View>(_ content: Content) -> some View {
        content
            // A background task has finished: say so on whatever is showing.
            .overlay(alignment: .top) {
                // A chat just started is known by a stand-in id until its
                // first message is saved, and by its real id after: both
                // count as the chat on screen.
                SatchelNoticeHost(openChatIds: satchelTool == nil
                                  ? [selectedSessionId, newSessionRealId, currentStackSessionId].compactMap { $0 }
                                  : [])
            }
            // "Open in Browser", from an artifact or a preview.
            .onReceive(NotificationCenter.default.publisher(for: .satchelOpenInBrowser)) { note in
                guard let url = note.object as? URL else { return }
                activeToolSheet = nil
                SatchelBrowserStore.shared.restoreIfNeeded(into: browserPool)
                browserPool.openURL(url)
                openSatchelTool(.browser)
            }
            // "Ask about this page": the message and its attachments are
            // staged for the chosen chat (or a new one), which is then opened
            // with them in its composer, ready to send.
            .onReceive(NotificationCenter.default.publisher(for: .satchelAskInChat)) { note in
                guard let request = note.object as? SatchelAskRequest else { return }
                let target = request.sessionId ?? Self.makeNewSessionId()
                activeToolSheet = nil
                ViewModelCache.pendingTransfer = ViewModelCache.PendingTransfer(
                    targetId: target, inputText: request.text, attachments: request.attachments)
                switchToSession(target)
            }
            // A notice about an app was tapped: show it.
            .onReceive(NotificationCenter.default.publisher(for: .satchelOpenApp)) { note in
                guard let id = note.object as? String else { return }
                SatchelAppStore.shared.pendingOpen = id
                activeToolSheet = .apps
            }
            // "Open chat", from the browser.
            .onReceive(NotificationCenter.default.publisher(for: .satchelOpenChat)) { note in
                guard let id = note.object as? String else { return }
                activeToolSheet = nil
                switchToSession(id)
            }
    }

    /// Show a tool in the chat's place (iPhone), or as it always opened (iPad).
    func openSatchelTool(_ tool: SatchelTool) {
        guard SatchelTool.opensInChatArea else {
            switch tool {
            case .terminal: showTerminal = true
            case .browser: activeToolSheet = .browser
            }
            return
        }
        satchelTool = tool
        // No chat is "open" while a tool is, so picking any chat afterwards,
        // even the one that was up before, is a change and brings it back.
        selectedSessionId = nil
        satchelDrawerOpen = false
    }

    func openSatchelDrawer() {
        SatchelHaptics.tap()
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        satchelDrawerOpen = true
    }

    // MARK: - Detail View

    @ViewBuilder
    private var detailView: some View {
        if let id = selectedSessionId {
            // Draft sessions always pass nil — the VM creates a real session internally
            // on first send. The .id() ensures each draft gets its own View lifecycle.
            let isDraft = Self.isNewSessionId(id)
            let effectiveId: String? = isDraft ? nil : id
            AIChatView(sessionId: effectiveId, draftId: isDraft ? id : nil, initialGroupId: Self.extractGroupId(from: id))
                .id(id)
                .onAppear {
                    draftLog.info("🔑DRAFT detailView APPEAR id=\(id) effectiveId=\(effectiveId ?? "nil") isDraft=\(isDraft)")
                }
                .onDisappear {
                    draftLog.info("🔑DRAFT detailView DISAPPEAR id=\(id)")
                }
        } else {
            VStack(spacing: 12) {
                Image(systemName: "bubble.left.and.bubble.right")
                    .font(.system(size: 48))
                    .foregroundStyle(.secondary)
                Text("No Conversation Selected")
                    .font(.title3.bold())
                Text("Select a conversation or start a new one")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
