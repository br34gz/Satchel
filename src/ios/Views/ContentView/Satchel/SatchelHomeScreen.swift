import Network
import SwiftUI
import UIKit

// An icon for a Satchel app on the phone's Home Screen. iOS has no way for
// an app to place one itself, so Satchel hands the system a small profile
// holding one Home Screen bookmark (name, icon, and a link back into
// Satchel); the user installs it in Settings.

@MainActor
enum SatchelHomeScreen {
    /// Satchel's own link scheme: satchel://app/<id> starts and shows an app.
    static let scheme = "satchel"

    /// Takes a satchel:// link. False if the link is not one of ours.
    static func handle(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == scheme else { return false }
        if url.host?.lowercased() == "app" {
            let id = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if !id.isEmpty {
                SatchelAppStore.shared.pendingStart = true
                NotificationCenter.default.post(name: .satchelOpenApp, object: id)
            }
        }
        return true
    }

    /// The app's icon as the Home Screen wants it: a square picture, which
    /// iOS rounds itself.
    static func icon(for app: SatchelApp) -> Data {
        let side: CGFloat = 180
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
        return renderer.pngData { context in
            let whole = CGRect(x: 0, y: 0, width: side, height: side)
            if let image = SatchelAppIconCache.image(for: app), image.size.width > 0, image.size.height > 0 {
                UIColor.black.setFill()
                context.fill(whole)
                let scale = max(side / image.size.width, side / image.size.height)
                let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
                image.draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2,
                                      width: size.width, height: size.height))
                return
            }
            let tint = UIColor(app.tint)
            let text: String
            var attributes: [NSAttributedString.Key: Any]
            if let emoji = app.emoji {
                UIColor.white.setFill()
                context.fill(whole)
                tint.withAlphaComponent(0.22).setFill()
                context.fill(whole)
                text = emoji
                attributes = [.font: UIFont.systemFont(ofSize: side * 0.5)]
            } else {
                tint.setFill()
                context.fill(whole)
                text = app.letter.isEmpty ? "A" : app.letter
                attributes = [.font: UIFont.systemFont(ofSize: side * 0.44, weight: .bold),
                              .foregroundColor: UIColor.white]
            }
            let drawn = NSAttributedString(string: text, attributes: attributes)
            let size = drawn.size()
            drawn.draw(at: CGPoint(x: (side - size.width) / 2, y: (side - size.height) / 2))
        }
    }

    /// The profile: one Home Screen bookmark that opens the app in Satchel.
    static func profile(for app: SatchelApp) -> Data? {
        let base = (Bundle.main.bundleIdentifier ?? "satchel") + ".homescreen." + app.id
        let clip: [String: Any] = [
            "PayloadType": "com.apple.webClip.managed",
            "PayloadVersion": 1,
            "PayloadIdentifier": base + ".icon",
            "PayloadUUID": UUID().uuidString,
            "PayloadDisplayName": app.name,
            "Label": app.name,
            "URL": scheme + "://app/" + app.id,
            "Icon": icon(for: app),
            "IsRemovable": true,
            "Precomposed": true,
            "FullScreen": true,
            "IgnoreManifestScope": true,
        ]
        let whole: [String: Any] = [
            "PayloadType": "Configuration",
            "PayloadVersion": 1,
            "PayloadIdentifier": base,
            "PayloadUUID": UUID().uuidString,
            "PayloadDisplayName": app.name + " (Satchel)",
            "PayloadDescription": "Adds " + app.name + " to the Home Screen. It opens in Satchel.",
            "PayloadContent": [clip],
        ]
        return try? PropertyListSerialization.data(fromPropertyList: whole, format: .xml, options: 0)
    }

    private static var server: SatchelProfileServer?

    /// Hands the profile to the system. Only Safari can receive one, and
    /// only over a web address, so Satchel serves it to Safari itself for a
    /// couple of minutes.
    static func add(_ app: SatchelApp) {
        guard let profile = profile(for: app) else { return }
        server?.stop()
        let serving = SatchelProfileServer(profile: profile)
        server = serving
        serving.start { port in
            guard let port,
                  let url = URL(string: "http://127.0.0.1:\(port)/" + app.id + ".mobileconfig") else {
                SatchelHaptics.failed()
                return
            }
            UIApplication.shared.open(url)
        }
    }
}

/// Answers every request on a local port with one profile.
final class SatchelProfileServer {
    private let profile: Data
    private var listener: NWListener?
    private var holding = UIBackgroundTaskIdentifier.invalid
    private var told = false

    init(profile: Data) {
        self.profile = profile
    }

    func start(_ ready: @escaping @MainActor (UInt16?) -> Void) {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        guard let listener = try? NWListener(using: parameters) else {
            Task { @MainActor in ready(nil) }
            return
        }
        self.listener = listener
        listener.stateUpdateHandler = { [weak listener] state in
            switch state {
            case .ready:
                guard !self.told else { return }
                self.told = true
                let port = listener?.port?.rawValue
                Task { @MainActor in ready(port) }
            case .failed, .cancelled:
                guard !self.told else { return }
                self.told = true
                Task { @MainActor in ready(nil) }
            default:
                break
            }
        }
        let profile = self.profile
        listener.newConnectionHandler = { connection in
            connection.start(queue: .main)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { _, _, _, _ in
                var answer = Data(("HTTP/1.1 200 OK\r\n"
                    + "Content-Type: application/x-apple-aspen-config\r\n"
                    + "Content-Length: \(profile.count)\r\n"
                    + "Cache-Control: no-store\r\n"
                    + "Connection: close\r\n\r\n").utf8)
                answer.append(profile)
                connection.send(content: answer, completion: .contentProcessed { _ in
                    connection.cancel()
                })
            }
        }
        listener.start(queue: .main)
        // Safari asks while Satchel is behind it: stay awake for that.
        Task { @MainActor in
            self.holding = UIApplication.shared.beginBackgroundTask { [weak self] in self?.stop() }
            try? await Task.sleep(nanoseconds: 120_000_000_000)
            self.stop()
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        let held = holding
        holding = .invalid
        if held != .invalid {
            Task { @MainActor in UIApplication.shared.endBackgroundTask(held) }
        }
    }
}
