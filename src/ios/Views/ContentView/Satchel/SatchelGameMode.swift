import SwiftUI
import UIKit
import WebKit

// Full-screen apps (games and the like): no bars, no exit swipes, an
// optional held orientation, a three-finger tap for the menu, and a small
// bridge so a page can ask for haptics.

// MARK: - Orientation

/// Holds the whole app to one orientation while an app that asks for it
/// is on screen. Read by AppDelegate.
enum SatchelOrientation {
    /// What is allowed right now; nil means whatever the device normally allows.
    static var lock: UIInterfaceOrientationMask?

    static func mask(named name: String) -> UIInterfaceOrientationMask? {
        switch name {
        case "landscape": return .landscape
        case "portrait": return .portrait
        default: return nil
        }
    }

    static func hold(_ mask: UIInterfaceOrientationMask?) {
        guard lock != mask else { return }
        lock = mask
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows {
                var controller = window.rootViewController
                while let current = controller {
                    current.setNeedsUpdateOfSupportedInterfaceOrientations()
                    controller = current.presentedViewController
                }
            }
            if let mask {
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
            } else if UIDevice.current.userInterfaceIdiom == .phone {
                // Let go: turn back to how the phone is being held.
                let back: UIInterfaceOrientationMask
                switch UIDevice.current.orientation {
                case .landscapeLeft: back = .landscapeRight
                case .landscapeRight: back = .landscapeLeft
                default: back = .portrait
                }
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: back)) { _ in }
            }
        }
    }
}

// MARK: - What a page can ask for

extension Notification.Name {
    /// A page asked for its app's menu. The object is the app's id.
    static let satchelAppMenu = Notification.Name("satchelAppMenu")
}

/// `window.satchel` in an app's page: `satchel.haptic(kind)` and
/// `satchel.menu()`.
final class SatchelAppBridge: NSObject, WKScriptMessageHandler {
    private let appId: String
    private var lastHaptic = Date.distantPast

    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let medium = UIImpactFeedbackGenerator(style: .medium)
    private static let heavy = UIImpactFeedbackGenerator(style: .heavy)
    private static let soft = UIImpactFeedbackGenerator(style: .soft)
    private static let rigid = UIImpactFeedbackGenerator(style: .rigid)
    private static let notice = UINotificationFeedbackGenerator()
    private static let selection = UISelectionFeedbackGenerator()

    private init(appId: String) {
        self.appId = appId
        super.init()
    }

    static func prepare(_ configuration: WKWebViewConfiguration, appId: String) {
        let controller = configuration.userContentController
        controller.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart,
                                              forMainFrameOnly: true))
        controller.add(SatchelAppBridge(appId: appId), name: "satchel")
    }

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let what = body["do"] as? String else { return }
        switch what {
        case "haptic":
            // A page cannot buzz the phone more than about sixty times a second.
            let now = Date()
            guard now.timeIntervalSince(lastHaptic) > 0.015 else { return }
            lastHaptic = now
            let strength = CGFloat(min(max(body["strength"] as? Double ?? 1, 0.05), 1))
            switch (body["kind"] as? String ?? "light").lowercased() {
            case "medium": Self.medium.impactOccurred(intensity: strength)
            case "heavy": Self.heavy.impactOccurred(intensity: strength)
            case "soft": Self.soft.impactOccurred(intensity: strength)
            case "rigid": Self.rigid.impactOccurred(intensity: strength)
            case "success": Self.notice.notificationOccurred(.success)
            case "warning": Self.notice.notificationOccurred(.warning)
            case "error": Self.notice.notificationOccurred(.error)
            case "tick": Self.selection.selectionChanged()
            default: Self.light.impactOccurred(intensity: strength)
            }
        case "menu":
            NotificationCenter.default.post(name: .satchelAppMenu, object: appId)
        default:
            break
        }
    }

    private static let script = #"""
    (function () {
      if (window.satchel) { return; }
      function send(m) {
        try { window.webkit.messageHandlers.satchel.postMessage(m); } catch (e) {}
      }
      window.satchel = {
        isSatchel: true,
        haptic: function (kind, strength) {
          send({ do: 'haptic', kind: String(kind || 'light'), strength: Number(strength === undefined ? 1 : strength) });
        },
        menu: function () { send({ do: 'menu' }); }
      };
    })();
    """#
}

// MARK: - Three-finger tap

/// Calls `action` when the screen is tapped with three fingers at once,
/// whatever is under them (a web page included). Touches still reach the app.
struct SatchelThreeFingerTap: UIViewRepresentable {
    let action: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> Watcher {
        let view = Watcher()
        view.isUserInteractionEnabled = false
        view.coordinator = context.coordinator
        context.coordinator.action = action
        return view
    }

    func updateUIView(_ view: Watcher, context: Context) {
        context.coordinator.action = action
    }

    static func dismantleUIView(_ view: Watcher, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class Watcher: UIView {
        weak var coordinator: Coordinator?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            coordinator?.attach(to: window)
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var action: () -> Void = {}
        private var recognizer: UITapGestureRecognizer?

        func attach(to window: UIWindow?) {
            detach()
            guard let window else { return }
            let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
            tap.numberOfTouchesRequired = 3
            tap.cancelsTouchesInView = false
            tap.delaysTouchesBegan = false
            tap.delaysTouchesEnded = false
            tap.delegate = self
            window.addGestureRecognizer(tap)
            recognizer = tap
        }

        func detach() {
            if let recognizer { recognizer.view?.removeGestureRecognizer(recognizer) }
            recognizer = nil
        }

        @objc private func tapped() { action() }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }
    }
}

// MARK: - Smoother pages

/// Asks WebKit not to hold a page's drawing to 60 frames a second, so a
/// game can use a 120 Hz screen. This is not a public setting: it is looked
/// up by name and skipped if WebKit no longer has it.
enum SatchelSmoothPages {
    static func prepare(_ configuration: WKWebViewConfiguration) {
        let preferences = configuration.preferences
        let list = NSSelectorFromString("_features")
        let set = NSSelectorFromString("_setEnabled:forFeature:")
        guard let type = (WKPreferences.self as AnyObject) as? NSObjectProtocol,
              type.responds(to: list), preferences.responds(to: set),
              let features = type.perform(list)?.takeUnretainedValue() as? [NSObject] else { return }
        for feature in features {
            guard feature.responds(to: NSSelectorFromString("key")),
                  (feature.value(forKey: "key") as? String) == "PreferPageRenderingUpdatesNear60FPSEnabled" else { continue }
            typealias Setter = @convention(c) (AnyObject, Selector, Bool, AnyObject) -> Void
            let setter = unsafeBitCast(preferences.method(for: set), to: Setter.self)
            setter(preferences, set, false, feature)
        }
    }
}

// MARK: - The hint

/// Says once, briefly, how to reach the menu when nothing on screen shows it.
struct SatchelMenuHint: View {
    var body: some View {
        Text("Tap with three fingers for the menu")
            .font(.footnote.weight(.medium))
            .foregroundStyle(Color.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Capsule().fill(Color.black.opacity(0.72)))
            .allowsHitTesting(false)
    }
}
