import SwiftUI
import UserNotifications

// A native app is described, not coded: the app's own server (in the Linux
// system) answers with JSON saying what is on each screen, and Satchel draws
// it with the pieces in SatchelNativePieces.swift. Nothing a model writes is
// compiled; iOS would not run it if it were.

/// One piece of a description: a JSON object, read leniently, so a number
/// sent as text or a missing key is never a crash.
struct SUINode: @unchecked Sendable {
    let raw: [String: Any]

    init(_ raw: [String: Any]) { self.raw = raw }

    init?(any: Any?) {
        guard let dictionary = any as? [String: Any] else { return nil }
        raw = dictionary
    }

    var type: String { string("type") ?? "" }

    func has(_ key: String) -> Bool {
        guard let value = raw[key] else { return false }
        return !(value is NSNull)
    }

    func string(_ key: String) -> String? {
        if let text = raw[key] as? String { return text }
        if let number = raw[key] as? NSNumber { return number.stringValue }
        return nil
    }

    /// The text for `key`, or nothing.
    func text(_ key: String) -> String { string(key) ?? "" }

    /// Text that is there and not blank.
    func filled(_ key: String) -> String? {
        guard let text = string(key), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return text
    }

    func double(_ key: String) -> Double? {
        if let text = raw[key] as? String { return Double(text) }
        if let number = raw[key] as? NSNumber { return number.doubleValue }
        return nil
    }

    func int(_ key: String) -> Int? {
        guard let value = double(key), value.isFinite, abs(value) < 1e12 else { return nil }
        return Int(value)
    }

    func bool(_ key: String, _ fallback: Bool = false) -> Bool {
        if let text = raw[key] as? String {
            let lowered = text.lowercased()
            return lowered == "true" || lowered == "1" || lowered == "yes"
        }
        if let number = raw[key] as? NSNumber { return number.boolValue }
        return fallback
    }

    func node(_ key: String) -> SUINode? { SUINode(any: raw[key]) }

    func nodes(_ key: String) -> [SUINode] {
        guard let list = raw[key] as? [Any] else { return [] }
        return list.compactMap { SUINode(any: $0) }
    }

    /// What happens on a tap. A bare string is short for opening that screen.
    func action(_ key: String = "action") -> SUINode? {
        if let path = raw[key] as? String, !path.isEmpty {
            return SUINode(["type": "open", "screen": path])
        }
        return node(key)
    }
}

struct SUIRoute: Hashable, Identifiable {
    let id = UUID()
    let path: String
}

struct SUIError: LocalizedError {
    let message: String
    var detail: String = ""
    var errorDescription: String? { message }
}

enum SUIColor {
    static func named(_ name: String?) -> Color? {
        guard let name = name?.trimmingCharacters(in: .whitespaces).lowercased(), !name.isEmpty else { return nil }
        if name.hasPrefix("#") { return hex(String(name.dropFirst())) }
        switch name {
        case "accent", "tint": return .accentColor
        case "primary": return .primary
        case "secondary": return .secondary
        case "red": return .red
        case "orange": return .orange
        case "yellow": return .yellow
        case "green": return .green
        case "mint": return .mint
        case "teal": return .teal
        case "cyan": return .cyan
        case "blue": return .blue
        case "indigo": return .indigo
        case "purple": return .purple
        case "pink": return .pink
        case "brown": return .brown
        case "gray", "grey": return .gray
        case "white": return .white
        case "black": return .black
        default: return nil
        }
    }

    static func hex(_ text: String) -> Color? {
        guard text.count == 6 || text.count == 8 else { return nil }
        var value: UInt64 = 0
        guard Scanner(string: text).scanHexInt64(&value) else { return nil }
        if text.count == 6 {
            return Color(red: Double((value >> 16) & 0xFF) / 255,
                         green: Double((value >> 8) & 0xFF) / 255,
                         blue: Double(value & 0xFF) / 255)
        }
        return Color(red: Double((value >> 24) & 0xFF) / 255,
                     green: Double((value >> 16) & 0xFF) / 255,
                     blue: Double((value >> 8) & 0xFF) / 255,
                     opacity: Double(value & 0xFF) / 255)
    }
}

