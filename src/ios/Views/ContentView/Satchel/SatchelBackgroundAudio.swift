import SwiftUI
import WebKit
import AVFoundation

/// Keeps music or a video's sound playing in the user's browser after they
/// leave the app.
///
/// The app already has the audio background mode. What stops playback is the
/// page being told it is hidden (sites pause themselves) and the system
/// pausing a video as the app leaves the screen. So: pages are not told they
/// are hidden, and whatever was playing as the app left is started again.
@MainActor
final class SatchelBackgroundAudio {
    static let shared = SatchelBackgroundAudio()
    static let key = "satchel.browser.backgroundAudio"

    var isOn: Bool { UserDefaults.standard.object(forKey: Self.key) as? Bool ?? true }

    private let prepared = NSHashTable<WKUserContentController>.weakObjects()
    private let webViews = NSHashTable<WKWebView>.weakObjects()
    private var observers: [NSObjectProtocol] = []

    private init() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                                            object: nil, queue: .main) { _ in
            Task { @MainActor in SatchelBackgroundAudio.shared.left() }
        })
        observers.append(center.addObserver(forName: UIApplication.willEnterForegroundNotification,
                                            object: nil, queue: .main) { _ in
            Task { @MainActor in SatchelBackgroundAudio.shared.run("window.__satchelMedia&&window.__satchelMedia.back()") }
        })
    }

    /// Called for each page shown in the user's browser.
    func prepare(_ webView: WKWebView) {
        webViews.add(webView)
        let controller = webView.configuration.userContentController
        guard isOn, !prepared.contains(controller) else { return }
        prepared.add(controller)
        controller.addUserScript(WKUserScript(source: Self.script, injectionTime: .atDocumentStart,
                                              forMainFrameOnly: false))
        // Pages already loaded get it now; new ones get it as they load.
        webView.evaluateJavaScript(Self.script, completionHandler: nil)
    }

    private func left() {
        guard isOn else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
        // The system's pause lands a moment after the app leaves, so the
        // nudge is repeated.
        for delay in [0.0, 0.5, 1.2, 2.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                SatchelBackgroundAudio.shared.run("window.__satchelMedia&&window.__satchelMedia.leave()")
            }
        }
    }

    private func run(_ source: String) {
        guard isOn else { return }
        for webView in webViews.allObjects {
            webView.evaluateJavaScript(source, completionHandler: nil)
        }
    }

    private static let script = #"""
    (function () {
      if (window.__satchelMedia) { return; }
      var s = window.__satchelMedia = { away: false, at: 0, last: null };
      var real = Object.getOwnPropertyDescriptor(Document.prototype, 'visibilityState');
      function reallyHidden() {
        try { return real && real.get.call(document) === 'hidden'; } catch (e) { return false; }
      }
      // Pages are not told they went out of sight, so they do not pause themselves.
      try {
        Object.defineProperty(document, 'hidden', { configurable: true, get: function () { return false; } });
        Object.defineProperty(document, 'visibilityState', { configurable: true, get: function () { return 'visible'; } });
      } catch (e) {}
      document.addEventListener('visibilitychange', function (e) {
        if (reallyHidden()) { s.away = true; s.at = Date.now(); } else { s.away = false; }
        e.stopImmediatePropagation();
      }, true);
      document.addEventListener('playing', function (e) { s.last = e.target; }, true);
      // A pause in the first seconds after leaving is the system's, not the user's.
      document.addEventListener('pause', function (e) {
        var m = e.target;
        if (s.away && m === s.last && !m.ended && Date.now() - s.at < 5000) {
          setTimeout(function () { try { var p = m.play(); if (p && p.catch) { p.catch(function () {}); } } catch (x) {} }, 150);
        }
      }, true);
      s.leave = function () {
        if (!s.away) { s.away = true; s.at = Date.now(); }
        var m = s.last;
        if (m && m.paused && !m.ended && Date.now() - s.at < 5000) {
          try { var p = m.play(); if (p && p.catch) { p.catch(function () {}); } } catch (x) {}
        }
      };
      s.back = function () { s.away = false; };
    })();
    """#
}
