import SwiftUI

// The frame of a native app: its tabs, its stacks of screens, its sheets,
// and each screen's list of pieces. The pieces themselves are in
// SatchelNativePieces.swift.

private struct SUIRunKey: EnvironmentKey {
    static let defaultValue: (SUINode?) -> Void = { _ in }
}

extension EnvironmentValues {
    /// Carries out an action from the screen a piece is on.
    var suiRun: (SUINode?) -> Void {
        get { self[SUIRunKey.self] }
        set { self[SUIRunKey.self] = newValue }
    }
}

// MARK: - The app

struct SatchelNativeAppView: View {
    @ObservedObject var session: SatchelNativeSession

    /// Nothing is presented over the app, so its own alerts can show.
    private var isFront: Bool { session.sheet == nil && session.cover == nil && !session.showsPlayer }

    var body: some View {
        root
            .tint(session.tint)
            // The app's own light or dark look, set from inside. Asking the
            // system for it (preferredColorScheme) is withdrawn the moment the
            // app is minimised, which changed the screen's appearance under
            // the closing animation: the app vanished at once and its icon
            // stayed hidden until the animation's time was up.
            .modifier(SUISchemeOverride(scheme: session.scheme))
            .environmentObject(session)
            .task { await session.loadIfNeeded() }
            .sheet(item: $session.sheet) { sheet in
                SUISheetHost(sheet: sheet, session: session)
            }
            .fullScreenCover(item: $session.cover) { cover in
                SUISheetHost(sheet: cover, session: session)
            }
            .sheet(isPresented: $session.showsPlayer) {
                SUINowPlaying(session: session)
                    .tint(session.tint)
                    .modifier(SUISchemeOverride(scheme: session.scheme))
                    .modifier(SUIDialogs(session: session, active: true))
            }
            .sheet(item: $session.share) { share in
                SUIActivityView(items: share.items)
            }
            .modifier(SUIDialogs(session: session, active: isFront))
            .overlay(alignment: .top) {
                if isFront { SUIToastView(session: session) }
            }
    }

    @ViewBuilder private var root: some View {
        if let manifest = session.manifest {
            let tabs = session.tabs
            if tabs.count > 1 {
                TabView(selection: $session.tab) {
                    ForEach(Array(tabs.enumerated()), id: \.offset) { index, tab in
                        SUIStackHost(stack: session.stack(index), rootPath: tab.text("screen"), session: session)
                            .tabItem {
                                Label(tab.text("title"), systemImage: SUISymbol.safe(tab.string("icon")))
                            }
                            .tag(index)
                    }
                }
            } else {
                SUIStackHost(stack: session.stack(0),
                             rootPath: tabs.first?.filled("screen") ?? manifest.filled("screen") ?? "/home",
                             session: session)
            }
        } else if let failure = session.failure {
            VStack(spacing: 0) {
                HStack {
                    SUIHostMenu(session: session)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                SUIFailure(error: failure, session: session) { session.reloadAll() }
            }
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// One stack of screens: a tab's, or a sheet's.
struct SUIStackHost: View {
    @ObservedObject var stack: SUIStack
    let rootPath: String
    let session: SatchelNativeSession
    /// In the app itself, not in a sheet over it.
    var main = true

    var body: some View {
        NavigationStack(path: $stack.path) {
            SUIScreenView(path: rootPath, session: session, isRoot: true, main: main)
                .id(rootPath)
                .navigationDestination(for: SUIRoute.self) { route in
                    SUIScreenView(path: route.path, session: session, isRoot: false, main: main)
                }
        }
        .environmentObject(stack)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if main { SUIMiniPlayer(session: session) }
        }
    }
}

struct SUISheetHost: View {
    let sheet: SUISheet
    @ObservedObject var session: SatchelNativeSession

    var body: some View {
        SUIStackHost(stack: sheet.stack, rootPath: sheet.path, session: session, main: false)
            .tint(session.tint)
            .modifier(SUISchemeOverride(scheme: session.scheme))
            .environmentObject(session)
            .modifier(SUIDialogs(session: session, active: true))
            .overlay(alignment: .top) { SUIToastView(session: session) }
    }
}

// MARK: - One screen

struct SUIScreenView: View {
    @EnvironmentObject private var session: SatchelNativeSession
    @EnvironmentObject private var stack: SUIStack
    @StateObject private var model: SUIScreenModel
    private let isRoot: Bool
    private let main: Bool

    init(path: String, session: SatchelNativeSession, isRoot: Bool, main: Bool) {
        _model = StateObject(wrappedValue: SUIScreenModel(path: path, session: session))
        self.isRoot = isRoot
        self.main = main
    }

    private func run(_ action: SUINode?) {
        session.run(action, in: SUIContext(screen: model, stack: stack))
    }

    private var refreshEvery: Double {
        let asked = model.node?.double("refresh") ?? 0
        return asked >= 1 ? min(asked, 3600) : 0
    }

    var body: some View {
        content
            .navigationTitle(Text(verbatim: model.node?.text("title") ?? ""))
            .navigationBarTitleDisplayMode((model.node?.bool("largeTitle", isRoot) ?? isRoot) ? .large : .inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if isRoot && main {
                        SUIHostMenu(session: session)
                    } else if isRoot {
                        Button("Done") {
                            session.sheet = nil
                            session.cover = nil
                        }
                    }
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    ForEach(Array((model.node?.nodes("toolbar") ?? []).enumerated()), id: \.offset) { _, item in
                        SUIToolbarButton(node: item, run: run)
                    }
                }
            }
            .modifier(SUISearch(model: model))
            .environmentObject(model)
            .environment(\.suiRun, run)
            // Fetched when the screen comes into view (so coming back to it
            // shows what is true now) and, after a pause, as a search is typed.
            .task(id: model.query) {
                if model.node != nil {
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    if Task.isCancelled { return }
                }
                await model.load(quiet: model.node != nil)
            }
            .task(id: refreshEvery) {
                let every = refreshEvery
                guard every >= 1 else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: UInt64(every * 1_000_000_000))
                    if Task.isCancelled { return }
                    await model.load(quiet: true)
                }
            }
            .onChange(of: session.revision) { _ in
                Task { await model.load(quiet: true) }
            }
    }

