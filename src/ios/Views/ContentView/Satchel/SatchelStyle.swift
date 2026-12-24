import SwiftUI
import UIKit

/// Satchel's shared look: one place for text sizes, corner radii, surfaces
/// and motion. New code uses these; inherited screens are being moved over.
enum SatchelStyle {
    // MARK: Text. Sizes follow the iOS text-size setting.

    /// Screen titles inside content (not the navigation bar).
    static let title = Font.title2.weight(.semibold)
    /// Card and section titles.
    static let heading = Font.headline
    /// Rows, messages and anything meant to be read at length.
    static let body = Font.body
    /// Second lines under a row title.
    static let detail = Font.subheadline
    /// Labels on bars and small controls.
    static let label = Font.footnote
    /// The smallest text that is still meant to be read.
    static let small = Font.caption
    /// Code, commands and paths.
    static let code = Font.system(.callout, design: .monospaced)
    /// Nothing meant to be read goes below this.
    static let minimumPointSize: CGFloat = 11

    // MARK: Corners.

    enum Radius {
        /// Small controls, chips and thumbnails.
        static let small: CGFloat = 8
        /// Cards, fields and tiles.
        static let card: CGFloat = 12
        /// Sheets and large cards.
        static let large: CGFloat = 20
        /// The sliding panels.
        static let panel: CGFloat = 38
    }

    // MARK: Spacing.

    enum Space {
        static let tight: CGFloat = 4
        static let small: CGFloat = 8
        static let medium: CGFloat = 12
        static let row: CGFloat = 16
        static let section: CGFloat = 24
    }

    // MARK: Colour. System colours, so light, dark and increased contrast work.

    /// The one colour for the primary action and for selection.
    static let accent = Color.accentColor
    static let page = Color(UIColor.systemBackground)
    static let card = Color(UIColor.secondarySystemBackground)
    static let raised = Color(UIColor.tertiarySystemBackground)
    static let groupedPage = Color(UIColor.systemGroupedBackground)
    static let hairline = Color(UIColor.separator)
    static let text = Color(UIColor.label)
    static let secondaryText = Color(UIColor.secondaryLabel)
    static let tertiaryText = Color(UIColor.tertiaryLabel)
    /// Status only: never decoration.
    static let good = Color.green
    static let warning = Color.orange
    static let bad = Color.red

    // MARK: Motion.

    /// Small changes of state: a highlight, a fade, a label swap.
    static let quick = Animation.easeInOut(duration: 0.2)
    /// Anything that moves across the screen or is presented.
    static let move = Animation.spring(response: 0.35, dampingFraction: 0.86)
}

/// The standard card: content on the card surface with the card radius.
struct SatchelCard: ViewModifier {
    var padding: CGFloat = SatchelStyle.Space.row
    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(SatchelStyle.card, in: RoundedRectangle(cornerRadius: SatchelStyle.Radius.card, style: .continuous))
    }
}

extension View {
    func satchelCard(padding: CGFloat = SatchelStyle.Space.row) -> some View {
        modifier(SatchelCard(padding: padding))
    }
}

/// The standard empty state: an icon, one line on what belongs here, and one
/// button that makes the first item.
struct SatchelEmptyState: View {
    let symbol: String
    let title: String
    var message: String? = nil
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: SatchelStyle.Space.medium) {
            Image(systemName: symbol)
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(SatchelStyle.tertiaryText)
            Text(title)
                .font(SatchelStyle.heading)
                .foregroundStyle(SatchelStyle.text)
                .multilineTextAlignment(.center)
            if let message {
                Text(message)
                    .font(SatchelStyle.detail)
                    .foregroundStyle(SatchelStyle.secondaryText)
                    .multilineTextAlignment(.center)
            }
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .padding(.top, SatchelStyle.Space.tight)
            }
        }
        .padding(SatchelStyle.Space.section)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: Opening from an icon

extension View {
    /// Marks the view a screen grows out of when it opens (iOS 18 and later).
    @ViewBuilder
    func satchelZoomSource(id: String, in namespace: Namespace.ID) -> some View {
        if #available(iOS 18.0, *) {
            self.matchedTransitionSource(id: id, in: namespace)
        } else {
            self
        }
    }

    /// Makes a presented screen grow out of, and shrink back into, its source.
    @ViewBuilder
    func satchelZoomDestination(id: String, in namespace: Namespace.ID) -> some View {
        if #available(iOS 18.0, *) {
            self.navigationTransition(.zoom(sourceID: id, in: namespace))
        } else {
            self
        }
    }
}
