import SwiftUI

/// A short notice inside the app: a task that was sent off to work in the
/// background has finished. It slides down from the top of whatever screen is
/// showing, and a tap opens the chat that holds the result.
@MainActor
final class SatchelNotice: ObservableObject {
    static let shared = SatchelNotice()

    struct Item: Identifiable, Equatable {
        let id = UUID()
        let title: String
        let detail: String
        let footnote: String
        let sessionId: String
        let failed: Bool
        /// The model has stopped and is waiting for the user.
        let waiting: Bool
        /// Set when the notice is about an app, not a chat.
        var appId: String? = nil
    }

    @Published private(set) var current: Item?

    func show(title: String, detail: String, footnote: String = "", sessionId: String,
              failed: Bool = false, waiting: Bool = false, appId: String? = nil) {
        let item = Item(title: title, detail: detail, footnote: footnote, sessionId: sessionId,
                        failed: failed, waiting: waiting, appId: appId)
        current = item
        if waiting { SatchelHaptics.attention() } else if failed { SatchelHaptics.failed() } else { SatchelHaptics.done() }
        // A question stays up longer: the work is stuck until it is answered.
        let seconds: UInt64 = waiting ? 15 : 8
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
            if self?.current?.id == item.id { self?.current = nil }
        }
    }

    func dismiss() { current = nil }
}

/// Where the notice is drawn: over the whole app, at the top.
struct SatchelNoticeHost: View {
    /// The chat on screen. A notice about that chat is not needed.
    let openChatIds: [String]
    @ObservedObject private var notice = SatchelNotice.shared

    var body: some View {
        VStack {
            if let item = notice.current, !openChatIds.contains(item.sessionId) {
                Button {
                    notice.dismiss()
                    if let appId = item.appId {
                        NotificationCenter.default.post(name: .satchelOpenApp, object: appId)
                    } else {
                        NotificationCenter.default.post(name: .satchelOpenChat, object: item.sessionId)
                    }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: item.waiting ? "questionmark.bubble"
                              : (item.failed ? "exclamationmark.triangle" : "checkmark.circle"))
                            .font(.system(size: 20))
                            .foregroundStyle(item.waiting || item.failed ? Color.orange : Color.green)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: item.title)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Color(UIColor.label))
                            Text(verbatim: item.detail)
                                .font(.system(size: 13))
                                .foregroundStyle(Color(UIColor.label))
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            if !item.footnote.isEmpty {
                                Text(verbatim: item.footnote)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                        Text("Open")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.regularMaterial))
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(Color(UIColor.separator), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
                    .padding(.horizontal, 10)
                    .padding(.top, 6)
                }
                .buttonStyle(.plain)
                .transition(.move(edge: .top).combined(with: .opacity))
                .gesture(DragGesture(minimumDistance: 10).onEnded { value in
                    if value.translation.height < -10 { notice.dismiss() }
                })
            }
            Spacer(minLength: 0)
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: notice.current)
    }
}