    @ViewBuilder private var content: some View {
        if let node = model.node {
            let items = node.nodes("items")
            if items.isEmpty, let empty = node.node("empty") {
                ScrollView {
                    SUIEmpty(node: empty).frame(maxWidth: .infinity)
                }
            } else {
                SUIList(items: items, grouped: Self.isGrouped(node, items))
            }
        } else if let failure = model.failure {
            SUIFailure(error: failure, session: session) {
                Task { await model.load() }
            }
        } else {
            SUIPlaceholderRows()
        }
    }

    /// Settings-style lists for screens that are mostly inputs, unless the
    /// screen says which it wants.
    private static func isGrouped(_ node: SUINode, _ items: [SUINode]) -> Bool {
        if let style = node.string("style") { return style == "grouped" }
        let inputs: Set<String> = ["field", "toggle", "picker", "slider", "stepper", "date", "photo"]
        for item in items {
            if inputs.contains(item.type) { return true }
            if item.type == "section", item.nodes("items").contains(where: { inputs.contains($0.type) }) { return true }
        }
        return false
    }
}

struct SUISearch: ViewModifier {
    @ObservedObject var model: SUIScreenModel

    func body(content: Content) -> some View {
        if let search = model.node?.node("search") {
            content.searchable(text: $model.query,
                               placement: .navigationBarDrawer(displayMode: .always),
                               prompt: Text(verbatim: search.filled("placeholder") ?? "Search"))
        } else {
            content
        }
    }
}

struct SUIList: View {
    @EnvironmentObject private var screen: SUIScreenModel
    let items: [SUINode]
    let grouped: Bool

    var body: some View {
        if grouped {
            list.listStyle(.insetGrouped)
        } else {
            list.listStyle(.plain)
        }
    }

    private var list: some View {
        List {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                SUITopLevel(item: item)
            }
        }
        .refreshable { await screen.load(quiet: true) }
        .scrollDismissesKeyboard(.interactively)
    }
}

/// A piece at the top of a screen: a section with a heading, or one row.
struct SUITopLevel: View {
    let item: SUINode

    var body: some View {
        if item.type == "section" {
            Section {
                ForEach(Array(item.nodes("items").enumerated()), id: \.offset) { _, child in
                    SUIListRow(item: child)
                }
            } header: {
                SUISectionHeader(node: item)
            } footer: {
                if let footer = item.filled("footer") {
                    Text(verbatim: footer)
                }
            }
        } else {
            SUIListRow(item: item)
        }
    }
}

