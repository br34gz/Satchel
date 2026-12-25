//
//  SatchelArtifactsView.swift
//  Satchel
//
//  The Artifacts library: every page, document, image and script the agent
//  has written into a chat's workspace, in one place, newest first.
//
//  Found by scanning the per-chat folders on disk
//  (AIChatViewModel.minisPersistentBase/<chat id>/<area>/...), not by parsing
//  messages, so anything the agent saved shows up even when the chat never
//  linked to it.
//

import SwiftUI
import QuickLookThumbnailing

struct SatchelArtifact: Identifiable, Hashable {
    enum Kind: String, CaseIterable, Identifiable {
        case page, file, image, code
        var id: String { rawValue }

        var title: String {
            switch self {
            case .page: return "Pages"
            case .file: return "Files"
            case .image: return "Images"
            case .code: return "Code"
            }
        }

        var symbol: String {
            switch self {
            case .page: return "doc.richtext"
            case .file: return "doc.text"
            case .image: return "photo"
            case .code: return "chevron.left.forwardslash.chevron.right"
            }
        }

        static func kind(forExtension ext: String) -> Kind? {
            switch ext.lowercased() {
            case "html", "htm": return .page
            case "pdf", "md", "csv", "txt", "json", "docx", "xlsx", "pptx": return .file
            case "png", "jpg", "jpeg", "gif", "webp", "svg", "heic": return .image
            case "py", "js", "ts", "sh", "swift", "css", "sql", "rb", "go", "rs", "c", "cpp", "java": return .code
            default: return nil
            }
        }
    }

    let url: URL
    let name: String
    let kind: Kind
    let modified: Date
    let sessionId: String
    var sessionTitle: String
    /// A page's own <title>, when it has one.
    var pageTitle: String? = nil

    var id: String { url.path }

    /// File names that say nothing about what the file is.
    private static let genericStems: Set<String> = [
        "index", "main", "app", "page", "output", "out", "result", "untitled", "file", "document",
        "script", "style", "styles", "readme", "test", "demo", "report", "data", "image", "new",
    ]

    /// What to call this artifact. A page goes by its own title. A file with
    /// a name like index.html or main.py goes by the chat it came from. Any
    /// other file keeps its name, which already says what it is.
    var displayTitle: String {
        if let pageTitle, !pageTitle.isEmpty { return pageTitle }
        let stem = url.deletingPathExtension().lastPathComponent.lowercased()
        if Self.genericStems.contains(stem), !sessionTitle.isEmpty { return sessionTitle }
        return name
    }

    /// The line under the title: the file name when the title is not it, and
    /// the chat when the title is not that either.
    var displaySubtitle: String {
        var parts: [String] = []
        let title = displayTitle
        if title != name { parts.append(name) }
        if !sessionTitle.isEmpty, title != sessionTitle { parts.append(sessionTitle) }
        return parts.joined(separator: " · ")
    }

    /// The <title> of an HTML file, read from its first few kilobytes.
    static func readPageTitle(at url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 16_384), !data.isEmpty else { return nil }
        let head = String(decoding: data, as: UTF8.self)
        guard let open = head.range(of: "<title", options: .caseInsensitive),
              let openEnd = head.range(of: ">", range: open.upperBound..<head.endIndex),
              let close = head.range(of: "</title", options: .caseInsensitive,
                                     range: openEnd.upperBound..<head.endIndex) else { return nil }
        var title = String(head[openEnd.upperBound..<close.lowerBound])
        for (entity, plain) in [("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""),
                                ("&#39;", "'"), ("&apos;", "'"), ("&nbsp;", " "), ("&mdash;", "-"), ("&ndash;", "-")] {
            title = title.replacingOccurrences(of: entity, with: plain)
        }
        title = title.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
        return title.isEmpty || title.count > 80 ? nil : title
    }
}

enum SatchelArtifactScanner {
    /// Folders inside a chat's storage that never hold things the user would
    /// call an artifact: tool output dumps, uploads, mounted folders.
    /// "browser" is where the browser tool drops its page captures.
    private static let skippedAreas: Set<String> = ["offloads", "attachments", "mounts", "tmp", "cache", "browser"]

    /// Captures the agent takes to look at a page or check its own work are
    /// not things the user asked it to make. They are recognised by where they
    /// are saved (the browser area, skipped above) and by how the app names
    /// them: `screenshot_<time>` or a bare UUID. A picture saved under a name
    /// of its own still counts as an artifact.
    static func isAutomaticCapture(_ url: URL, kind: SatchelArtifact.Kind) -> Bool {
        let base = url.deletingPathExtension().lastPathComponent
        if base.lowercased().hasPrefix("screenshot_") { return true }
        guard kind == .image else { return false }
        return UUID(uuidString: base) != nil
    }
    private static let skippedFolders: Set<String> = ["node_modules", "__pycache__", "venv", "site-packages", "dist", "build"]
    private static let maxDepth = 4
    private static let maxPerChat = 80

