import SwiftUI
import WebKit

/// A small app that runs in the Linux system on this device: a command that
/// starts it, and the address its interface appears at.
struct SatchelApp: Identifiable, Equatable {
    /// The app's folder name under shared/apps.
    let id: String
    var name: String
    var command: String
    /// Where it answers, such as "localhost:8090".
    var address: String
    /// What it installs or relies on, as its maker declared.
    var needs: [String] = []
    /// The model that made it, if one did.
    var builtBy: String = ""

    var url: URL? {
        let trimmed = address.trimmingCharacters(in: .whitespaces)
        return URL(string: trimmed.contains("://") ? trimmed : "http://" + trimmed)
    }

    /// Changes when what would be run changes, so a rewritten command needs
    /// the user's say again.
    var approvalKey: String { id + "\n" + command + "\n" + address }

    var letter: String { String(name.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased() }

    var tint: Color {
        let palette: [Color] = [.green, .orange, .blue, .pink, .purple, .teal, .indigo, .mint]
        let sum = id.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
        return palette[sum % palette.count]
    }
}

/// The apps on this device and whichever of them are running.
@MainActor
final class SatchelAppStore: ObservableObject {
    static let shared = SatchelAppStore()

    enum Phase: Equatable {
        case starting
        case running
        case failed(String)
    }

    struct Run: Equatable {
        var phase: Phase = .starting
        var startedAt = Date()
        var readyAt: Date?
        var lines: [String] = []
        /// Something in the output looked like packages being installed.
        var installing = false
        var pid: Int32 = 0
        var token = UUID()
    }

    @Published private(set) var apps: [SatchelApp] = []
    @Published private(set) var runs: [String: Run] = [:]
    @Published private(set) var approved: Set<String>
    /// The app whose screen is up, so no notice is sent about it.
    var onScreen: String?
    /// An app to open as soon as the Apps screen is showing.
    @Published var pendingOpen: String?
    /// Each running app's page, kept while the app runs. Closing an app's
    /// screen does not throw its page away, so music it is playing carries
    /// on and it comes back where it was left.
    private var pages: [String: WKWebView] = [:]

    func page(for app: SatchelApp) -> WKWebView {
        if let page = pages[app.id] { return page }
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        let page = WKWebView(frame: .zero, configuration: configuration)
        page.allowsBackForwardNavigationGestures = true
        SatchelBackgroundAudio.shared.prepare(page)
        if let url = app.url { page.load(URLRequest(url: url)) }
        pages[app.id] = page
        return page
    }

    private static let approvedKey = "satchel.apps.approved"

    /// Where apps live. To a model this is /var/minis/shared/apps.
    static var folder: URL {
        AIChatViewModel.minisSharedPersistentDir.appendingPathComponent("apps", isDirectory: true)
    }

    private init() {
        approved = Set(UserDefaults.standard.stringArray(forKey: Self.approvedKey) ?? [])
        reload()
    }

    var runningCount: Int { runs.values.filter { $0.phase == .running }.count }

    // MARK: The list