struct SUIListRow: View {
    let item: SUINode

    var body: some View {
        if SUIPieces.rows.contains(item.type) {
            SUIPieces.make(item)
        } else {
            // Not a row: it takes the full width and draws its own edges.
            SUIPieces.make(item)
                .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
        }
    }
}

struct SUISectionHeader: View {
    @Environment(\.suiRun) private var run
    let node: SUINode

    var body: some View {
        if let title = node.filled("title") {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(Color.primary)
                    if let subtitle = node.filled("subtitle") {
                        Text(verbatim: subtitle).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                if let action = node.action() {
                    Button {
                        run(action)
                    } label: {
                        Text(verbatim: node.filled("actionTitle") ?? "See All").font(.subheadline)
                    }
                    .buttonStyle(.borderless)
                }
            }
            .textCase(nil)
            .padding(.vertical, 2)
        }
    }
}

// MARK: - Around the screens

/// The things only Satchel can do for a running app.
struct SUIHostMenu: View {
    let session: SatchelNativeSession

    var body: some View {
        Menu {
            Button {
                session.host.minimise()
            } label: {
                Label("Minimise", systemImage: "chevron.down")
            }
            Button {
                session.reloadAll()
            } label: {
                Label("Reload", systemImage: "arrow.clockwise")
            }
            Button {
                session.host.change()
            } label: {
                Label("Change with a Model", systemImage: "sparkles")
            }
            Button {
                session.host.showOutput()
            } label: {
                Label("Show Output", systemImage: "text.alignleft")
            }
            Button(role: .destructive) {
                session.host.stop()
            } label: {
                Label("Stop App", systemImage: "stop.circle")
            }
        } label: {
            Image(systemName: "chevron.down.circle.fill")
                .symbolRenderingMode(.hierarchical)
                .font(.title3)
                .accessibilityLabel(Text("App Menu"))
        }
    }
}

struct SUIToolbarButton: View {
    let node: SUINode
    let run: (SUINode?) -> Void

    var body: some View {
        let menu = node.nodes("menu")
        if menu.isEmpty {
            Button {
                run(node.action())
            } label: {
                label
            }
        } else {
            Menu {
                SUIMenuItems(items: menu, run: run)
            } label: {
                label
            }
        }
    }

    @ViewBuilder private var label: some View {
        if let icon = node.filled("icon") {
            Image(systemName: SUISymbol.safe(icon))
                .accessibilityLabel(Text(verbatim: node.text("title")))
        } else {
            Text(verbatim: node.text("title"))
        }
    }
}

struct SUIMenuItems: View {
    let items: [SUINode]
    let run: (SUINode?) -> Void

    var body: some View {
        ForEach(Array(items.enumerated()), id: \.offset) { _, item in
            if item.type == "divider" {
                Divider()
            } else {
                Button(role: item.bool("destructive") ? .destructive : nil) {
                    run(item.action())
                } label: {
                    if let icon = item.filled("icon") {
                        Label(item.text("title"), systemImage: SUISymbol.safe(icon))
                    } else {
                        Text(verbatim: item.text("title"))
                    }
                }
            }
        }
    }
}

struct SUISwipeItems: View {
    let items: [SUINode]
    let run: (SUINode?) -> Void

    var body: some View {
        ForEach(Array(items.enumerated()), id: \.offset) { _, item in
            Button(role: item.bool("destructive") ? .destructive : nil) {
                run(item.action())
            } label: {
                if let icon = item.filled("icon") {
                    Label(item.text("title"), systemImage: SUISymbol.safe(icon))
                } else {
                    Text(verbatim: item.text("title"))
                }
            }
            .tint(item.bool("destructive") ? Color.red : (SUIColor.named(item.string("color")) ?? Color.accentColor))
        }
    }
}

/// The yes-or-no and type-something boxes an action can ask for.
struct SUIDialogs: ViewModifier {
    @ObservedObject var session: SatchelNativeSession
    var active = true

