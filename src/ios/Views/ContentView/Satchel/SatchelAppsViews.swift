import SwiftUI
import WebKit

// MARK: - The grid

/// Apps on this device. A tap starts one and opens it.
struct SatchelAppsView: View {
    @ObservedObject private var store = SatchelAppStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var opened: SatchelApp?
    /// Native apps open with Satchel's own zoom (SatchelNativeZoomHost): the
    /// system's zoom did not draw them while it ran.
    @State private var openedNative: SatchelApp?
    @State private var iconFrames: [String: CGRect] = [:]
    @State private var reviewing: SatchelApp?
    @State private var editing: SatchelApp?
    @State private var adding = false
    @State private var showInfo = false
    @State private var showIntro = false
    /// The app to carry on with once a sheet has gone.
    @State private var afterIntro: SatchelApp?
    @State private var afterReview: SatchelApp?
    /// The app that could not start because the limit is reached.
    @State private var limited: SatchelApp?
    /// The app being given a Home Screen icon.
    @State private var homing: SatchelApp?
    /// The app the user tapped while a chat is still building it.
    @State private var unfinished: SatchelApp?
    /// The app the user has asked to delete, until they confirm.
    @State private var deleting: SatchelApp?
    /// The app the user wants a model to change, while they pick a chat.
    @State private var changingApp: SatchelApp?
    @ObservedObject private var sound = SatchelSound.shared
    @ObservedObject private var player = SatchelPlayer.shared
    @Namespace private var appZoom