    func reload() {
        let manager = FileManager.default
        let folders = (try? manager.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil)) ?? []
        var found: [SatchelApp] = []
        for folder in folders {
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("app.json")),
                  let info = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let command = info["command"] as? String, !command.isEmpty,
                  let address = info["address"] as? String, !address.isEmpty else { continue }
            let id = folder.lastPathComponent
            found.append(SatchelApp(
                id: id,
                name: (info["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? id,
                command: command,
                address: address,
                needs: info["needs"] as? [String] ?? [],
                builtBy: info["builtBy"] as? String ?? ""))
        }
        apps = found.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func app(_ id: String) -> SatchelApp? { apps.first { $0.id == id } }

    /// Saves an app the user wrote by hand. It is theirs, so it is approved.
    @discardableResult
    func save(name: String, command: String, address: String, replacing existing: SatchelApp? = nil) -> SatchelApp? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let command = command.trimmingCharacters(in: .whitespacesAndNewlines)
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !command.isEmpty, !address.isEmpty else { return nil }
        var id = existing?.id ?? ""
        if id.isEmpty {
            let slug = name.lowercased().map { $0.isLetter || $0.isNumber ? String($0) : "-" }.joined()
                .split(separator: "-").joined(separator: "-")
            id = slug.isEmpty ? "app" : slug
            var n = 2
            while apps.contains(where: { $0.id == id }) {
                id = (slug.isEmpty ? "app" : slug) + "-\(n)"
                n += 1
            }
        }
        let folder = Self.folder.appendingPathComponent(id, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var info: [String: Any] = ["name": name, "command": command, "address": address]
        if let existing {
            info["needs"] = existing.needs
            info["builtBy"] = existing.builtBy
        }
        guard let data = try? JSONSerialization.data(withJSONObject: info, options: [.prettyPrinted, .sortedKeys]) else { return nil }
        try? data.write(to: folder.appendingPathComponent("app.json"))
        reload()
        guard let saved = app(id) else { return nil }
        approve(saved)
        return saved
    }

    func delete(_ app: SatchelApp) {
        stop(app)
        try? FileManager.default.removeItem(at: Self.folder.appendingPathComponent(app.id, isDirectory: true))
        reload()
    }

    // MARK: The user's say

    func isApproved(_ app: SatchelApp) -> Bool { approved.contains(app.approvalKey) }

    func approve(_ app: SatchelApp) {
        approved.insert(app.approvalKey)
        UserDefaults.standard.set(Array(approved), forKey: Self.approvedKey)
    }

    // MARK: Running

    func run(for app: SatchelApp) -> Run? { runs[app.id] }

    /// Starts `app` unless it is already starting or running.
    func start(_ app: SatchelApp) {
        guard isApproved(app) else { return }
        if let run = runs[app.id], run.phase == .starting || run.phase == .running { return }
        var run = Run()
        run.lines = ["$ " + app.command]
        let token = run.token
        runs[app.id] = run
        Task { @MainActor in
            guard await Self.bootLinux() else {
                fail(app.id, token, "The Linux system could not be started.")
                return
            }
            watchForAnswer(app, token)
            let id = app.id
            do {
                let result = try await ISHExecutionCoordinator.shared.execute(
                    sessionId: "satchel-app-" + id,
                    command: app.command,
                    timeout: 60 * 60 * 24 * 7,
                    lineCallback: { line in
                        Task { @MainActor in SatchelAppStore.shared.note(line, id, token) }
                    },
                    pidCallback: { pid in
                        Task { @MainActor in SatchelAppStore.shared.notePid(pid, id, token) }
                    })
                ended(id, token, code: result.exitCode)
            } catch {
                fail(id, token, error.localizedDescription)
            }
        }
    }

    func stop(_ app: SatchelApp) {
        if let page = pages.removeValue(forKey: app.id) {
            page.stopLoading()
            page.loadHTMLString("", baseURL: nil)
        }
        guard let run = runs[app.id] else { return }
        runs[app.id] = nil
        let pid = run.pid
        let session = "satchel-app-" + app.id
        Task {
            await ISHExecutionCoordinator.shared.stopCurrentCommand(sessionId: session)
            if pid > 0 { ISHShellExecutor.killProcessGroup(pid) }
        }
    }

    private static func bootLinux() async -> Bool {
        if ISHKernel.shared.isBooted { return true }
        do {
            try RootfsManager.shared.installIfNeeded()
        } catch {
            return false
        }
        let result = ISHKernel.shared.boot(withRootPath: RootfsManager.shared.rootfsPath.path)
        guard result >= 0 else { return false }
        installSessionFileChangeTracker(kernel: ISHKernel.shared)
        return true
    }

    private func note(_ line: String, _ id: String, _ token: UUID) {
        guard var run = runs[id], run.token == token else { return }
        run.lines.append(line)
        if run.lines.count > 400 { run.lines.removeFirst(run.lines.count - 400) }
        if !run.installing, run.phase == .starting {
            let lower = line.lowercased()
            let hints = ["collecting ", "installing ", "downloading ", "pip install", "apk add", "fetch http",
                         "npm install", "added ", "building wheel", "(1/"]
            if hints.contains(where: { lower.contains($0) }) { run.installing = true }
        }
        runs[id] = run
    }

    private func notePid(_ pid: Int32, _ id: String, _ token: UUID) {
        guard var run = runs[id], run.token == token else { return }
        run.pid = pid
        runs[id] = run
    }

    private func fail(_ id: String, _ token: UUID, _ reason: String) {
        guard var run = runs[id], run.token == token else { return }
        run.phase = .failed(reason)
        runs[id] = run
        SatchelHaptics.failed()
    }

    /// The start command has ended. Before the app answered, that is a
    /// failure; after, the app has stopped.
    private func ended(_ id: String, _ token: UUID, code: Int) {
        guard let run = runs[id], run.token == token else { return }
        if run.phase == .starting {
            let seconds = Int(Date().timeIntervalSince(run.startedAt))
            fail(id, token, "The start command stopped after \(seconds) s, before the app answered (exit code \(code)).")
        } else {
            runs[id] = nil
        }
    }

    /// Asks the app's address until something answers.
    private func watchForAnswer(_ app: SatchelApp, _ token: UUID) {
        guard let url = app.url else {
            fail(app.id, token, "The address \(app.address) is not one that can be opened.")
            return
        }
        Task { @MainActor in
            var request = URLRequest(url: url)
            request.timeoutInterval = 3
            request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            // Up to 20 minutes: a first start may install a good deal.
            for _ in 0..<800 {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard let run = runs[app.id], run.token == token, run.phase == .starting else { return }
                if (try? await URLSession.shared.data(for: request)) != nil {
                    guard var ready = runs[app.id], ready.token == token, ready.phase == .starting else { return }
                    ready.phase = .running
                    ready.readyAt = Date()
                    runs[app.id] = ready
                    SatchelHaptics.done()
                    if onScreen != app.id {
                        SatchelNotice.shared.show(title: "Ready", detail: app.name, footnote: app.address,
                                                  sessionId: "", appId: app.id)
                    }
                    return
                }
            }
            fail(app.id, token, "Nothing answered at \(app.address) after 20 minutes.")
        }
    }
}

extension Notification.Name {
    static let satchelOpenApp = Notification.Name("satchelOpenApp")
}