enum SUISymbol {
    /// A system symbol name that exists, so a mistyped one is never a gap.
    static func safe(_ name: String?, fallback: String = "circle") -> String {
        guard let name, !name.isEmpty, UIImage(systemName: name) != nil else { return fallback }
        return name
    }
}

/// One thing the player can play.
struct SUITrack: Identifiable, Equatable {
    let id = UUID()
    /// The app's own name for it.
    let key: String
    let title: String
    let artist: String
    let album: String
    let artwork: String?
    let url: String
    let duration: Double
    /// The whole description, for its actions and menu.
    var node: SUINode

    init?(_ node: SUINode) {
        guard let url = node.filled("url") else { return nil }
        self.url = url
        key = node.string("id") ?? url
        title = node.filled("title") ?? "Untitled"
        artist = node.text("artist")
        album = node.text("album")
        artwork = node.filled("artwork") ?? node.filled("image")
        duration = max(0, node.double("duration") ?? 0)
        self.node = node
    }

    static func == (a: SUITrack, b: SUITrack) -> Bool { a.id == b.id }
}

/// Where an action came from: the screen (for its form values and reloading)
/// and the stack of screens it sits in (for opening the next one).
struct SUIContext {
    weak var screen: SUIScreenModel?
    weak var stack: SUIStack?
}

@MainActor
final class SUIStack: ObservableObject {
    @Published var path: [SUIRoute] = []
}

struct SUISheet: Identifiable {
    let id = UUID()
    let path: String
    let stack: SUIStack
}

struct SUIToast: Identifiable, Equatable {
    let id = UUID()
    let text: String
    var symbol: String = ""
    var failed = false
}

/// An action waiting on the user: a yes or no, or something to type.
struct SUIPending: Identifiable {
    let id = UUID()
    let action: SUINode
    let context: SUIContext
    let info: SUINode
}

struct SUIShare: Identifiable {
    let id = UUID()
    let items: [Any]
}

/// What the screen showing a native app lends it: the things only that
/// screen can do.
struct SUIHost {
    var minimise: () -> Void = {}
    var showOutput: () -> Void = {}
    var change: () -> Void = {}
    var stop: () -> Void = {}
}

// MARK: - One running native app

/// The live state of one native app: where it answers, what it said about
/// itself, which screens are open. Kept while the app runs, so minimising
/// and coming back finds it as it was left.
@MainActor
final class SatchelNativeSession: ObservableObject {
    private static var live: [String: SatchelNativeSession] = [:]

    static func session(for app: SatchelApp) -> SatchelNativeSession {
        if let found = live[app.id], found.base == app.url { return found }
        let made = SatchelNativeSession(app: app)
        live[app.id] = made
        return made
    }

    /// The app has stopped: forget its screens and stop anything it plays.
    static func end(_ appId: String) {
        live[appId] = nil
        SatchelPlayer.shared.stop(ownedBy: appId)
    }

    let appId: String
    let appName: String
    let base: URL?

    @Published private(set) var manifest: SUINode?
    @Published private(set) var failure: SUIError?
    @Published var tab = 0
    @Published var sheet: SUISheet?
    @Published var cover: SUISheet?
    @Published var toast: SUIToast?
    @Published var confirm: SUIPending?
    @Published var prompt: SUIPending?
    @Published var promptValues: [String: String] = [:]
    @Published var share: SUIShare?
    @Published var showsPlayer = false
    /// Goes up when every screen should fetch itself again.
    @Published private(set) var revision = 0
    /// Calls to the app's server that have not come back yet.
    @Published private(set) var calls = 0
    private(set) var stacks: [SUIStack] = [SUIStack()]
    var host = SUIHost()