    private let columns = [GridItem(.adaptive(minimum: 96), spacing: 10)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Small apps that run on this device. Tap one to start it and open it.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if store.apps.isEmpty {
                        SatchelEmptyState(symbol: "app.badge",
                                          title: "No apps yet",
                                          message: "Ask a model to build one, or add one of your own with the plus button.")
                            .frame(height: 220)
                        VStack(spacing: 10) {
                            ForEach(SatchelAppIdea.all) { idea in
                                Button {
                                    SatchelHaptics.tap()
                                    NotificationCenter.default.post(
                                        name: .satchelAskInChat,
                                        object: SatchelAskRequest(sessionId: nil, text: idea.prompt, attachments: []))
                                    dismiss()
                                } label: {
                                    HStack(spacing: SatchelStyle.Space.medium) {
                                        Image(systemName: idea.symbol)
                                            .font(.system(size: 20))
                                            .foregroundStyle(SatchelStyle.accent)
                                            .frame(width: 28)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(verbatim: idea.title)
                                                .font(SatchelStyle.body.weight(.medium))
                                                .foregroundStyle(SatchelStyle.text)
                                            Text(verbatim: idea.line)
                                                .font(SatchelStyle.detail)
                                                .foregroundStyle(SatchelStyle.secondaryText)
                                        }
                                        Spacer(minLength: 0)
                                    }
                                    .satchelCard(padding: 14)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    } else {
                        LazyVGrid(columns: columns, spacing: 18) {
                            ForEach(store.apps) { app in
                                Button {
                                    open(app)
                                } label: {
                                    SatchelAppCell(app: app, run: store.run(for: app), approved: store.isApproved(app))
                                }
                                .buttonStyle(.plain)
                                // The app grows out of its icon and shrinks back into it.
                                .satchelZoomSource(id: app.id, in: appZoom)
                                .background(GeometryReader { geo in
                                    Color.clear.preference(key: SatchelIconFrames.self,
                                                           value: [app.id: geo.frame(in: .global)])
                                })
                                .contextMenu {
                                    Button {
                                        editing = app
                                    } label: {
                                        Label("Edit", systemImage: "pencil")
                                    }
                                    Button {
                                        changingApp = app
                                    } label: {
                                        Label("Change with a Model", systemImage: "sparkles")
                                    }
                                    if sound.apps.contains(app.id) {
                                        Button {
                                            store.pauseSound(app)
                                        } label: {
                                            Label("Pause Sound", systemImage: "pause.circle")
                                        }
                                    }
                                    Button {
                                        homing = app
                                    } label: {
                                        Label("Add to Home Screen", systemImage: "plus.app")
                                    }
                                    if store.run(for: app) != nil {
                                        Button {
                                            store.stop(app)
                                        } label: {
                                            Label("Stop", systemImage: "stop.circle")
                                        }
                                    }
                                    Button(role: .destructive) {
                                        deleting = app
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(16)
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    Button {
                        SatchelHaptics.tap()
                        NotificationCenter.default.post(
                            name: .satchelAskInChat,
                            object: SatchelAskRequest(sessionId: nil, text: SatchelSkills.buildAppPrompt, attachments: []))
                        dismiss()
                    } label: {
                        Label("Build an App", systemImage: "sparkles")
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .background(Capsule().fill(Color.accentColor.opacity(0.18)))
                    }
                    .buttonStyle(.plain)
                    Text(store.keepsRunning
                         ? "Opens a new chat. Say what you want and the chat's model builds it. Started apps keep running after you leave Satchel."
                         : "Opens a new chat. Say what you want and the chat's model builds it. Apps pause when you leave Satchel.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.bar)
            }
            // Whatever an app is playing stays in reach from the grid.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let playing = player.appId,
                   let app = store.apps.first(where: { $0.id == playing }), app.native {
                    SUIMiniPlayer(session: SatchelNativeSession.session(for: app))
                }
            }
            .navigationTitle("Apps")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Close") { dismiss() }
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button {
                        showInfo = true
                    } label: {
                        Image(systemName: "info.circle")
                    }
                    .accessibilityLabel(Text("How Apps Run"))
                    Button {
                        adding = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel(Text("Add an App"))
                }
            }
            .onAppear {
                store.reload()
                openPending()
            }
            .onChange(of: store.pendingOpen) { _ in openPending() }
            .sheet(item: $reviewing, onDismiss: {
                // Carry on only once the sheet has gone, so the next screen
                // is not lost to the one leaving.
                if let next = afterReview {
                    afterReview = nil
                    launch(next)
                }
            }) { app in
                SatchelAppReviewView(app: app) {
                    store.approve(app)
                    afterReview = app
                }
            }
            .sheet(isPresented: $showIntro, onDismiss: {
                if let next = afterIntro {
                    afterIntro = nil
                    if store.seenIntro { open(next) }
                }
            }) {
                SatchelAppsInfoView(firstRun: true)
            }
            .sheet(isPresented: $showInfo) {
                SatchelAppsInfoView(firstRun: false)
            }
            .sheet(item: $changingApp) { app in
                SatchelAppChangeChooser(app: app) { dismiss() }
            }
            .alert(
                Text(verbatim: (unfinished?.name ?? "This app")
                     + (unfinished.map { store.isApproved($0) } == true ? " is being changed" : " is still being built")),
                isPresented: Binding(get: { unfinished != nil }, set: { if !$0 { unfinished = nil } })
            ) {
                Button("Wait", role: .cancel) { unfinished = nil }
                Button("Open Anyway") {
                    let app = unfinished
                    unfinished = nil
                    if let app { approveThenLaunch(app) }
                }
            } message: {
                Text("A chat is still working on it, or stopped before it finished. It may not start, or may be missing parts. The chat says when it is ready, and the mark clears by itself.")
            }
            .alert(
                Text(verbatim: "Delete " + (deleting?.name ?? "this app") + "?"),
                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })
            ) {
                Button("Cancel", role: .cancel) { deleting = nil }
                Button("Delete", role: .destructive) {
                    if let app = deleting { store.delete(app) }
                    deleting = nil
                }
            } message: {
                Text("This removes the app and everything in its folder, including anything it has saved. It cannot be undone.")
            }
            // A chat may start or finish work on an app while this screen is up.
            .task {
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    store.reload()
                }
            }
            .confirmationDialog(
                Text(verbatim: "\(SatchelAppStore.limit) apps are already running"),
                isPresented: Binding(get: { limited != nil }, set: { if !$0 { limited = nil } }),
                titleVisibility: .visible
            ) {
                ForEach(store.activeApps) { running in
                    Button {
                        let next = limited
                        limited = nil
                        store.stop(running)
                        if let next { launch(next) }
                    } label: {
                        Text(verbatim: "Stop " + running.name)
                    }
                }
                Button("Cancel", role: .cancel) { limited = nil }
            } message: {
                Text(verbatim: "Stop one to start " + (limited?.name ?? "this app") + ".")
            }
            .sheet(isPresented: $adding) {
                SatchelAppEditView(app: nil)
            }
            .alert(Text("Add to Home Screen"),
                   isPresented: Binding(get: { homing != nil }, set: { if !$0 { homing = nil } }),
                   presenting: homing) { app in
                Button("Continue") { SatchelHomeScreen.add(app) }
                Button("Cancel", role: .cancel) {}
            } message: { app in
                Text(verbatim: "iOS adds the icon through Settings. Safari will open: tap Allow. Then open Settings, tap Profile Downloaded at the top, and tap Install. "
                     + app.name + " then has its own icon, which opens it in Satchel.")
            }
            .sheet(item: $editing) { app in
                SatchelAppEditView(app: app)
            }
            .fullScreenCover(item: $opened) { app in
                SatchelAppScreen(appId: app.id)
                    .satchelZoomDestination(id: app.id, in: appZoom)
                    // Turned on from the app's menu while it is open.
                    .interactiveDismissDisabled(store.isFullScreen(app))
            }
            .fullScreenCover(item: $openedNative) { app in
                SatchelNativeZoomHost(appId: app.id, from: iconFrames[app.id]) {
                    var instant = Transaction()
                    instant.disablesAnimations = true
                    withTransaction(instant) { openedNative = nil }
                }
            }
            .onPreferenceChange(SatchelIconFrames.self) { iconFrames = $0 }
        }
    }

    private func openPending() {
        guard let id = store.pendingOpen else { return }
        store.pendingOpen = nil
        let start = store.pendingStart
        store.pendingStart = false
        guard let app = store.app(id) else { return }
        if start {
            // From its Home Screen icon: as if it had been tapped here.
            open(app)
        } else if store.isApproved(app) {
            show(app)
        }
    }

    private func open(_ app: SatchelApp) {
        SatchelHaptics.tap()
        // The first app ever: say how apps run before anything starts.
        guard store.seenIntro else {
            afterIntro = app
            showIntro = true
            return
        }
        if app.building, store.run(for: app) == nil {
            unfinished = app
            return
        }
        approveThenLaunch(app)
    }

    private func approveThenLaunch(_ app: SatchelApp) {
        guard store.isApproved(app) else {
            reviewing = app
            return
        }
        launch(app)
    }

    private func launch(_ app: SatchelApp) {
        if store.atLimit(starting: app) {
            limited = app
            return
        }
        store.start(app)
        show(app)
    }

    /// Puts an app on screen: native apps with Satchel's zoom, others with
    /// the system's.
    private func show(_ app: SatchelApp) {
        if app.native || store.isFullScreen(app) {
            var instant = Transaction()
            instant.disablesAnimations = true
            withTransaction(instant) { openedNative = app }
        } else {
            opened = app
        }
    }
}

// MARK: - How apps run

/// What an app is and how it runs. Shown before the first app is started,
/// and from the info button after that.
struct SatchelAppsInfoView: View {
    let firstRun: Bool
    @ObservedObject private var store = SatchelAppStore.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    point("iphone", "They run on this device",
                          "An app is a small program in Satchel's Linux system, with its screen shown here. Nothing runs on a server somewhere else.")
                    point("hourglass", "The first start can be slow",
                          "Anything the app needs is installed the first time, which can take minutes. Later starts are quick.")
                    point("checkmark.shield", "You approve each one",
                          "An app made by a model does not run until you have read its start command and allowed it.")
                }
                Section {
                    Toggle(isOn: $store.keepsRunning) {
                        Text("Keep Apps Running in the Background")
                    }
                } footer: {
                    Text(store.keepsRunning
                         ? "A started app carries on after you close its screen or leave Satchel, so music keeps playing and a long job can finish. Satchel stays awake by playing silence, the same way it keeps long chat tasks going."
                         : "Apps pause about half a minute after you leave Satchel and usually carry on when you come back. An app that is playing sound keeps going while it plays.")
                }
                Section {
                    point("battery.50", "Running apps use battery",
                          "While an app runs in the background the phone cannot rest. Stop the ones you are not using: hold an app and choose Stop, or use the app's own menu.")
                    point("square.stack.3d.up", "Up to \(SatchelAppStore.limit) at once",
                          "Each running app takes memory and processor time. Starting another asks you to stop one first.")
                    point("exclamationmark.triangle", "iOS has the last word",
                          "iOS can still close Satchel when memory runs short, and work in the background is slowed to stay within its limits. Apps stop if you swipe Satchel away in the app switcher.")
                }
                if firstRun {
                    Section {
                        Button {
                            store.seenIntro = true
                            dismiss()
                        } label: {
                            Text("Continue").fontWeight(.semibold).frame(maxWidth: .infinity)
                        }
                    }
                }
            }
            .navigationTitle("How Apps Run")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(firstRun ? "Cancel" : "Done") { dismiss() }
                }
            }
        }
    }

    private func point(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.body)
                .foregroundStyle(Color.accentColor)
                .frame(width: 26)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: title).font(.subheadline.weight(.semibold))
                Text(verbatim: detail).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
    }
}