    func body(content: Content) -> some View {
        content
            .alert(Text(verbatim: session.confirm?.info.filled("title") ?? "Are you sure?"),
                   isPresented: Binding(get: { active && session.confirm != nil },
                                        set: { if !$0 { session.confirm = nil } }),
                   presenting: session.confirm) { pending in
                Button(role: pending.info.bool("destructive") ? .destructive : nil) {
                    session.run(pending.action, in: pending.context, confirmed: true)
                } label: {
                    Text(verbatim: pending.info.filled("button") ?? "OK")
                }
                Button("Cancel", role: .cancel) {}
            } message: { pending in
                Text(verbatim: pending.info.text("message"))
            }
            .alert(Text(verbatim: session.prompt?.info.filled("title") ?? ""),
                   isPresented: Binding(get: { active && session.prompt != nil },
                                        set: { if !$0 { session.prompt = nil } }),
                   presenting: session.prompt) { pending in
                ForEach(Array(pending.info.nodes("fields").enumerated()), id: \.offset) { _, field in
                    TextField(field.text("placeholder"),
                              text: Binding(get: { session.promptValues[field.text("id")] ?? "" },
                                            set: { session.promptValues[field.text("id")] = $0 }))
                }
                Button {
                    session.run(pending.action.action("then"), in: pending.context, input: session.promptValues)
                } label: {
                    Text(verbatim: pending.info.filled("button") ?? "OK")
                }
                Button("Cancel", role: .cancel) {}
            } message: { pending in
                Text(verbatim: pending.info.text("message"))
            }
    }
}

struct SUIToastView: View {
    @ObservedObject var session: SatchelNativeSession

    var body: some View {
        VStack {
            if let toast = session.toast {
                HStack(spacing: 8) {
                    Image(systemName: toast.failed ? "exclamationmark.circle.fill" : SUISymbol.safe(toast.symbol, fallback: "checkmark.circle.fill"))
                        .foregroundStyle(toast.failed ? Color.red : Color.accentColor)
                    Text(verbatim: toast.text)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(3)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.regularMaterial, in: Capsule())
                .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
                .padding(.horizontal, 24)
                .transition(.move(edge: .top).combined(with: .opacity))
                .task(id: toast.id) {
                    try? await Task.sleep(nanoseconds: 2_400_000_000)
                    if !Task.isCancelled, session.toast?.id == toast.id { session.toast = nil }
                }
            }
        }
        .padding(.top, 6)
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: session.toast)
        .allowsHitTesting(false)
    }
}

/// A screen (or the whole app) that could not be shown, with what the app's
/// server said, so the user or a model can see why.
struct SUIFailure: View {
    let error: SUIError
    let session: SatchelNativeSession
    let retry: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 40))
                    .foregroundStyle(.orange)
                Text("This could not be shown")
                    .font(.title3.weight(.bold))
                Text(verbatim: error.message)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                if !error.detail.isEmpty {
                    Text(verbatim: error.detail)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(.tertiarySystemFill)))
                }
                Button("Try Again") { retry() }
                    .buttonStyle(.borderedProminent)
                Button {
                    NotificationCenter.default.post(
                        name: .satchelAskInChat,
                        object: SatchelAskRequest(sessionId: nil,
                                                  text: SatchelSkills.fixNativePrompt(name: session.appName, id: session.appId,
                                                                                      problem: error.message, detail: error.detail),
                                                  attachments: []))
                    session.host.minimise()
                } label: {
                    Label("Ask a Model to Fix It", systemImage: "sparkles")
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity)
        }
    }
}

struct SUIActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}


/// Shown while a screen's first content is on its way: grey rows in the shape
/// of the list that is coming, in place of a spinner on a blank page.
struct SUIPlaceholderRows: View {
    @State private var dim = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<7, id: \.self) { index in
                HStack(spacing: SatchelStyle.Space.medium) {
                    RoundedRectangle(cornerRadius: SatchelStyle.Radius.small, style: .continuous)
                        .fill(SatchelStyle.card)
                        .frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 8) {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(SatchelStyle.card)
                            .frame(width: index.isMultiple(of: 2) ? 180 : 130, height: 13)
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(SatchelStyle.card)
                            .frame(width: index.isMultiple(of: 3) ? 110 : 220, height: 11)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, SatchelStyle.Space.row)
                .padding(.vertical, 10)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, SatchelStyle.Space.small)
        .opacity(dim ? 0.45 : 1)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityLabel(Text("Loading"))
        .onAppear {
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { dim = true }
        }
    }
}


/// Gives a native app the light or dark look it asked for, without changing
/// the appearance of the screen it is presented from.
struct SUISchemeOverride: ViewModifier {
    let scheme: ColorScheme?

    func body(content: Content) -> some View {
        if let scheme {
            content.environment(\.colorScheme, scheme)
        } else {
            content
        }
    }
}