    /// Runs off the main thread; touches only the file system.
    static func scan(base: URL) -> [SatchelArtifact] {
        let fm = FileManager.default
        guard let chatFolders = try? fm.contentsOfDirectory(at: base, includingPropertiesForKeys: [.isDirectoryKey],
                                                            options: [.skipsHiddenFiles]) else { return [] }
        var found: [SatchelArtifact] = []
        for chatFolder in chatFolders {
            guard (try? chatFolder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
            let sessionId = chatFolder.lastPathComponent
            guard let areas = try? fm.contentsOfDirectory(at: chatFolder, includingPropertiesForKeys: [.isDirectoryKey],
                                                          options: [.skipsHiddenFiles]) else { continue }
            var count = 0
            for area in areas where !skippedAreas.contains(area.lastPathComponent) {
                guard (try? area.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
                collect(in: area, depth: 0, sessionId: sessionId, count: &count, into: &found)
                if count >= maxPerChat { break }
            }
        }
        return found.sorted { $0.modified > $1.modified }
    }

    /// One chat's artifacts, newest first.
    static func scan(base: URL, sessionId: String) -> [SatchelArtifact] {
        let fm = FileManager.default
        let chatFolder = base.appendingPathComponent(sessionId, isDirectory: true)
        guard let areas = try? fm.contentsOfDirectory(at: chatFolder, includingPropertiesForKeys: [.isDirectoryKey],
                                                      options: [.skipsHiddenFiles]) else { return [] }
        var found: [SatchelArtifact] = []
        var count = 0
        for area in areas where !skippedAreas.contains(area.lastPathComponent) {
            guard (try? area.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
            collect(in: area, depth: 0, sessionId: sessionId, count: &count, into: &found)
            if count >= maxPerChat { break }
        }
        return found.sorted { $0.modified > $1.modified }
    }

    /// Files that mark a folder as an app or a code project: a Satchel app,
    /// a cloned repository, or a package for one of the usual languages.
    private static let projectMarkers = [".git", "app.json", "package.json", "pyproject.toml", "requirements.txt",
                                         "Cargo.toml", "go.mod", "Package.swift", "pubspec.yaml", "Gemfile",
                                         "composer.json", "CMakeLists.txt", "Makefile", "Dockerfile"]

    private static func isProjectFolder(_ folder: URL) -> Bool {
        let fm = FileManager.default
        return projectMarkers.contains { fm.fileExists(atPath: folder.appendingPathComponent($0).path) }
    }

    private static func collect(in folder: URL, depth: Int, sessionId: String, count: inout Int,
                                into found: inout [SatchelArtifact]) {
        guard depth <= maxDepth, count < maxPerChat else { return }
        let keys: [URLResourceKey] = [.isDirectoryKey, .contentModificationDateKey, .fileSizeKey]
        guard let entries = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys,
                                                                         options: [.skipsHiddenFiles]) else { return }
        for entry in entries {
            if count >= maxPerChat { return }
            guard let values = try? entry.resourceValues(forKeys: Set(keys)) else { continue }
            if values.isDirectory == true {
                if skippedFolders.contains(entry.lastPathComponent) { continue }
                // An app or a code project the chat was working on is not a
                // set of artifacts: its icons, sources and assets stay out.
                if isProjectFolder(entry) { continue }
                collect(in: entry, depth: depth + 1, sessionId: sessionId, count: &count, into: &found)
                continue
            }
            guard let kind = SatchelArtifact.Kind.kind(forExtension: entry.pathExtension) else { continue }
            if (values.fileSize ?? 0) == 0 { continue }
            if isAutomaticCapture(entry, kind: kind) { continue }
            found.append(SatchelArtifact(url: entry, name: entry.lastPathComponent, kind: kind,
                                         modified: values.contentModificationDate ?? .distantPast,
                                         sessionId: sessionId, sessionTitle: "",
                                         pageTitle: kind == .page ? SatchelArtifact.readPageTitle(at: entry) : nil))
            count += 1
        }
    }
}

@MainActor
final class SatchelArtifactsModel: ObservableObject {
    @Published var artifacts: [SatchelArtifact] = []
    @Published var isLoaded = false

    func load() async {
        let base = AIChatViewModel.minisPersistentBase
        let scanned = await Task.detached(priority: .userInitiated) {
            SatchelArtifactScanner.scan(base: base)
        }.value
        let sessions = await ChatStore.shared.listSessions()
        var titles: [String: String] = [:]
        for session in sessions {
            titles[session.id] = session.title ?? ""
        }
        artifacts = scanned.map { item in
            var item = item
            item.sessionTitle = titles[item.sessionId] ?? ""
            return item
        }
        isLoaded = true
    }

    /// Removes the file from disk and from the list. If the file cannot be
    /// removed it stays listed.
    func delete(_ item: SatchelArtifact) {
        do {
            try FileManager.default.removeItem(at: item.url)
            artifacts.removeAll { $0.id == item.id }
        } catch {
            AppLogger(category: "Satchel").error("artifact delete failed: \(error.localizedDescription)")
        }
    }
}

struct SatchelArtifactsView: View {
    /// The home screen's row-action channel, used to open an artifact's chat.
    let menuActions: SessionMenuActionChannel

    @StateObject private var model = SatchelArtifactsModel()
    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""
    @State private var filter: SatchelArtifact.Kind?
    @State private var opened: SatchelArtifact?
    @State private var pendingDelete: SatchelArtifact?

    private var visible: [SatchelArtifact] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return model.artifacts.filter { item in
            if let filter, item.kind != filter { return false }
            if query.isEmpty { return true }
            return item.name.lowercased().contains(query) || item.sessionTitle.lowercased().contains(query)
                || (item.pageTitle?.lowercased().contains(query) ?? false)
        }
    }

    private let columns = [GridItem(.adaptive(minimum: 150, maximum: 240), spacing: 12)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    filterBar
                    if !model.isLoaded {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.top, 60)
                    } else if visible.isEmpty {
                        emptyState
                    } else {
                        LazyVGrid(columns: columns, spacing: 12) {
                            ForEach(visible) { item in
                                card(item)
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .navigationTitle("Artifacts")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: Text("Search artifacts"))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .refreshable { await model.load() }
            .task { await model.load() }
            // [Satchel] The same viewer a file link opens in chat: a sheet with
            // its controls in a bar at the top, so nothing covers the page.
            .satchelArtifactViewer(item: $opened)
            .confirmationDialog(
                Text(verbatim: "Delete \(pendingDelete?.displayTitle ?? "this file")?"),
                isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                titleVisibility: .visible
            ) {
                Button("Delete", role: .destructive) {
                    if let item = pendingDelete { model.delete(item) }
                    pendingDelete = nil
                }
                Button("Cancel", role: .cancel) { pendingDelete = nil }
            } message: {
                Text("The file is removed from its chat's storage. Links to it in the chat will stop working.")
            }
        }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(title: "All", isOn: filter == nil) { filter = nil }
                ForEach(SatchelArtifact.Kind.allCases) { kind in
                    chip(title: kind.title, isOn: filter == kind) { filter = kind }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func chip(title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: title)
                .font(.subheadline.weight(isOn ? .semibold : .regular))
                .foregroundStyle(isOn ? Color(UIColor.label) : Color(UIColor.secondaryLabel))
                .padding(.horizontal, 14)
                .frame(height: 36)
                .background(Capsule().fill(isOn ? Color(UIColor.secondarySystemFill) : Color.clear))
                .overlay(Capsule().stroke(isOn ? Color.accentColor : Color(UIColor.separator), lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "square.grid.2x2")
                .font(.system(size: 36))
                .foregroundStyle(.secondary)
            Text(model.artifacts.isEmpty ? "Nothing here yet" : "No matches")
                .font(.headline)
            Text(model.artifacts.isEmpty
                 ? "Pages, documents and files the agent creates in your chats will appear here."
                 : "Try another search or filter.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
        .padding(.horizontal, 24)
    }

    private func card(_ item: SatchelArtifact) -> some View {
        Button {
            opened = item
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                SatchelArtifactThumbnail(item: item)
                Text(verbatim: item.displayTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color(UIColor.label))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if !item.displaySubtitle.isEmpty {
                    Text(verbatim: item.displaySubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                Text(verbatim: item.modified.formatted(.relative(presentation: .named)))
                    .font(.caption)
                    .foregroundStyle(Color(UIColor.tertiaryLabel))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(UIColor.secondarySystemBackground)))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                openChat(item.sessionId)
            } label: {
                Label("Open Chat", systemImage: "bubble.left")
            }
            if SatchelBrowserLink.browsable(item.url) != nil {
                Button {
                    SatchelBrowserLink.open(item.url)
                } label: {
                    Label("Open in Browser", systemImage: "globe")
                }
            }
            ShareLink(item: item.url) {
                Label("Share", systemImage: "square.and.arrow.up")
            }
            Divider()
            Button(role: .destructive) {
                pendingDelete = item
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    /// Close the library first, then ask the home screen to open the chat.
    private func openChat(_ sessionId: String) {
        let channel = menuActions
        dismiss()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 400_000_000)
            channel.send(.open(sessionId))
        }
    }
}

// MARK: - Thumbnails

/// A preview of the file itself where the system can draw one (images, PDFs,
/// pages, most documents), and the kind's icon where it cannot.
@MainActor
enum SatchelThumbnails {
    private static let cache = NSCache<NSURL, UIImage>()

    static func thumbnail(for url: URL) async -> UIImage? {
        if let hit = cache.object(forKey: url as NSURL) { return hit }
        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: CGSize(width: 240, height: 170),
            scale: UIScreen.main.scale,
            representationTypes: .thumbnail)
        guard let representation = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) else {
            return nil
        }
        let image = representation.uiImage
        cache.setObject(image, forKey: url as NSURL)
        return image
    }
}

struct SatchelArtifactThumbnail: View {
    let item: SatchelArtifact
    var height: CGFloat = 96
    @State private var image: UIImage?

    var body: some View {
        Color(UIColor.tertiarySystemFill)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: item.kind.symbol)
                        .font(.system(size: height < 60 ? 17 : 26, weight: .regular))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .task(id: item.id) {
                image = await SatchelThumbnails.thumbnail(for: item.url)
            }
            .accessibilityHidden(true)
    }
}


// MARK: - Viewer

/// Opens an artifact the way a chat does: a sheet with the bar at the top,
/// and Fullscreen in its menu. Fullscreen swaps the sheet for a chrome-free
/// page; Exit Fullscreen swaps back.
private struct SatchelArtifactViewer: ViewModifier {
    @Binding var item: SatchelArtifact?
    @State private var fullscreen: SatchelArtifact?