/// An app's icon, name and state.
struct SatchelAppCell: View {
    let app: SatchelApp
    let run: SatchelAppStore.Run?
    let approved: Bool
    @ObservedObject private var sound = SatchelSound.shared

    var body: some View {
        VStack(spacing: 7) {
            SatchelAppIcon(app: app, size: 60)
                .overlay(alignment: .topTrailing) {
                    if sound.apps.contains(app.id) {
                        SatchelSoundBars(height: 11)
                            .padding(.horizontal, 6)
                            .frame(height: 22)
                            .background(Capsule().fill(Color(UIColor.systemBackground)))
                            .overlay(Capsule().stroke(Color.accentColor.opacity(0.5), lineWidth: 1))
                            .offset(x: 8, y: -7)
                    }
                }
            Text(verbatim: app.name)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color(UIColor.label))
                .lineLimit(1)
            state
                .font(.caption)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var state: some View {
        if app.building, run == nil || run?.phase == .running {
            // An app the user has run before is being changed, not built.
            Text(approved ? "Being changed" : "Being built").foregroundStyle(Color.accentColor)
        } else if !approved {
            Text("Needs your OK").foregroundStyle(.orange)
        } else if let run {
            switch run.phase {
            case .starting:
                Text("Starting").foregroundStyle(Color.accentColor)
            case .running:
                // A dot is enough: the word is for when something needs you.
                HStack(spacing: 4) {
                    Circle().fill(SatchelStyle.good).frame(width: 7, height: 7)
                    Text("Open").foregroundStyle(SatchelStyle.secondaryText)
                }
                .accessibilityLabel(Text("Running"))
            case .failed:
                Text("Did not start").foregroundStyle(.red)
            }
        } else {
            // Nothing to report, but the line keeps every cell the same height.
            Text(verbatim: " ")
        }
    }
}

struct SatchelAppIcon: View {
    let app: SatchelApp
    var size: CGFloat = 60

