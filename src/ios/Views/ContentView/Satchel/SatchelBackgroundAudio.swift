import SwiftUI
import WebKit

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

    // One thing plays at a time. A page that starts playing sound says so,
    // and whatever is playing on the other side (the browser, or the apps)
    // is paused and stays paused.
    static let playingName = "satchelPlaying"
    private let appPages = NSHashTable<WKWebView>.weakObjects()
    private let listening = NSHashTable<WKUserContentController>.weakObjects()
    private let listener = SatchelMediaListener()

    /// Pages now playing sound, for showing where sound is coming from.
    private let sounding = NSHashTable<WKWebView>.weakObjects()
    private var soundCheck: Task<Void, Never>?

    func started(in webView: WKWebView) {
        let fromApp = appPages.contains(webView)
        SatchelPlayer.shared.pauseForOther()
        for other in webViews.allObjects where other !== webView && appPages.contains(other) != fromApp {
            hush(other)
        }
        sounding.add(webView)
        publishSound()
        watchSound()
    }

    /// A page says something stopped. The page itself is asked what is true,
    /// since one of several players stopping is not silence.
    func stopped(in webView: WKWebView) {
        guard sounding.contains(webView) else { return }
        check(webView)
    }

    /// Pause whatever is playing in the browser, or in the apps.
    func quiet(apps: Bool) {
        for webView in sounding.allObjects where appPages.contains(webView) == apps {
            hush(webView)
        }
        publishSound()
    }

    /// Pause one app's page.
    func quiet(_ webView: WKWebView) {
        hush(webView)
        publishSound()
    }

    private func hush(_ webView: WKWebView) {
        webView.evaluateJavaScript(Self.hushScript, completionHandler: nil)
        webView.pauseAllMediaPlayback(completionHandler: nil)
        sounding.remove(webView)
    }

    private func check(_ webView: WKWebView) {
        webView.requestMediaPlaybackState { [weak self, weak webView] state in
            Task { @MainActor in
                guard let self, let webView, state != .playing, self.sounding.contains(webView) else { return }
                self.sounding.remove(webView)
                self.publishSound()
            }
        }
    }

    /// Pages go away, crash and navigate without saying so, so while
    /// anything is marked as playing it is checked every few seconds.
    private func watchSound() {
        guard soundCheck == nil else { return }
        soundCheck = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                guard let self else { return }
                let pages = self.sounding.allObjects
                if pages.isEmpty {
                    self.publishSound()
                    self.soundCheck = nil
                    return
                }
                for page in pages { self.check(page) }
                self.publishSound()
            }
        }
    }

    /// The native player started or stopped.
    func refreshSound() { publishSound() }

    private func publishSound() {
        let pages = sounding.allObjects
        let browser = pages.contains { !appPages.contains($0) }
        var apps = Set(pages.filter { appPages.contains($0) }.compactMap { SatchelAppStore.shared.appId(showing: $0) })
        if let native = SatchelPlayer.shared.soundingAppId { apps.insert(native) }
        let sound = SatchelSound.shared
        if sound.browser != browser { sound.browser = browser }
        if sound.apps != apps { sound.apps = apps }
    }

    private static let hushScript = #"""
    (function () {
      if (window.__satchelMedia) { window.__satchelMedia.last = null; }
      var all = document.querySelectorAll('video, audio');
      for (var i = 0; i < all.length; i++) { try { all[i].pause(); } catch (e) {} }
    })();
    """#

    private static let playingScript = #"""
    (function () {
      if (/^accounts[.](google|youtube)[.]/.test(location.hostname)) { return; }
      if (window.__satchelPlaying) { return; }
      window.__satchelPlaying = true;
      function post(n) {
        try { window.webkit.messageHandlers.satchelPlaying.postMessage(n); } catch (x) {}
      }
      function tell(e) {
        var m = e.target;
        if (!m || !m.tagName) { return; }
        post(m.paused || m.ended || m.muted || m.volume === 0 ? 0 : 1);
      }
      document.addEventListener('playing', tell, true);
      document.addEventListener('volumechange', tell, true);
      document.addEventListener('pause', tell, true);
      document.addEventListener('ended', tell, true);
      document.addEventListener('emptied', function () { post(0); }, true);
      window.addEventListener('pagehide', function () { post(0); }, true);
    })();
    """#

    /// Called for each page shown in the user's browser, and each app's page.
    func prepare(_ webView: WKWebView, isApp: Bool = false) {
        webViews.add(webView)
        if isApp { appPages.add(webView) }
        let controller = webView.configuration.userContentController
        if !listening.contains(controller) {
            listening.add(controller)
            controller.add(listener, name: Self.playingName)
            controller.addUserScript(WKUserScript(source: Self.playingScript, injectionTime: .atDocumentStart,
                                                  forMainFrameOnly: false))
            webView.evaluateJavaScript(Self.playingScript, completionHandler: nil)
        }
        guard isOn, !prepared.contains(controller) else { return }
        prepared.add(controller)
        controller.addUserScript(WKUserScript(source: Self.script, injectionTime: .atDocumentStart,
                                              forMainFrameOnly: false))
        // Pages already loaded get it now; new ones get it as they load.
        webView.evaluateJavaScript(Self.script, completionHandler: nil)
    }

    private func left() {
        guard isOn else { return }
        // The audio session is left to the page's own player. Taking it here
        // would cut off music from another app every time this one is left.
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
      if (/^accounts[.](google|youtube)[.]/.test(location.hostname)) { return; }
      if (window.__satchelMedia) { return; }
      var s = window.__satchelMedia = { away: false, at: 0, last: null, stopped: null, stoppedAt: 0 };
      // Paused by the user: a pause while the app was in front, more than a
      // moment before it left. That is never started again.
      function userStopped(m) { return s.stopped === m && s.at - s.stoppedAt > 800; }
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
      document.addEventListener('playing', function (e) {
        s.last = e.target;
        if (s.stopped === e.target) { s.stopped = null; }
      }, true);
      // A pause in the first seconds after leaving is the system's, not the user's.
      document.addEventListener('pause', function (e) {
        var m = e.target;
        if (!s.away) { s.stopped = m; s.stoppedAt = Date.now(); return; }
        if (s.away && m === s.last && !m.ended && Date.now() - s.at < 5000) {
          setTimeout(function () { try { var p = m.play(); if (p && p.catch) { p.catch(function () {}); } } catch (x) {} }, 150);
        }
      }, true);
      s.leave = function () {
        if (!s.away) { s.away = true; s.at = Date.now(); }
        var m = s.last;
        if (m && m.paused && !m.ended && !userStopped(m) && Date.now() - s.at < 5000) {
          try { var p = m.play(); if (p && p.catch) { p.catch(function () {}); } } catch (x) {}
        }
      };
      s.back = function () { s.away = false; };
    })();
    """#
}

