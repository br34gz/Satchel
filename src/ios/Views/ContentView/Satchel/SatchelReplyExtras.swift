//
//  SatchelReplyExtras.swift
//  Satchel
//
//  Two small pieces behind a reply: how long a run of steps took from start
//  to finish, and copying a reply with its formatting.
//

import SwiftUI
import UIKit

// MARK: - Run times

/// How long each run of steps took on the clock, from its first step starting
/// to its last one ending. That includes the model's thinking between steps,
/// which the steps' own times leave out.
///
/// A step's start time lives only in memory, so the total is saved here when
/// a run finishes and read back after the chat is reopened. Keyed by the
/// run's first tool call id, which is the same across reloads.
enum SatchelRunTimes {
    private static let defaultsKey = "satchel.runWallTimes"
    private static let limit = 3000
    private static let lock = NSLock()
    private static var cache: [String: Double] = {
        (UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: Double]) ?? [:]
    }()

    /// The time to show for a finished run. `wall` is the clock time when it
    /// can be worked out from memory; `sum` is the steps' own times added up.
    static func resolve(key: String, wall: TimeInterval?, sum: TimeInterval?) -> TimeInterval? {
        lock.lock()
        defer { lock.unlock() }
        if let wall {
            let value = max(wall, sum ?? 0)
            if abs((cache[key] ?? -1) - value) > 0.5 {
                if cache.count >= limit {
                    // Old entries are only ever a fallback; drop half rather
                    // than track which are oldest.
                    for stale in cache.keys.prefix(limit / 2) { cache.removeValue(forKey: stale) }
                }
                cache[key] = value
                UserDefaults.standard.set(cache, forKey: defaultsKey)
            }
            return value
        }
        if let saved = cache[key] { return max(saved, sum ?? 0) }
        return sum
    }
}

// MARK: - Copy with formatting

/// Puts a reply on the clipboard as formatted text (bold, headings, lists,
/// links) with a plain-text version beside it, instead of its Markdown source.
enum SatchelRichCopy {
    /// Returns false when nothing rendered was available, so the caller can
    /// fall back to plain Markdown.
    @MainActor
    static func copy(blocks: [AssistantBlock]) -> Bool {
        let out = NSMutableAttributedString()
        let gap = NSAttributedString(string: "\n\n")
        for block in blocks {
            guard case .text = block.kind,
                  block.content.contains(where: { !$0.isWhitespace }) else { continue }
            if out.length > 0 { out.append(gap) }
            if let rendered = block.cachedAttributedString {
                out.append(flattened(rendered))
            } else {
                out.append(NSAttributedString(string: block.content))
            }
        }
        guard out.length > 0 else { return false }
        let full = NSRange(location: 0, length: out.length)
        // The on-screen colours belong to the app's light or dark theme and
        // would paste as white text on a white page.
        out.removeAttribute(.foregroundColor, range: full)
        out.removeAttribute(.backgroundColor, range: full)
        let plain = out.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let rtf = try? out.data(
            from: full,
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]) else {
            UIPasteboard.general.string = plain
            return true
        }
        UIPasteboard.general.setItems([[
            "public.rtf": rtf,
            "public.utf8-plain-text": plain,
        ]], options: [:])
        return true
    }

    /// The rendered text with each embedded view (code block, table, formula)
    /// replaced by its text, since those are drawn by the app and would paste
    /// as blanks.
    private static func flattened(_ rendered: NSAttributedString) -> NSAttributedString {
        let result = NSMutableAttributedString(attributedString: rendered)
        var spots: [(NSRange, NSTextAttachment)] = []
        result.enumerateAttribute(.attachment, in: NSRange(location: 0, length: result.length)) { value, range, _ in
            if let attachment = value as? NSTextAttachment { spots.append((range, attachment)) }
        }
        let codeFont = UIFont.monospacedSystemFont(ofSize: 14, weight: .regular)
        for (range, attachment) in spots.reversed() {
            let replacement: NSAttributedString
            if let code = attachment as? CodeBlockAttachment {
                replacement = NSAttributedString(string: code.code, attributes: [.font: codeFont])
            } else if let table = attachment as? TableAttachment {
                replacement = NSAttributedString(string: table.plainText(), attributes: [.font: codeFont])
            } else if let math = attachment as? MathAttachment {
                replacement = NSAttributedString(string: math.latex, attributes: [.font: codeFont])
            } else {
                replacement = NSAttributedString(string: "")
            }
            result.replaceCharacters(in: range, with: replacement)
        }
        return result
    }
}