    var body: some View {
        Group {
            if let image = SatchelAppIconCache.image(for: app) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.27, style: .continuous))
            } else if let emoji = app.emoji {
                Text(verbatim: emoji)
                    .font(.system(size: size * 0.5))
                    .frame(width: size, height: size)
                    .background(RoundedRectangle(cornerRadius: size * 0.27, style: .continuous).fill(app.tint.opacity(0.22)))
            } else {
                Text(verbatim: app.letter.isEmpty ? "A" : app.letter)
                    .font(.system(size: size * 0.44, weight: .bold))
                    .foregroundStyle(Color.white)
                    .frame(width: size, height: size)
                    .background(RoundedRectangle(cornerRadius: size * 0.27, style: .continuous).fill(app.tint))
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Approving

/// Shown before an app's command is run for the first time, and again if
/// the command changes.
struct SatchelAppReviewView: View {
    let app: SatchelApp
    let onAllow: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 14) {
                        SatchelAppIcon(app: app, size: 56)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: app.name).font(.title3.weight(.bold))
                            if !app.builtBy.isEmpty {
                                Text(verbatim: "Built by " + app.builtBy)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .listRowBackground(Color.clear)
                }
                Section {
                    labelled("Start command", app.command, mono: true)
                    labelled("Opens at", app.address, mono: true)
                    if !app.needs.isEmpty {
                        labelled("Needs", app.needs.joined(separator: ", ") + " (installed the first time)", mono: false)
                    }
                } header: {
                    Text("What it will run")
                } footer: {
                    Label {
                        Text("This command runs in the Linux system on this device with full access to it. Allow it only if you asked for this app.")
                    } icon: {
                        Image(systemName: "exclamationmark.triangle")
                    }
                    .foregroundStyle(.orange)
                    .padding(.top, 6)
                }
                Section {
                    Button {
                        dismiss()
                        onAllow()
                    } label: {
                        Text("Allow and Start").fontWeight(.semibold).frame(maxWidth: .infinity)
                    }
                    Button(role: .cancel) {
                        dismiss()
                    } label: {
                        Text("Not Now").frame(maxWidth: .infinity)
                    }
                }
            }
            .navigationTitle("New App")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func labelled(_ label: String, _ value: String, mono: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: label).font(.caption).foregroundStyle(.secondary)
            Text(verbatim: value)
                .font(mono ? .system(.footnote, design: .monospaced) : .subheadline)
                .textSelection(.enabled)
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Adding and editing

struct SatchelAppEditView: View {
    let app: SatchelApp?
    @ObservedObject private var store = SatchelAppStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var command = ""
    @State private var address = "localhost:8080"
    @State private var icon = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                } footer: {
                    Text("Shown under the app's icon.")
                }
                Section {
                    TextField("Optional", text: $icon)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Icon")
                } footer: {
                    Text("One emoji, or the name of a picture in the app's folder, such as icon.png. Leave it empty to show the first letter of the name.")
                }
                Section {
                    TextField("python3 server.py", text: $command, axis: .vertical)
                        .font(.system(.callout, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .lineLimit(2...6)
                } header: {
                    Text("Start command")
                } footer: {
                    Text("Run in the Linux system each time the app is started. It should keep running. For several steps, put them in a script and run that.")
                }
                Section {
                    TextField("localhost:8080", text: $address)
                        .font(.system(.callout, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                } header: {
                    Text("Opens at")
                } footer: {
                    Text("The address the app answers at once it has started.")
                }
            }
            .navigationTitle(app == nil ? "Add an App" : "Edit App")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let app { store.stop(app) }
                        store.save(name: name, command: command, address: address, icon: icon, replacing: app)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty
                              || command.trimmingCharacters(in: .whitespaces).isEmpty
                              || address.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                guard let app else { return }
                name = app.name
                command = app.command
                address = app.address
                icon = app.icon
            }
        }
    }
}

