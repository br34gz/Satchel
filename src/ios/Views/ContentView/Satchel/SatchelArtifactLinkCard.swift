//
//  SatchelArtifactLinkCard.swift
//  Satchel
//
//  A reply that links to a file the agent made (`[hello.html](minis://...)`)
//  gets a card under its text, one per file, so the thing it produced is a
//  clear tap target and not just a blue word in a sentence.
//
//  The card opens the link exactly as tapping it in the text does: through
//  the `openURL` action the text block already installs.
//

import SwiftUI

struct SatchelArtifactLink: Identifiable, Hashable {
    let url: URL
    let title: String
    let kindLabel: String
    let symbol: String

    var id: String { url.absoluteString }
}

enum SatchelArtifactLinks {
    /// Card height plus the gap above it. The list's height estimates add this
    /// per card (see `extraHeight`), so keep it in step with the card's frame.
    static let cardHeight: CGFloat = 60
    static let cardSpacing: CGFloat = 8
    private static let maxCards = 6

    private static let pattern = try? NSRegularExpression(
        pattern: #"(!?)\[([^\]\n]*)\]\((minis://[^)\s]+)\)"#)

    private static func describe(_ ext: String) -> (label: String, symbol: String)? {
        switch ext.lowercased() {
        case "html", "htm": return ("Page", "doc.richtext")
        case "pdf": return ("PDF", "doc.text")
        case "md", "txt": return ("Document", "doc.plaintext")
        case "docx": return ("Word document", "doc.text")
        case "xlsx", "csv": return ("Spreadsheet", "tablecells")
        case "pptx": return ("Presentation", "rectangle.on.rectangle")
        case "json": return ("Data file", "curlybraces")
        case "svg": return ("Image", "photo")
        case "zip": return ("Archive", "archivebox")
        case "py", "js", "ts", "sh", "swift", "css", "sql": return ("Code", "chevron.left.forwardslash.chevron.right")
        default: return nil
        }
    }

    // Parsed once per distinct reply text; the list re-evaluates rows often.
    private static var cache: [Int: [SatchelArtifactLink]] = [:]

    static func links(in markdown: String) -> [SatchelArtifactLink] {
        guard SatchelUI.showsArtifactCards, markdown.contains("](minis://"), let pattern else { return [] }
        var hasher = Hasher()
        hasher.combine(markdown)
        let key = hasher.finalize()
        if Thread.isMainThread, let hit = cache[key] { return hit }

        let ns = markdown as NSString
        var found: [SatchelArtifactLink] = []
        var seen = Set<String>()
        for match in pattern.matches(in: markdown, range: NSRange(location: 0, length: ns.length)) {
            guard match.numberOfRanges == 4 else { continue }
            // "![...](...)" is an inline image, which already draws itself.
            if ns.substring(with: match.range(at: 1)) == "!" { continue }
            let raw = ns.substring(with: match.range(at: 3))
            guard let url = URL(string: raw), !seen.contains(raw) else { continue }
            guard let kind = describe(url.pathExtension) else { continue }
            seen.insert(raw)
            let label = ns.substring(with: match.range(at: 2))
                .trimmingCharacters(in: CharacterSet(charactersIn: "`*_ "))
            let name = url.lastPathComponent.removingPercentEncoding ?? url.lastPathComponent
            found.append(SatchelArtifactLink(url: url, title: label.isEmpty ? name : label,
                                             kindLabel: kind.label, symbol: kind.symbol))
            if found.count == maxCards { break }
        }
        if Thread.isMainThread {
            if cache.count > 400 { cache.removeAll() }
            cache[key] = found
        }
        return found
    }

    /// What the cards add to a text block's height.
    static func extraHeight(forMarkdown markdown: String) -> CGFloat {
        CGFloat(links(in: markdown).count) * (cardHeight + cardSpacing)
    }
}

struct SatchelArtifactLinkCard: View {
    let link: SatchelArtifactLink
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button {
            openURL(link.url)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: link.symbol)
                    .font(.system(size: 18))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 38, height: 38)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(UIColor.tertiarySystemFill)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: link.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color(UIColor.label))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(verbatim: "\(link.kindLabel) · Tap to open")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Color(UIColor.secondaryLabel))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(UIColor.tertiaryLabel))
            }
            .padding(.horizontal, 12)
            .frame(height: SatchelArtifactLinks.cardHeight)
            .frame(maxWidth: 420, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(UIColor.secondarySystemBackground)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color(UIColor.separator).opacity(0.6), lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .dynamicTypeSize(.large)
        .accessibilityLabel(Text(verbatim: "\(link.title), \(link.kindLabel)"))
        .accessibilityHint(Text("Opens the file"))
    }
}
