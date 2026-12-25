import SwiftUI

// MARK: - Reading the screen

enum SatchelTerminalText {
    /// What the terminal is showing now, as plain text.
    static func screen(_ emulator: TerminalEmulator) -> String {
        var lines: [String] = []
        for row in emulator.visibleLines() {
            var line = ""
            for cell in row {
                line.unicodeScalars.append(Unicode.Scalar(cell.glyph.first) ?? " ")
                for extra in cell.glyph.rest {
                    if let scalar = Unicode.Scalar(extra) { line.unicodeScalars.append(scalar) }
                }
            }
            while line.last == " " || line.last == "\u{0}" { line.removeLast() }
            lines.append(line.replacingOccurrences(of: "\u{0}", with: " "))
        }
        while lines.last?.isEmpty == true { lines.removeLast() }
        while lines.first?.isEmpty == true { lines.removeFirst() }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Saved commands

struct SatchelSavedCommand: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var command: String
}

@MainActor
final class SatchelSavedCommands: ObservableObject {
    static let shared = SatchelSavedCommands()
    private static let key = "satchel.terminal.savedCommands"

    @Published private(set) var items: [SatchelSavedCommand] = []

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode([SatchelSavedCommand].self, from: data) {
            items = saved
        }
    }

    func add(name: String, command: String) {
        let command = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.isEmpty else { return }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        items.removeAll { $0.command == command }
        items.insert(SatchelSavedCommand(name: name.isEmpty ? command : name, command: command), at: 0)
        save()
    }

    func remove(at offsets: IndexSet) {
        items.remove(atOffsets: offsets)
        save()
    }

    func move(from source: IndexSet, to destination: Int) {
        items.move(fromOffsets: source, toOffset: destination)
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }
}

// MARK: - Asking a model for a command

/// Asks a model for a shell command. The question goes to one chat kept for
/// the purpose ("Terminal Helper" in the chat list), so the model chosen for
/// it and what was asked before carry over. The answer comes back here; the
/// command is never run for the user.
@MainActor
final class SatchelTerminalHelper: ObservableObject {
    static let shared = SatchelTerminalHelper()
    private static let chatKey = "satchel.terminal.helperChat"

    struct Answer: Equatable {
        var command: String
        var note: String
    }

    @Published private(set) var isAsking = false
    @Published private(set) var answer: Answer?
    @Published private(set) var problem: String?
    /// The helper chat, once it exists.
    @Published private(set) var chatId: String? = UserDefaults.standard.string(forKey: SatchelTerminalHelper.chatKey)

    func clear() {
        answer = nil
        problem = nil
    }

    /// The helper chat's id, making the chat if there is none.
    func ensureChat() async -> String? {
        await chat()?.sessionId
    }

    private func chat() async -> AIChatViewModel? {
        if let id = chatId, await ChatStore.shared.getSession(id) != nil {
            let (cached, isNew) = ViewModelCache.shared.getOrCreate(for: id)
            if isNew { await cached.loadSession() }
            return cached
        }
        let draft = ViewModelCache.shared.createDraft()
        _ = await draft.ensureSessionReturningId(reason: .intent)
        guard let id = draft.sessionId else { return nil }
        ViewModelCache.shared.cacheDraft(draft, sessionId: id)
        chatId = id
        UserDefaults.standard.set(id, forKey: Self.chatKey)
        return draft
    }

    func ask(_ request: String, screen: String?) {
        let request = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !request.isEmpty, !isAsking else { return }
        isAsking = true
        answer = nil
        problem = nil
        Task { @MainActor in
            defer { isAsking = false }
            guard let vm = await chat() else {
                problem = "Could not start the helper chat."
                return
            }
            if vm.isProcessing {
                for await processing in vm.$isProcessing.values where !processing { break }
            }
            var text = "Terminal helper. Write ONE shell command for the Alpine Linux shell on this device (BusyBox sh) that does what I describe. "
            text += "Do not run anything and do not use any tools. Reply with the command alone in a fenced code block, then one short sentence saying what it does. "
            text += "If it could delete or overwrite something, say so in that sentence.\n\nWhat I want: " + request
            if let screen, !screen.isEmpty {
                text += "\n\nThe terminal shows:\n```\n" + String(screen.suffix(3000)) + "\n```"
            }
            let before = vm.messages.count
            vm.send(overrideText: text)
            // Wait for the reply to start, then to finish.
            var waited = 0
            while !vm.isProcessing, vm.messages.count <= before + 1, waited < 40 {
                try? await Task.sleep(nanoseconds: 100_000_000)
                waited += 1
            }
            if vm.isProcessing {
                for await processing in vm.$isProcessing.values where !processing { break }
            }
            guard let reply = vm.messages.last(where: { $0.role == .assistant }) else {
                problem = "No answer came back."
                return
            }
            if let error = reply.error, !error.isEmpty {
                problem = error
                return
            }
            let body = reply.blocks.compactMap { block -> String? in
                if case .text = block.kind { return block.content }
                return nil
            }.joined(separator: "\n\n")
            guard let parsed = Self.parse(body) else {
                problem = body.isEmpty ? "No answer came back." : body
                return
            }
            answer = parsed
        }
    }