// MARK: - An app on screen

/// One app, full screen: what it is doing while it starts, the app itself
/// once it answers, or why it did not start.
struct SatchelAppScreen: View {
    let appId: String
    @ObservedObject private var store = SatchelAppStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var showOutput = false
    @State private var showMenu = false
    @State private var reloadCount = 0
    @State private var buttonOffset = CGSize.zero
    @State private var dragStart = CGSize.zero
    @State private var draggingButton = false
    /// Choosing which chat to ask for a change.
    @State private var changing = false
    /// The menu button has been left alone for a while and has faded back.
    @State private var buttonFaint = false
    @State private var faintAfter = 0
    @State private var showHint = false
    @State private var hintTurn = 0

    /// Set when something other than the system presents this screen and
    /// has its own way of putting it away (SatchelNativeZoomHost).
    var onClose: (() -> Void)? = nil

    private func leave() {
        if let onClose { onClose() } else { dismiss() }
    }

    private var app: SatchelApp? { store.app(appId) }
    private var run: SatchelAppStore.Run? { app.flatMap { store.run(for: $0) } }

    var body: some View {
        Group {
            if let app {
                if let run {
                    switch run.phase {
                    case .starting:
                        SatchelAppStartingView(app: app, run: run, onShowAll: { showOutput = true }, onLeave: { leave() }) {
                            store.stop(app)
                            leave()
                        }
                    case .running:
                        running(app)
                    case .failed(let reason):
                        SatchelAppFailedView(app: app, run: run, reason: reason, onClose: { leave() })
                    }
                } else {
                    stopped(app)
                }
            } else {
                stoppedMessage("This app is no longer here.")
            }
        }
        .sheet(isPresented: $showOutput) {
            SatchelAppOutputView(appId: appId)
        }
        .onAppear { store.onScreen = appId }
        .onDisappear { if store.onScreen == appId { store.onScreen = nil } }
    }

