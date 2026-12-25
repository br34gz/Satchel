import SwiftUI

/// The button that opens the chat list: two lines, the lower one shorter, in
/// place of the three equal lines of a "hamburger". Drawn in the label
/// colour outright: inheriting the bar's style came out grey.
struct SatchelMenuGlyph: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Capsule().fill(Color(UIColor.label)).frame(width: 20, height: 2.2)
            Capsule().fill(Color(UIColor.label)).frame(width: 12, height: 2.2)
        }
        .frame(width: 24, height: 24, alignment: .leading)
        .accessibilityHidden(true)
    }
}