    private init(app: SatchelApp) {
        appId = app.id
        appName = app.name
        base = app.url
    }

    var tint: Color { SUIColor.named(manifest?.string("tint")) ?? .accentColor }

    var scheme: ColorScheme? {
        switch manifest?.string("appearance") {
        case "dark": return .dark
        case "light": return .light
        default: return nil
        }
    }

    var tabs: [SUINode] { manifest?.nodes("tabs") ?? [] }

    func stack(_ index: Int) -> SUIStack {
        while stacks.count <= index { stacks.append(SUIStack()) }
        return stacks[index]
    }

    // MARK: Fetching

    func url(_ path: String?) -> URL? {
        guard let path = path?.trimmingCharacters(in: .whitespacesAndNewlines), !path.isEmpty else { return nil }
        let lowered = path.lowercased()
        if lowered.hasPrefix("http://") || lowered.hasPrefix("https://") {
            return URL(string: path) ?? path.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed).flatMap { URL(string: $0) }
        }
        // Anything else is a path on the app's own server. No other scheme.
        guard !lowered.contains("://"), let base else { return nil }
        let made = URL(string: path, relativeTo: base)
            ?? path.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed).flatMap { URL(string: $0, relativeTo: base) }
        return made?.absoluteURL
    }

    func get(_ path: String) async throws -> SUINode {
        guard let url = url(path) else {
            throw SUIError(message: "\"\(path)\" is not somewhere this app can fetch.")
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        return try Self.read(data, response, path)
    }

    private static func read(_ data: Data, _ response: URLResponse, _ path: String) throws -> SUINode {
        let code = (response as? HTTPURLResponse)?.statusCode ?? 200
        let start = String(decoding: data.prefix(400), as: UTF8.self)
        guard code < 400 else {
            throw SUIError(message: "\(path) answered with error \(code).", detail: start)
        }
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let dictionary = object as? [String: Any] else {
            throw SUIError(message: "\(path) did not answer with a JSON object.", detail: start)
        }
        return SUINode(dictionary)
    }

    func loadIfNeeded() async {
        if manifest == nil { await load() }
    }

    func load() async {
        do {
            let found = try await get("/app")
            let count = max(1, found.nodes("tabs").count)
            while stacks.count < count { stacks.append(SUIStack()) }
            if tab >= count { tab = 0 }
            manifest = found
            failure = nil
        } catch let error as SUIError {
            failure = error
        } catch {
            failure = SUIError(message: error.localizedDescription)
        }
    }

    /// Start again from what the app says now.
    func reloadAll() {
        Task {
            await load()
            revision += 1
        }
    }

    // MARK: Actions

    func run(_ action: SUINode?, in context: SUIContext, confirmed: Bool = false, input: [String: Any] = [:]) {
        guard let action else { return }
        if !confirmed, let info = action.node("confirm") {
            confirm = SUIPending(action: action, context: context, info: info)
            return
        }
        switch action.string("haptic") {
        case "success": SatchelHaptics.done()
        case "warning": SatchelHaptics.attention()
        case "error": SatchelHaptics.failed()
        case "firm": SatchelHaptics.firm()
        case "tap": SatchelHaptics.tap()
        default: break
        }
        switch action.type {
        case "open":
            open(action, context)
        case "back":
            if let stack = context.stack, !stack.path.isEmpty {
                stack.path.removeLast()
            } else {
                sheet = nil
                cover = nil
            }
        case "root":
            (context.stack ?? stack(tab)).path.removeAll()
        case "dismiss":
            sheet = nil
            cover = nil
        case "tab":
            let index = action.int("index") ?? 0
            if index >= 0, index < max(1, tabs.count) { tab = index }
        case "reload":
            if action.bool("all") { revision += 1 } else { context.screen?.reload() }
        case "call":
            Task { await call(action, context, input) }
        case "prompt":
            var values: [String: String] = [:]
            for field in action.nodes("fields") { values[field.text("id")] = field.text("value") }
            promptValues = values
            prompt = SUIPending(action: action, context: context, info: action)
        case "set":
            if let id = action.filled("id") { context.screen?.values[id] = action.raw["value"] }
        case "url":
            guard let url = url(action.string("url")) else { break }
            if action.bool("external") {
                UIApplication.shared.open(url)
            } else {
                NotificationCenter.default.post(name: .satchelOpenInBrowser, object: url)
                host.minimise()
            }
        case "share":
            var items: [Any] = []
            if let text = action.filled("text") { items.append(text) }
            if let link = action.filled("url"), let url = URL(string: link) { items.append(url) }
            if !items.isEmpty { share = SUIShare(items: items) }
        case "copy":
            UIPasteboard.general.string = action.text("text")
            toast = SUIToast(text: action.filled("toast") ?? "Copied", symbol: "doc.on.doc")
        case "toast":
            toast = SUIToast(text: action.text("text"), symbol: action.text("icon"))
        case "notify":
            notify(title: action.filled("title") ?? appName, body: action.text("body"))
        case "play":
            let tracks = action.nodes("tracks").compactMap { SUITrack($0) }
            guard !tracks.isEmpty else {
                toast = SUIToast(text: "Nothing to play", failed: true)
                break
            }
            SatchelPlayer.shared.play(tracks, at: action.int("index"), shuffled: action.bool("shuffle"), for: self)
            if action.bool("show") { showsPlayer = true }
        case "queue":
            let tracks = action.nodes("tracks").compactMap { SUITrack($0) }
            SatchelPlayer.shared.add(tracks, next: action.bool("next"), for: self)
            if !tracks.isEmpty {
                toast = SUIToast(text: action.bool("next") ? "Playing next" : "Added to queue", symbol: "text.badge.plus")
            }
        case "player":
            let player = SatchelPlayer.shared
            switch action.string("command") {
            case "pause": player.pause()
            case "resume": player.resume()
            case "next": player.next()
            case "previous": player.previous()
            case "stop": player.stop(ownedBy: appId)
            case "show": showsPlayer = true
            default: player.toggle()
            }
        case "many":
            for step in action.nodes("actions") { run(step, in: context, input: input) }
        case "none", "":
            break
        default:
            toast = SUIToast(text: "This app asked for \"\(action.type)\", which Satchel does not know.", failed: true)
        }
    }

    private func open(_ action: SUINode, _ context: SUIContext) {
        guard let path = action.filled("screen") else { return }
        // Asked for from the full player: get it out of the way first.
        if showsPlayer { showsPlayer = false }
        switch action.string("present") {
        case "sheet":
            // One sheet at a time: from inside a sheet, go deeper in it.
            if let showing = sheet, context.stack === showing.stack {
                showing.stack.path.append(SUIRoute(path: path))
            } else {
                sheet = SUISheet(path: path, stack: SUIStack())
            }
        case "cover":
            cover = SUISheet(path: path, stack: SUIStack())
        default:
            (context.stack ?? stack(tab)).path.append(SUIRoute(path: path))
        }
    }

    private func call(_ action: SUINode, _ context: SUIContext, _ input: [String: Any]) async {
        guard let path = action.filled("path"), let url = url(path) else {
            toast = SUIToast(text: "This action has nowhere to send to.", failed: true)
            return
        }
        var body = (action.raw["body"] as? [String: Any]) ?? [:]
        var values = context.screen?.values ?? [:]
        for (key, value) in input { values[key] = value }
        if !values.isEmpty { body["values"] = values }
        var request = URLRequest(url: url)
        request.httpMethod = (action.string("method") ?? "POST").uppercased()
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if request.httpMethod != "GET", JSONSerialization.isValidJSONObject(body) {
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        calls += 1
        defer { calls -= 1 }
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 200
            let answer = (try? JSONSerialization.jsonObject(with: data)).flatMap { SUINode(any: $0) } ?? SUINode([:])
            if code >= 400 || answer.filled("error") != nil {
                SatchelHaptics.failed()
                toast = SUIToast(text: answer.filled("error") ?? "That did not work (error \(code)).", failed: true)
                return
            }
            if let text = answer.filled("toast") { toast = SUIToast(text: text, symbol: answer.text("icon")) }
            if let changed = answer.node("track") { SatchelPlayer.shared.update(changed) }
            var steps = answer.nodes("then")
            if steps.isEmpty, let one = answer.node("then") { steps = [one] }
            if steps.isEmpty, !answer.type.isEmpty { steps = [answer] }
            // Unless told otherwise, the screen shows what is true now.
            if answer.bool("reload", true), !steps.contains(where: { $0.type == "reload" }) {
                context.screen?.reload()
            }
            for step in steps { run(step, in: context) }
        } catch {
            SatchelHaptics.failed()
            toast = SUIToast(text: "The app did not answer.", failed: true)
        }
    }

    /// Tells the app what its player is doing, if it asked to know.
    func report(_ event: String, track: SUITrack, position: Double) {
        guard let path = manifest?.node("player")?.filled("events"), let url = url(path) else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["event": event, "id": track.key, "position": position])
        Task { _ = try? await URLSession.shared.data(for: request) }
    }

    private func notify(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = ["satchelAppId": appId]
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }
}