    private func running(_ app: SatchelApp) -> some View {
        Group {
            if app.native {
                native(app)
            } else {
                web(app)
            }
        }
        // Anywhere in any app: three fingers at once shows the menu.
        .background(SatchelThreeFingerTap { askForMenu() })
        .onReceive(NotificationCenter.default.publisher(for: .satchelAppMenu)) { note in
            if (note.object as? String) == appId { askForMenu() }
        }
        .confirmationDialog(Text(verbatim: app.name), isPresented: $showMenu, titleVisibility: .visible) {
            Button("Minimise") { leave() }
            Button("Reload") {
                if app.native {
                    SatchelNativeSession.session(for: app).reloadAll()
                } else {
                    reloadCount += 1
                }
            }
            if !app.native {
                Button(store.isFullScreen(app) ? "Leave Full Screen" : "Full Screen") {
                    store.setFullScreen(!store.isFullScreen(app), for: app)
                }
                Button("Open in Browser") {
                    if let url = app.url {
                        NotificationCenter.default.post(name: .satchelOpenInBrowser, object: url)
                    }
                    leave()
                }
            }
            Button("Change with a Model") { changing = true }
            Button("Show Output") { showOutput = true }
            Button("Stop App", role: .destructive) {
                store.stop(app)
                leave()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(verbatim: "Running at " + app.address + ". Minimise keeps it running.")
        }
    }

    private func askForMenu() {
        guard !showMenu, !showOutput, !changing else { return }
        SatchelHaptics.tap()
        showMenu = true
    }

    /// An app Satchel draws itself. Its menu is in its own top bar.
    private func native(_ app: SatchelApp) -> some View {
        let session = SatchelNativeSession.session(for: app)
        session.host = SUIHost(minimise: { leave() },
                               showOutput: { showOutput = true },
                               change: { changing = true },
                               stop: {
                                   store.stop(app)
                                   leave()
                               })
        return SatchelNativeAppView(session: session)
            .sheet(isPresented: $changing) {
                SatchelAppChangeChooser(app: app) { leave() }
            }
    }

    private func web(_ app: SatchelApp) -> some View {
        let full = store.isFullScreen(app)
        let held = SatchelOrientation.mask(named: app.orientation)
        return ZStack(alignment: .bottomTrailing) {
            SatchelAppWebView(app: app, reloadCount: reloadCount, fullScreen: full)
                .ignoresSafeArea(edges: full ? .all : .bottom)
            // Full screen keeps nothing of Satchel's on the page: the menu
            // is a three-finger tap away.
            if !full {
                menuButton
            }
        }
        .overlay(alignment: .top) {
            if showHint {
                SatchelMenuHint()
                    .padding(.top, 14)
                    .transition(.opacity)
            }
        }
        .statusBarHidden(full)
        .persistentSystemOverlays(full ? .hidden : .automatic)
        .defersSystemGestures(on: full ? .all : [])
        .sheet(isPresented: $changing) {
            SatchelAppChangeChooser(app: app) { leave() }
        }
        .onAppear { SatchelOrientation.hold(held) }
        .onDisappear { SatchelOrientation.hold(nil) }
        // The button fades back a few seconds after it was last touched.
        .task(id: faintAfter) {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.6)) { buttonFaint = true }
        }
        .onAppear { if full { flashHint() } }
        .onChange(of: full) { on in
            if on { flashHint() } else { hintTurn += 1; showHint = false }
        }
    }

    /// Shows the three-finger hint for a few seconds, once the app has
    /// finished opening and the screen has finished turning.
    private func flashHint() {
        hintTurn += 1
        let turn = hintTurn
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            guard turn == hintTurn else { return }
            withAnimation(SatchelStyle.quick) { showHint = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) {
                guard turn == hintTurn else { return }
                withAnimation(.easeOut(duration: 0.5)) { showHint = false }
            }
        }
    }

    /// The floating menu button: drag to move it, tap for the menu.
    private var menuButton: some View {
        Image(systemName: "ellipsis")
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(Color.white)
            .frame(width: 52, height: 52)
            .background(Circle().fill(Color.black.opacity(0.78)))
            .overlay(Circle().stroke(Color.white.opacity(0.18), lineWidth: 1))
            .shadow(color: .black.opacity(0.3), radius: 8, y: 4)
            .opacity(buttonFaint ? 0.22 : 1)
            .contentShape(Circle())
            .accessibilityLabel(Text("App Menu"))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { showMenu = true }
            .offset(buttonOffset)
            .padding(.trailing, 14)
            .padding(.bottom, 24)
            // One gesture decides: a touch that moves is a drag and only
            // moves the button; a touch that stays put opens the menu.
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .onChanged { value in
                        if buttonFaint { buttonFaint = false }
                        if abs(value.translation.width) > 8 || abs(value.translation.height) > 8 {
                            draggingButton = true
                        }
                        if draggingButton {
                            buttonOffset = CGSize(width: dragStart.width + value.translation.width,
                                                  height: dragStart.height + value.translation.height)
                        }
                    }
                    .onEnded { _ in
                        if draggingButton {
                            dragStart = buttonOffset
                        } else {
                            SatchelHaptics.tap()
                            showMenu = true
                        }
                        draggingButton = false
                        faintAfter += 1
                    }
            )
    }

    private func stopped(_ app: SatchelApp) -> some View {
        VStack(spacing: 14) {
            SatchelAppIcon(app: app, size: 84)
            Text(verbatim: app.name + " has stopped").font(.title3.weight(.bold))
            Button("Start Again") { store.start(app) }
                .buttonStyle(.borderedProminent)
            Button("Close") { leave() }
        }
        .padding(24)
    }

    private func stoppedMessage(_ text: String) -> some View {
        VStack(spacing: 14) {
            Text(verbatim: text).foregroundStyle(.secondary)
            Button("Close") { leave() }
        }
        .padding(24)
    }
}

/// What is happening while an app starts, so a slow first start is never a
/// blank wait.
struct SatchelAppStartingView: View {
    let app: SatchelApp
    let run: SatchelAppStore.Run
    let onShowAll: () -> Void
    let onLeave: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button {
                    onCancel()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(Text("Cancel and Stop"))
                Spacer()
            }
            .padding(.horizontal, 8)