    /// The first fenced block is the command; what is left is the note.
    static func parse(_ reply: String) -> Answer? {
        let parts = reply.components(separatedBy: "```")
        guard parts.count >= 3 else { return nil }
        var code = parts[1]
        if let newline = code.firstIndex(of: "\n") {
            let first = code[..<newline].trimmingCharacters(in: .whitespaces)
            // A language tag on the opening fence ("sh", "bash") is not the command.
            if !first.contains(" "), first.count < 12, code[code.index(after: newline)...].contains(where: { !$0.isWhitespace }) {
                code = String(code[code.index(after: newline)...])
            }
        }
        let command = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.isEmpty else { return nil }
        let note = (parts[0] + " " + parts[2...].joined(separator: " "))
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return Answer(command: command, note: note)
    }
}

/// Describe what you want; a model writes the command; you decide what to
/// do with it.
struct SatchelTerminalAskView: View {
    let screen: String
    /// Puts text on the shell's prompt, without running it.
    let onUse: (String) -> Void

    @ObservedObject private var helper = SatchelTerminalHelper.shared
    @ObservedObject private var providers = ProviderConfigStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var request = ""
    @State private var includeScreen = false
    @State private var showModelPicker = false
    @State private var saved = false
    @FocusState private var focused: Bool

    private var modelName: String { SatchelModelName.full(for: helper.chatId, store: providers) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("For example: find the five largest files here", text: $request, axis: .vertical)
                        .lineLimit(2...5)
                        .focused($focused)
                    Toggle("Include What Is on Screen", isOn: $includeScreen)
                } header: {
                    Text("What do you want to do?")
                } footer: {
                    Text("The command is put on the prompt for you to read. It is never run for you.")
                }

                Section {
                    Button {
                        showModelPicker = true
                    } label: {
                        HStack {
                            Text("Model").foregroundStyle(Color(UIColor.label))
                            Spacer()
                            Text(verbatim: modelName).foregroundStyle(.secondary).lineLimit(1)
                            Image(systemName: "chevron.up.chevron.down").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }

                if helper.isAsking {
                    Section {
                        HStack(spacing: 10) {
                            SatchelWorkingMark(size: 16, color: .secondary)
                            Text(verbatim: "\(modelName) is writing a command…")
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                if let answer = helper.answer {
                    Section {
                        Text(verbatim: answer.command)
                            .font(.system(.callout, design: .monospaced))
                            .textSelection(.enabled)
                        if !answer.note.isEmpty {
                            Text(verbatim: answer.note)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        Button {
                            SatchelHaptics.tap()
                            onUse(answer.command)
                            dismiss()
                        } label: {
                            Label("Put on the Prompt", systemImage: "arrow.down.to.line")
                        }
                        Button {
                            SatchelHaptics.tap()
                            SatchelSavedCommands.shared.add(name: request, command: answer.command)
                            saved = true
                        } label: {
                            Label(saved ? "Saved" : "Save Command", systemImage: saved ? "checkmark" : "bookmark")
                        }
                        .disabled(saved)
                    } header: {
                        Text("Command")
                    }
                }

                if let problem = helper.problem {
                    Section {
                        Text(verbatim: problem)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } header: {
                        Text("No command came back")
                    }
                }
            }
            .navigationTitle("Ask for a Command")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Ask") {
                        saved = false
                        focused = false
                        helper.ask(request, screen: includeScreen ? screen : nil)
                    }
                    .fontWeight(.semibold)
                    .disabled(helper.isAsking || request.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                helper.clear()
                focused = true
            }
            .sheet(isPresented: $showModelPicker) {
                NavigationStack {
                    SessionModelPicker(sessionId: helper.chatId, existingSessionId: {
                        await helper.ensureChat()
                    })
                }
                .presentationDetents([.large])
            }
        }
    }
}

/// Commands kept for reuse. A tap puts one on the prompt.
struct SatchelSavedCommandsView: View {
    let onUse: (String) -> Void
    @ObservedObject private var store = SatchelSavedCommands.shared
    @Environment(\.dismiss) private var dismiss
    @State private var adding = false
    @State private var newName = ""
    @State private var newCommand = ""

    var body: some View {
        NavigationStack {
            List {
                if adding {
                    Section {
                        TextField("Name", text: $newName)
                        TextField("Command", text: $newCommand, axis: .vertical)
                            .font(.system(.callout, design: .monospaced))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button("Save") {
                            store.add(name: newName, command: newCommand)
                            newName = ""
                            newCommand = ""
                            adding = false
                        }
                        .disabled(newCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    } header: {
                        Text("New command")
                    }
                }
                Section {
                    if store.items.isEmpty {
                        Text("Nothing saved yet. Add a command here, or save one from Ask for a Command.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(store.items) { item in
                        Button {
                            SatchelHaptics.tap()
                            onUse(item.command)
                            dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(verbatim: item.name)
                                    .foregroundStyle(Color(UIColor.label))
                                    .lineLimit(1)
                                if item.name != item.command {
                                    Text(verbatim: item.command)
                                        .font(.system(.footnote, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                            }
                        }
                    }
                    .onDelete { store.remove(at: $0) }
                    .onMove { store.move(from: $0, to: $1) }
                } footer: {
                    Text("Tap one to put it on the prompt. It is not run until you press return. Swipe to delete, hold and drag to reorder.")
                }
            }
            .navigationTitle("Saved Commands")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        adding.toggle()
                    } label: {
                        Image(systemName: adding ? "xmark" : "plus")
                    }
                    .accessibilityLabel(Text(adding ? "Cancel" : "Add a Command"))
                }
            }
        }
    }
}
