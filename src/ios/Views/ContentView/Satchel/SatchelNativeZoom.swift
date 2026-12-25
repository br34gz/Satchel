import SwiftUI

/// Where each app's icon sits on screen, so an app can grow out of it.
struct SatchelIconFrames: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// A native app on screen, with Satchel's own opening and closing animation.
///
/// The system's zoom works for web apps but drew nothing for native ones while
/// it ran: the icon vanished, time passed, and the app appeared or was gone.
/// Here the cover itself arrives at once with a clear background, and the app
/// inside it grows out of its icon and shrinks back into it. Pulling down from
/// the top of the app minimises it.
struct SatchelNativeZoomHost: View {
    let appId: String
    /// The icon's place on screen, when known.
    let from: CGRect?
    /// Called once the app has shrunk away: take the cover down.
    let onGone: () -> Void

    @ObservedObject private var store = SatchelAppStore.shared
    @State private var shown = false

    /// A full-screen app keeps every swipe for itself.
    private var fullScreen: Bool {
        store.app(appId).map { store.isFullScreen($0) } ?? false
    }
    @State private var pull: CGFloat = 0
    @State private var closing = false

    private static let spring = Animation.spring(response: 0.36, dampingFraction: 0.88)

    var body: some View {
        GeometryReader { geo in
            let full = geo.frame(in: .global)
            // An app held sideways cannot shrink back to where its icon was
            // when the screen was upright: the middle will do.
            let from = SatchelOrientation.lock == nil ? self.from : nil
            let icon = from ?? CGRect(x: full.midX - 30, y: full.midY - 30, width: 60, height: 60)
            let anchor = UnitPoint(x: full.width > 0 ? (icon.midX - full.minX) / full.width : 0.5,
                                   y: full.height > 0 ? (icon.midY - full.minY) / full.height : 0.5)
            let pulled = min(max(pull, 0), 500)
            SatchelAppScreen(appId: appId, onClose: close)
                .background(Color(UIColor.systemBackground).ignoresSafeArea())
                // Rounded while it moves. The shape reaches the screen's edges
                // so the app's bars under the status bar and home indicator
                // are kept, while the app itself still lays out inside the
                // safe area (a plain clip would cut the bars off there).
                .mask {
                    RoundedRectangle(cornerRadius: shown && pulled == 0 ? 0 : 32, style: .continuous)
                        .ignoresSafeArea()
                }
                // While being pulled down it shrinks a little and follows the finger.
                .scaleEffect(1 - pulled / 1400, anchor: .top)
                .offset(y: pulled * 0.6)
                // Opening and closing: out of the icon and back into it.
                .scaleEffect(shown ? 1 : 0.12, anchor: anchor)
                .opacity(shown ? 1 : 0)
                .simultaneousGesture(
                    DragGesture(minimumDistance: 12, coordinateSpace: .global)
                        .onChanged { value in
                            // Only a pull that starts in the top of the app.
                            guard !fullScreen,
                                  value.startLocation.y < full.minY + 70,
                                  value.translation.height > abs(value.translation.width) else { return }
                            pull = value.translation.height
                        }
                        .onEnded { value in
                            guard pull > 0 else { return }
                            if pull > 110 || value.predictedEndTranslation.height > 320 {
                                close()
                            } else {
                                withAnimation(Self.spring) { pull = 0 }
                            }
                        })
        }
        .satchelClearCover()
        .onAppear {
            withAnimation(Self.spring) { shown = true }
        }
    }

    private func close() {
        guard !closing else { return }
        closing = true
        SatchelHaptics.tap()
        withAnimation(Self.spring) {
            shown = false
            pull = 0
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.34) { onGone() }
    }
}

private extension View {
    /// A full-screen cover that shows what is behind it.
    @ViewBuilder
    func satchelClearCover() -> some View {
        if #available(iOS 16.4, *) {
            self.presentationBackground(.clear)
        } else {
            self
        }
    }
}