            ScrollView {
                VStack(spacing: 18) {
                    VStack(spacing: 10) {
                        SatchelAppIcon(app: app, size: 84)
                        Text(verbatim: "Starting " + app.name)
                            .font(.title2.weight(.bold))
                            .multilineTextAlignment(.center)
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            Label {
                                Text(verbatim: Self.elapsed(context.date.timeIntervalSince(run.startedAt)) + " so far")
                                    .monospacedDigit()
                            } icon: {
                                Image(systemName: "clock")
                            }
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        }
                    }

                    VStack(alignment: .leading, spacing: 0) {
                        step(.done, "Ran the start command")
                        if run.installing {
                            step(.now, "Installing what it needs",
                                 "First time only. This can take a few minutes on a phone. Next time it starts in seconds.")
                            step(.waiting, "Waiting for it to answer at " + app.address)
                        } else {
                            step(.now, "Waiting for it to answer at " + app.address,
                                 "If this is its first start it may be installing what it needs, which can take a few minutes on a phone.")
                        }
                        step(.waiting, "Opening the app")
                    }
                    .padding(.vertical, 4)
                    .overlay(alignment: .top) { Divider() }
                    .overlay(alignment: .bottom) { Divider() }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("What it is saying")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Show All") { onShowAll() }
                                .font(.footnote)
                        }
                        Text(verbatim: run.lines.suffix(6).joined(separator: "\n"))
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(Color(UIColor.secondaryLabel))
                            .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
                            .padding(12)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color(UIColor.secondarySystemBackground)))
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 12)
            }

            VStack(spacing: 8) {
                Button {
                    onLeave()
                } label: {
                    Text("Keep Starting in the Background")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .overlay(Capsule().stroke(Color(UIColor.separator), lineWidth: 1))
                }
                .buttonStyle(.plain)
                Text("You will get a notice when it is ready. Keep Satchel open.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
        }
    }

    private enum Mark { case done, now, waiting }

    private func step(_ mark: Mark, _ title: String, _ detail: String? = nil) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Group {
                switch mark {
                case .done:
                    Image(systemName: "checkmark").foregroundStyle(.green)
                case .now:
                    SatchelWorkingMark(size: 18, color: .accentColor)
                case .waiting:
                    Image(systemName: "circle").foregroundStyle(Color(UIColor.tertiaryLabel))
                }
            }
            .font(.system(size: 16, weight: .semibold))
            .frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title)
                    .fontWeight(mark == .now ? .semibold : .regular)
                    .foregroundStyle(mark == .waiting ? Color(UIColor.secondaryLabel) : Color(UIColor.label))
                if let detail {
                    Text(verbatim: detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 9)
    }

    static func elapsed(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        return total < 60 ? "\(total) s" : "\(total / 60) min \(total % 60) s"
    }
}

/// Why an app did not start, and what to do about it.
struct SatchelAppFailedView: View {
    let app: SatchelApp
    let run: SatchelAppStore.Run
    let reason: String
    let onClose: () -> Void
    @ObservedObject private var store = SatchelAppStore.shared
    @State private var editing = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button {
                    store.stop(app)
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(Text("Close"))
                Spacer()
            }
            .padding(.horizontal, 8)
            ScrollView {
                VStack(spacing: 16) {
                    SatchelAppIcon(app: app, size: 84)
                    Text(verbatim: app.name + " did not start")
                        .font(.title2.weight(.bold))
                        .multilineTextAlignment(.center)
                    Text(verbatim: reason)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("The last thing it said")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(verbatim: run.lines.suffix(10).joined(separator: "\n"))
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(Color(UIColor.secondaryLabel))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                            .padding(12)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color(UIColor.secondarySystemBackground)))
                    }
                }
                .padding(.horizontal, 24)
            }
            VStack(spacing: 10) {
                Button {
                    NotificationCenter.default.post(
                        name: .satchelAskInChat,
                        object: SatchelAskRequest(sessionId: nil,
                                                  text: SatchelSkills.fixAppPrompt(app, reason: reason, output: run.lines.suffix(40).joined(separator: "\n")),
                                                  attachments: []))
                    store.stop(app)
                    onClose()
                } label: {
                    Label("Ask a Model to Fix It", systemImage: "sparkles")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity, minHeight: 50)
                }
                .buttonStyle(.borderedProminent)
                HStack(spacing: 10) {
                    Button {
                        store.stop(app)
                        store.start(app)
                    } label: {
                        Text("Try Again").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    Button {
                        editing = true
                    } label: {
                        Text("Edit App").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
        }
        .sheet(isPresented: $editing) {
            SatchelAppEditView(app: app)
        }
    }
}

/// Everything an app has printed.
struct SatchelAppOutputView: View {
    let appId: String
    @ObservedObject private var store = SatchelAppStore.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let lines = store.app(appId).flatMap { store.run(for: $0) }?.lines ?? []
        NavigationStack {
            ScrollView {
                Text(verbatim: lines.isEmpty ? "Nothing yet." : lines.joined(separator: "\n"))
                    .font(.system(size: 12, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(14)
            }
            .navigationTitle("Output")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        UIPasteboard.general.string = lines.joined(separator: "\n")
                        SatchelHaptics.tap()
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .accessibilityLabel(Text("Copy"))
                }
            }
        }
    }
}

/// The app's own page, with nothing around it. The page belongs to the
/// store, not to this view, so it outlives the screen.
struct SatchelAppWebView: UIViewRepresentable {
    let app: SatchelApp
    let reloadCount: Int
    var fullScreen = false

    func makeCoordinator() -> Coordinator { Coordinator() }

