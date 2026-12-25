import Foundation

/// The browser's own downloads.
///
/// A download started while a model is browsing for a chat lands in that
/// chat's files, as upstream has it. A download with no chat behind it used to
/// be refused. It now goes to one shared Downloads workspace, which the Linux
/// system and the models can reach like any chat's files, and which the
/// browser's Downloads list shows.
enum SatchelDownloads {
    /// The name the shared Downloads workspace is kept under.
    static let sessionId = "downloads"

    /// The chat a download belongs to, or the shared workspace when there is none.
    static func resolve(_ sessionId: String?) -> String {
        guard let sessionId, !sessionId.isEmpty else { return Self.sessionId }
        return sessionId
    }

    /// Where shared downloads are stored on the device.
    static var folder: URL {
        AIChatViewModel.minisWorkspacePersistentDir(for: sessionId)
    }
}
