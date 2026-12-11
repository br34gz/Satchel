//
//  SatchelProjects.swift
//  Satchel
//
//  Projects: a named set of chats with its own instructions.
//
//  A project IS one of upstream's chat folders (ChatFolder, ChatStore+Folders),
//  so everything that already groups, syncs and lists folders keeps working.
//  Satchel adds two things on top: a Projects screen, and per-project
//  instructions that are added to the system prompt of every chat in the
//  project. Instructions are kept on this device (UserDefaults), keyed by the
//  folder id.
//

import SwiftUI

enum SatchelProjects {
    private static func key(_ folderId: String) -> String { "satchel.projectInstructions.\(folderId)" }

    static func instructions(folderId: String) -> String {
        UserDefaults.standard.string(forKey: key(folderId)) ?? ""
    }

    static func setInstructions(_ text: String, folderId: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: key(folderId))
        } else {
            UserDefaults.standard.set(text, forKey: key(folderId))
        }
    }

    /// The system prompt section for a chat in `folderId`, or nil when the
    /// project has no instructions.
    static func promptFragment(folderId: String, projectName: String?) -> String? {
        let text = instructions(folderId: folderId).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let name = (projectName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let heading = name.isEmpty ? "# Project instructions" : "# Project instructions (\(name))"
        return heading + "\nThe user set these instructions for every chat in this project. Follow them.\n\n" + text
    }
}

extension SatchelProjects {
    /// Drafts started with "New Chat in Project", by draft id. Main thread only.
    private static var pendingDrafts: [String: String] = [:]

    static func notePendingDraft(_ draftId: String, folderId: String) {
        pendingDrafts.removeAll()
        pendingDrafts[draftId] = folderId
    }

    static func pendingFolder(forDraft draftId: String) -> String? {
        pendingDrafts[draftId]
    }

    static func clearPendingDraft(_ draftId: String) {
        pendingDrafts[draftId] = nil
    }
}

extension Notification.Name {
    /// Asks the chat on screen to open its details sheet (title, project,
    /// artifacts). Posted by the chat's three-dot menu.
    static let satchelOpenChatDetails = Notification.Name("satchel.openChatDetails")
}

// MARK: - Project picker rows (used in the chat details sheet)

/// The rows of a "Project" section: every project with a tick on the chat's
/// current one, "No Project", and "New Project". Moves the chat on tap.
struct SatchelProjectPickerRows: View {
    let sessionId: String
    @State private var folders: [ChatFolder] = []
    @State private var currentFolderId: String?
    @State private var showNewProject = false
    @State private var newProjectName = ""

    var body: some View {
        Group {
            ForEach(folders) { folder in
                row(title: folder.name, systemImage: "folder", isOn: currentFolderId == folder.id) {
                    move(to: folder.id)
                }
            }
            row(title: "No Project", systemImage: "tray", isOn: currentFolderId == nil) {
                move(to: nil)
            }
            Button {
                newProjectName = ""
                showNewProject = true
            } label: {
                Label("New Project", systemImage: "plus")
            }
            // On this one row, not the Group: a modifier on a Group inside a
            // List is copied onto every row.
            .task { await load() }
            .alert("New Project", isPresented: $showNewProject) {
                TextField("Project Name", text: $newProjectName)
                Button("Cancel", role: .cancel) {}
                Button("Create") { createAndMove() }
            }
        }
    }