    /// Full screen: the page gets every point of the screen (it can keep
    /// clear of the notch itself with `env(safe-area-inset-*)`), and a swipe
    /// from the edge belongs to the page, not to going back.
    private func fit(_ page: WKWebView) {
        page.scrollView.contentInsetAdjustmentBehavior = fullScreen ? .never : .automatic
        page.allowsBackForwardNavigationGestures = !fullScreen
        page.scrollView.bounces = !fullScreen
    }

    func makeUIView(context: Context) -> UIView {
        let holder = UIView()
        let page = SatchelAppStore.shared.page(for: app)
        page.removeFromSuperview()
        page.frame = holder.bounds
        page.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        holder.addSubview(page)
        fit(page)
        context.coordinator.reloadCount = reloadCount
        return holder
    }

    func updateUIView(_ holder: UIView, context: Context) {
        let page = SatchelAppStore.shared.page(for: app)
        fit(page)
        guard context.coordinator.reloadCount != reloadCount else { return }
        context.coordinator.reloadCount = reloadCount
        if page.url == nil, let url = app.url {
            page.load(URLRequest(url: url))
        } else {
            page.reload()
        }
    }

    final class Coordinator {
        var reloadCount = 0
    }
}


// MARK: - Changing an app

/// Where to ask for a change to an app: a new chat, or one that exists, so
/// the chat that built it (and knows it) can be the one to change it.
struct SatchelAppChangeChooser: View {
    let app: SatchelApp
    /// Called once the request is on its way, to clear what is in front.
    let onSent: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var chats: [ChatSession] = []
    @State private var query = ""

    private var rememberKey: String { "satchel.apps.chat." + app.id }

    var body: some View {
        let needle = query.trimmingCharacters(in: .whitespaces)
        let lastId = UserDefaults.standard.string(forKey: rememberKey)
        let last = chats.first { $0.id == lastId }
        let shown = chats.filter { chat in
            chat.id != last?.id
                && (needle.isEmpty || SatchelAskComposer.title(of: chat).localizedCaseInsensitiveContains(needle))
        }
        NavigationStack {
            List {
                if needle.isEmpty {
                    Section {
                        row(title: "New Chat", detail: "Start fresh with this app's details filled in.",
                            symbol: "square.and.pencil") { send(to: nil) }
                        if let last {
                            row(title: SatchelAskComposer.title(of: last), detail: "The chat you last changed this app in.",
                                symbol: "clock.arrow.circlepath") { send(to: last.id) }
                        }
                    } footer: {
                        Text("The request is put in the message box for you to finish and send. A chat that built the app already knows how it works, so it is usually the quickest to change it.")
                    }
                }
                Section {
                    if shown.isEmpty {
                        Text(needle.isEmpty ? "No other chats." : "No chat matches.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(shown) { chat in
                        Button {
                            send(to: chat.id)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: SatchelAskComposer.title(of: chat))
                                    .foregroundStyle(Color(UIColor.label))
                                    .lineLimit(1)
                                Text(chat.updatedAt, style: .relative)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    Text("Existing Chats")
                }
            }
            .searchable(text: $query, prompt: "Search chats")
            .navigationTitle(Text(verbatim: "Change " + app.name))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task {
                let all = await ChatStore.shared.listSessions(limit: 80)
                chats = all.filter { !$0.isChild }
            }
        }
    }

    private func row(title: String, detail: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title)
                        .foregroundStyle(Color(UIColor.label))
                        .lineLimit(1)
                    Text(verbatim: detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func send(to chatId: String?) {
        SatchelHaptics.tap()
        if let chatId { UserDefaults.standard.set(chatId, forKey: rememberKey) }
        NotificationCenter.default.post(
            name: .satchelAskInChat,
            object: SatchelAskRequest(sessionId: chatId, text: SatchelSkills.changeAppPrompt(app), attachments: []))
        dismiss()
        onSent()
    }
}


/// Starting points offered when there are no apps yet. Each opens a new chat
/// with the request filled in, for the user to finish and send.
struct SatchelAppIdea: Identifiable {
    let id: String
    let title: String
    let line: String
    let symbol: String
    let prompt: String

    static let all: [SatchelAppIdea] = [
        SatchelAppIdea(id: "tracker", title: "A tracker", line: "Habits, spending, workouts",
                       symbol: "checklist", prompt: "Build me a native app that tracks "),
        SatchelAppIdea(id: "player", title: "A player", line: "Music or podcasts from a source you choose",
                       symbol: "play.circle", prompt: "Build me a native app that plays "),
        SatchelAppIdea(id: "dashboard", title: "A dashboard", line: "News, scores or numbers you check often",
                       symbol: "rectangle.3.group", prompt: "Build me a native app that shows "),
    ]
}