// MARK: - One screen

@MainActor
final class SUIScreenModel: ObservableObject {
    let path: String
    private weak var session: SatchelNativeSession?
    @Published private(set) var node: SUINode?
    @Published private(set) var failure: SUIError?
    /// What the user has typed or chosen on this screen, by each input's id.
    @Published var values: [String: Any] = [:]
    @Published var query = ""

    init(path: String, session: SatchelNativeSession) {
        self.path = path
        self.session = session
    }

    private var address: String {
        let asked = query.trimmingCharacters(in: .whitespaces)
        guard !asked.isEmpty else { return path }
        let encoded = asked.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        return path + (path.contains("?") ? "&" : "?") + "q=" + encoded
    }

    /// Fetches the screen. `quiet` keeps what is showing if the fetch fails.
    func load(quiet: Bool = false) async {
        guard let session else { return }
        let asked = address
        do {
            let found = try await session.get(asked)
            guard asked == address, !Task.isCancelled else { return }
            node = found
            failure = nil
        } catch is CancellationError {
            return
        } catch let error as URLError where error.code == .cancelled {
            return
        } catch let error as SUIError {
            if node == nil || !quiet { failure = error }
        } catch {
            if node == nil || !quiet { failure = SUIError(message: "The app did not answer.", detail: error.localizedDescription) }
        }
    }

    /// After something changed: show what the app says now, and let go of
    /// what was typed, since it has been sent.
    func reload() {
        Task {
            await load(quiet: true)
            values.removeAll()
        }
    }

    func textBinding(_ node: SUINode) -> Binding<String> {
        let id = node.text("id")
        return Binding(get: { [weak self] in (self?.values[id] as? String) ?? node.text("value") },
                       set: { [weak self] in self?.values[id] = $0 })
    }

    func flagBinding(_ node: SUINode, changed: @escaping () -> Void = {}) -> Binding<Bool> {
        let id = node.text("id")
        return Binding(get: { [weak self] in (self?.values[id] as? Bool) ?? node.bool("value") },
                       set: { [weak self] in
                           self?.values[id] = $0
                           changed()
                       })
    }

    func numberBinding(_ node: SUINode, changed: @escaping () -> Void = {}) -> Binding<Double> {
        let id = node.text("id")
        return Binding(get: { [weak self] in (self?.values[id] as? Double) ?? node.double("value") ?? node.double("min") ?? 0 },
                       set: { [weak self] in
                           self?.values[id] = $0
                           changed()
                       })
    }
}