    private func row(title: String, systemImage: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Label {
                    Text(verbatim: title).foregroundStyle(Color(UIColor.label))
                } icon: {
                    Image(systemName: systemImage)
                }
                Spacer()
                if isOn {
                    Image(systemName: "checkmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func load() async {
        folders = await ChatStore.shared.listFolders().sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        currentFolderId = await ChatStore.shared.getSession(sessionId)?.folderId
    }

    private func move(to folderId: String?) {
        currentFolderId = folderId
        let sid = sessionId
        Task {
            await ChatStore.shared.setFolder(folderId, forSessions: [sid])
        }
    }

    private func createAndMove() {
        let name = newProjectName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let sid = sessionId
        Task { @MainActor in
            let folder: ChatFolder
            if let existing = await ChatStore.shared.findFolderByName(name) {
                folder = existing
            } else {
                folder = await ChatStore.shared.createFolder(name: name)
            }
            await ChatStore.shared.setFolder(folder.id, forSessions: [sid])
            await load()
        }
    }
}

// MARK: - One chat's artifacts (used in the chat details sheet)

struct SatchelChatArtifactRows: View {
    let sessionId: String
    @State private var items: [SatchelArtifact] = []
    @State private var isLoaded = false
    @State private var opened: SatchelArtifact?

    var body: some View {
        // One list row holding every artifact, so the loader and the viewer
        // are attached once.
        VStack(alignment: .leading, spacing: 0) {
            if !isLoaded {
                ProgressView()
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 8)
            } else if items.isEmpty {
                Text("Nothing made in this chat yet.")
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            }
            ForEach(items) { item in
                Button {
                    opened = item
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: item.kind.symbol)
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: item.pageTitle ?? item.name)
                                .foregroundStyle(Color(UIColor.label))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text(verbatim: (item.pageTitle == nil ? "" : "\(item.name) · ")
                                 + item.modified.formatted(.relative(presentation: .named)))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color(UIColor.tertiaryLabel))
                    }
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .satchelArtifactRowActions(item) { gone in items.removeAll { $0.id == gone.id } }
            }
        }
        .task {
            let base = AIChatViewModel.minisPersistentBase
            let sid = sessionId
            items = await Task.detached(priority: .userInitiated) {
                SatchelArtifactScanner.scan(base: base, sessionId: sid)
            }.value
            isLoaded = true
        }
        // [Satchel] The same viewer a file link opens in chat: a sheet with
        // its controls in a bar at the top, so nothing covers the page.
        .satchelArtifactViewer(item: $opened)
    }
}

// MARK: - Projects screen

@MainActor
final class SatchelProjectsModel: ObservableObject {
    @Published var folders: [ChatFolder] = []
    @Published var sessionsByFolder: [String: [ChatSession]] = [:]
    @Published var isLoaded = false

    func load() async {
        let all = await ChatStore.shared.listFolders()
        let sessions = await ChatStore.shared.listSessions()
        var grouped: [String: [ChatSession]] = [:]
        for session in sessions {
            guard let fid = session.folderId, !session.isChild else { continue }
            grouped[fid, default: []].append(session)
        }
        for key in grouped.keys {
            grouped[key]?.sort { $0.updatedAt > $1.updatedAt }
        }
        folders = all.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        sessionsByFolder = grouped
        isLoaded = true
    }

    func create(name: String) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if await ChatStore.shared.findFolderByName(trimmed) == nil {
            _ = await ChatStore.shared.createFolder(name: trimmed)
        }
        await load()
    }

    func rename(_ folder: ChatFolder, to name: String) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        await ChatStore.shared.renameFolder(folder.id, name: trimmed, desc: folder.desc)
        await load()
    }

    /// Removes the project and returns its chats to the main list. The chats
    /// themselves are kept.
    func delete(_ folder: ChatFolder) async {
        _ = await ChatStore.shared.dissolveFolder(folder.id)
        SatchelProjects.setInstructions("", folderId: folder.id)
        await load()
    }
}

struct SatchelProjectsView: View {
    /// The home screen's row-action channel, used to open a chat.
    let menuActions: SessionMenuActionChannel
    /// The home screen's button channel, used to start a chat in a project.
    let fabActions: FABActionChannel

    @StateObject private var model = SatchelProjectsModel()
    @Environment(\.dismiss) private var dismiss
    @State private var showNewProject = false
    @State private var newProjectName = ""

