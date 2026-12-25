import SwiftUI

/// Incognito chats: a chat that is thrown away when you leave it.
///
/// It never appears in the chat list, the model gets no memory tools while in
/// it, and it is deleted when another chat is opened or started. One that was
/// open when the app was closed is deleted the next time the app starts.
///
/// What it does not do: the provider still receives the messages, exactly as
/// for any chat. Incognito is about what is kept on this phone.
enum SatchelIncognito {
    private static let key = "satchel.incognitoChats"

    /// Draft ids and the real ids they became.
    static var ids: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
    }

    static func mark(_ id: String) {
        var all = ids
        all.insert(id)
        UserDefaults.standard.set(Array(all), forKey: key)
    }

    static func forget(_ gone: Set<String>) {
        UserDefaults.standard.set(Array(ids.subtracting(gone)), forKey: key)
    }

    static func contains(_ id: String?) -> Bool {
        guard let id else { return false }
        return ids.contains(id)
    }
}

extension ContentView {
    /// Deletes every incognito chat except the one on screen.
    func satchelDiscardIncognitoChats(keeping current: String?) {
        let marked = SatchelIncognito.ids
        guard !marked.isEmpty else { return }
        var keep = Set<String>()
        if let current, marked.contains(current) {
            keep.insert(current)
            if let real = newSessionRealId { keep.insert(real) }
        }
        let gone = marked.subtracting(keep)
        guard !gone.isEmpty else { return }
        // After the switch has settled, so deleting never moves the selection.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            for session in sessions where gone.contains(session.id) {
                deleteSession(session)
            }
            SatchelIncognito.forget(gone)
        }
    }
}