/// Hears a page say it has started playing sound.
@MainActor
final class SatchelMediaListener: NSObject, WKScriptMessageHandler {
    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        guard message.name == SatchelBackgroundAudio.playingName, let webView = message.webView else { return }
        if (message.body as? Int) == 0 {
            SatchelBackgroundAudio.shared.stopped(in: webView)
        } else {
            SatchelBackgroundAudio.shared.started(in: webView)
        }
    }
}

/// Where sound is coming from right now.
@MainActor
final class SatchelSound: ObservableObject {
    static let shared = SatchelSound()
    /// A page in the browser is playing sound.
    @Published var browser = false
    /// The apps whose pages are playing sound.
    @Published var apps: Set<String> = []
    private init() {}
}

/// Small moving bars: sound is playing here.
struct SatchelSoundBars: View {
    var height: CGFloat = 14

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.1)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 2) {
                ForEach(0..<4, id: \.self) { i in
                    let wave = (sin(t * 5.5 + Double(i) * 1.7) + 1) / 2
                    Capsule()
                        .fill(Color.accentColor)
                        .frame(width: 2.5, height: height * (0.3 + 0.7 * CGFloat(wave)))
                }
            }
            .frame(height: height)
        }
        .accessibilityHidden(true)
    }
}

/// Stops a page zooming in when a text box is tapped.
///
/// iOS zooms the page whenever a field with small text takes the keyboard,
/// and leaves it zoomed, so a phone layout ends up wider than the screen.
/// While a field has the keyboard the page is told not to scale past 1; the
/// page's own setting is put back afterwards, so pinch to zoom still works.
@MainActor
enum SatchelSteadyZoom {
    private static let prepared = NSHashTable<WKUserContentController>.weakObjects()

    /// `always` holds the page at its own width the whole time, for an
    /// app's page, which is made for this screen and never needs zooming.
    /// Otherwise the hold is only while a field is being typed in, so a web
    /// page can still be pinched larger.
    static func prepare(_ webView: WKWebView, always: Bool = false) {
        let controller = webView.configuration.userContentController
        guard !prepared.contains(controller) else { return }
        prepared.add(controller)
        let source = (always ? "window.__satchelZoomAlways = true;\n" : "") + script
        controller.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentEnd,
                                              forMainFrameOnly: true))
        webView.evaluateJavaScript(source, completionHandler: nil)
    }

    private static let script = #"""
    (function () {
      if (/^accounts[.](google|youtube)[.]/.test(location.hostname)) { return; }
      if (window.__satchelSteadyZoom) { return; }
      window.__satchelSteadyZoom = true;
      var meta = null, original = null, timer = null, watched = null;
      function isField(t) {
        if (!t || !t.tagName) { return false; }
        var tag = t.tagName;
        return tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT' || t.isContentEditable === true;
      }
      function lock() {
        if (timer) { clearTimeout(timer); timer = null; }
        if (original !== null) { return; }
        meta = document.querySelector('meta[name="viewport"]');
        if (!meta) {
          meta = document.createElement('meta');
          meta.name = 'viewport';
          meta.content = 'width=device-width, initial-scale=1';
          (document.head || document.documentElement).appendChild(meta);
        }
        original = meta.content;
        watched = meta;
        var kept = original.replace(/,?\s*maximum-scale\s*=\s*[\d.]+/i, '').replace(/,?\s*user-scalable\s*=\s*\w+/i, '');
        meta.content = kept + ', maximum-scale=1';
      }
      function unlock() {
        if (window.__satchelZoomAlways) { return; }
        if (timer) { clearTimeout(timer); }
        timer = setTimeout(function () {
          timer = null;
          if (isField(document.activeElement)) { return; }
          if (meta && original !== null) { meta.content = original; }
          original = null;
        }, 400);
      }
      // The tap comes before the keyboard, which is when the zoom is decided.
      document.addEventListener('touchstart', function (e) { if (isField(e.target)) { lock(); } }, true);
      document.addEventListener('focusin', function (e) { if (isField(e.target)) { lock(); } }, true);
      document.addEventListener('focusout', unlock, true);
      if (window.__satchelZoomAlways) {
        lock();
        // A page that swaps its own viewport tag is held again.
        setInterval(function () {
          var now = document.querySelector('meta[name="viewport"]');
          if (!now || now !== watched || now.content.indexOf('maximum-scale=1') < 0) { original = null; lock(); }
        }, 1500);
      }
    })();
    """#
}