    var body: some View {
        NavigationStack {
            List {
                if model.isLoaded && model.folders.isEmpty {
                    Section {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("No projects yet")
                                .font(.headline)
                            Text("A project keeps related chats together and can carry its own instructions.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 6)
                    }
                }
                ForEach(model.folders) { folder in
                    NavigationLink {
                        SatchelProjectDetailView(folder: folder, model: model, openChat: openChat, newChat: newChat)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "folder")
                                .foregroundStyle(Color.accentColor)
                                .frame(width: 26)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: folder.name)
                                    .font(.body.weight(.medium))
                                Text(verbatim: countText(model.sessionsByFolder[folder.id]?.count ?? 0))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .navigationTitle("Projects")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        newProjectName = ""
                        showNewProject = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel(Text("New Project"))
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .alert("New Project", isPresented: $showNewProject) {
                TextField("Project Name", text: $newProjectName)
                Button("Cancel", role: .cancel) {}
                Button("Create") {
                    let name = newProjectName
                    Task { await model.create(name: name) }
                }
            }
            .task { await model.load() }
        }
    }

    private func countText(_ count: Int) -> String {
        count == 1 ? "1 chat" : "\(count) chats"
    }

    /// Close the Projects sheet, then start a chat that is filed in the project.
    private func newChat(_ folderId: String) {
        let channel = fabActions
        dismiss()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 400_000_000)
            channel.send(.newChatInProject(folderId))
        }
    }

    /// Close the Projects sheet, then ask the home screen to open the chat.
    private func openChat(_ sessionId: String) {
        let channel = menuActions
        dismiss()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 400_000_000)
            channel.send(.open(sessionId))
        }
    }
}

struct SatchelProjectDetailView: View {
    let folder: ChatFolder
    @ObservedObject var model: SatchelProjectsModel
    let openChat: (String) -> Void
    let newChat: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var instructions = ""
    @State private var showRename = false
    @State private var renameText = ""
    @State private var showDelete = false
    /// 0 = Chats, 1 = Artifacts.
    @State private var tab = 0
    @State private var artifacts: [SatchelArtifact] = []
    @State private var artifactsLoaded = false
    @State private var openedArtifact: SatchelArtifact?

    private var currentName: String {
        model.folders.first(where: { $0.id == folder.id })?.name ?? folder.name
    }

    private var chats: [ChatSession] { model.sessionsByFolder[folder.id] ?? [] }

    /// Everything made in this project's chats, newest first.
    @ViewBuilder
    private var artifactsSection: some View {
        Section {
            if !artifactsLoaded {
                ProgressView()
                    .frame(maxWidth: .infinity, alignment: .center)
            } else if artifacts.isEmpty {
                Text("Nothing made in this project's chats yet.")
                    .font(.subheadline)
                    .foregroundStyle(Color(UIColor.secondaryLabel))
            }
            ForEach(artifacts) { item in
                Button {
                    openedArtifact = item
                } label: {
                    HStack(spacing: 12) {
                        SatchelArtifactThumbnail(item: item, height: 44)
                            .frame(width: 60)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: item.displayTitle)
                                .foregroundStyle(Color(UIColor.label))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text(verbatim: item.displaySubtitle.isEmpty ? item.kind.title : item.displaySubtitle)
                                .font(.caption)
                                .foregroundStyle(Color(UIColor.secondaryLabel))
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 52)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .satchelArtifactRowActions(item) { gone in artifacts.removeAll { $0.id == gone.id } }
            }
        }
    }

    private func loadArtifacts() async {
        let base = AIChatViewModel.minisPersistentBase
        let members = chats.map { (id: $0.id, title: $0.title ?? "") }
        let ids = members.map(\.id)
        let found = await Task.detached(priority: .userInitiated) {
            ids.flatMap { SatchelArtifactScanner.scan(base: base, sessionId: $0) }
        }.value
        var titles: [String: String] = [:]
        for member in members { titles[member.id] = member.title }
        artifacts = found.map { item in
            var item = item
            item.sessionTitle = titles[item.sessionId] ?? ""
            return item
        }.sorted { $0.modified > $1.modified }
        artifactsLoaded = true
    }

    private var instructionsPreview: String {
        let text = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "None. Tap to add some for this project's chats." : text
    }