    func body(content: Content) -> some View {
        content
            .sheet(item: $item) { opened in
                // The same viewer a chat would use for this kind of file
                // (the link handling in AIChatView+LinkAndDrop). A
                // page view shown a Markdown or text file prints it raw, and
                // misreads its letters besides.
                let kind = opened.url.pathExtension.lowercased()
                if minisMarkdownExtensions.contains(kind) {
                    MinisMarkdownPreviewView(fileURL: opened.url)
                } else if minisTextExtensions.contains(kind) {
                    MinisTextPreviewView(fileURL: opened.url)
                } else {
                    MinisHTMLPreviewView(fileURL: opened.url, onExpand: { _ in
                        item = nil
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { fullscreen = opened }
                    })
                }
            }
            .fullScreenCover(item: $fullscreen) { opened in
                MinisSafariView(url: opened.url, localFile: true, onCollapse: {
                    fullscreen = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { item = opened }
                })
            }
    }
}

extension View {
    func satchelArtifactViewer(item: Binding<SatchelArtifact?>) -> some View {
        modifier(SatchelArtifactViewer(item: item))
    }
}


// MARK: - Row actions

/// Long-press actions for an artifact shown as a row: Share, and Delete with
/// a confirmation. `onDeleted` runs once the file is gone, so the list that
/// holds the row can drop it.
private struct SatchelArtifactRowActions: ViewModifier {
    let item: SatchelArtifact
    let onDeleted: (SatchelArtifact) -> Void
    @State private var confirming = false

    func body(content: Content) -> some View {
        content
            .contextMenu {
                if SatchelBrowserLink.browsable(item.url) != nil {
                    Button {
                        SatchelBrowserLink.open(item.url)
                    } label: {
                        Label("Open in Browser", systemImage: "globe")
                    }
                }
                ShareLink(item: item.url) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                Button(role: .destructive) {
                    confirming = true
                } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
            .confirmationDialog(Text(verbatim: "Delete \(item.displayTitle)?"),
                                isPresented: $confirming, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    do {
                        try FileManager.default.removeItem(at: item.url)
                        onDeleted(item)
                    } catch {
                        AppLogger(category: "Satchel").error("artifact delete failed: \(error.localizedDescription)")
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The file is removed from this device. This cannot be undone.")
            }
    }
}

extension View {
    func satchelArtifactRowActions(_ item: SatchelArtifact,
                                   onDeleted: @escaping (SatchelArtifact) -> Void) -> some View {
        modifier(SatchelArtifactRowActions(item: item, onDeleted: onDeleted))
    }
}