    var body: some View {
        List {
            Section {
                Picker("View", selection: $tab) {
                    Text("Chats").tag(0)
                    Text("Artifacts").tag(1)
                }
                .pickerStyle(.segmented)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }

            if tab == 1 {
                artifactsSection
            } else {
            // Chats come first: they are what the page is for.
            Section {
                if chats.isEmpty {
                    Text("No chats yet. Start one with the button at the top.")
                        .font(.subheadline)
                        .foregroundStyle(Color(UIColor.secondaryLabel))
                }
                ForEach(chats) { chat in
                    Button {
                        openChat(chat.id)
                    } label: {
                        HStack {
                            Text(verbatim: chat.title ?? "New Chat")
                                .foregroundStyle(Color(UIColor.label))
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color(UIColor.tertiaryLabel))
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Text("Chats")
            }

            // Instructions are optional, so they are one row that opens an
            // editor, not an empty box on the page.
            Section {
                NavigationLink {
                    SatchelProjectInstructionsEditor(folderId: folder.id, projectName: currentName)
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Instructions")
                            .foregroundStyle(Color(UIColor.label))
                        Text(verbatim: instructionsPreview)
                            .font(.subheadline)
                            .foregroundStyle(Color(UIColor.secondaryLabel))
                            .lineLimit(2)
                    }
                    .padding(.vertical, 4)
                }
            } footer: {
                Text("Optional. Added to every chat in this project.")
            }
            }
        }
        .task(id: chats.map(\.id)) { await loadArtifacts() }
        // [Satchel] The same viewer a file link opens in chat: a sheet with
        // its controls in a bar at the top, so nothing covers the page.
        .satchelArtifactViewer(item: $openedArtifact)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    newChat(folder.id)
                } label: {
                    Image(systemName: "square.and.pencil")
                }
                .accessibilityLabel(Text("New Chat in Project"))
                Menu {
                    Button {
                        renameText = currentName
                        showRename = true
                    } label: {
                        Label("Rename Project", systemImage: "pencil")
                    }
                    Button(role: .destructive) {
                        showDelete = true
                    } label: {
                        Label("Delete Project", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .accessibilityLabel(Text("Project options"))
            }
        }
        .navigationTitle(Text(verbatim: currentName))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { instructions = SatchelProjects.instructions(folderId: folder.id) }
        .alert("Rename Project", isPresented: $showRename) {
            TextField("Project Name", text: $renameText)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                let name = renameText
                Task { await model.rename(folder, to: name) }
            }
        }
        .alert("Delete Project?", isPresented: $showDelete) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                Task {
                    await model.delete(folder)
                    dismiss()
                }
            }
        } message: {
            Text("Its chats are kept and return to the main list.")
        }
    }
}

/// The full-screen editor for a project's instructions. Saves as you type.
struct SatchelProjectInstructionsEditor: View {
    let folderId: String
    let projectName: String
    @State private var text = ""
    @State private var loaded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .topLeading) {
                TextEditor(text: $text)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .accessibilityLabel(Text("Project instructions"))
                if text.isEmpty {
                    Text("For example: keep answers short, prefer shell commands I can paste, assume a home network with one exit node.")
                        .foregroundStyle(Color(UIColor.placeholderText))
                        .padding(.horizontal, 13)
                        .padding(.vertical, 16)
                        .allowsHitTesting(false)
                }
            }
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(UIColor.secondarySystemBackground)))
            Text("Added to every chat in this project, from its next message. Kept on this device.")
                .font(.footnote)
                .foregroundStyle(Color(UIColor.secondaryLabel))
                .padding(.horizontal, 4)
        }
        .padding(16)
        .navigationTitle("Instructions")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !loaded else { return }
            text = SatchelProjects.instructions(folderId: folderId)
            loaded = true
        }
        .onChange(of: text) { newValue in
            guard loaded else { return }
            SatchelProjects.setInstructions(newValue, folderId: folderId)
        }
    }
}
