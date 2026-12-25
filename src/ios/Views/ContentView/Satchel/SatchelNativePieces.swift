import AVKit
import Charts
import MapKit
import PhotosUI
import SwiftUI
import WebKit

// The pieces a native app is built from. Each is named by its "type" in the
// app's description. The list a model is given is in the native-app-builder
// skill (SatchelSkills.swift): a piece added here must be added there.

enum SUIPieces {
    /// Pieces that sit in a list as ordinary rows, with the list's own
    /// edges and separators. Everything else spans the full width.
    static let rows: Set<String> = ["row", "field", "toggle", "picker", "slider", "stepper", "date", "photo", "disclosure"]

    @MainActor
    static func make(_ node: SUINode) -> AnyView {
        switch node.type {
        case "row": return AnyView(SUIRow(node: node))
        case "card": return AnyView(SUICard(node: node, width: 160).padding(.horizontal, 16))
        case "carousel": return AnyView(SUICarousel(node: node))
        case "grid": return AnyView(SUIGrid(node: node))
        case "chips": return AnyView(SUIChips(node: node))
        case "hero": return AnyView(SUIHero(node: node))
        case "buttons": return AnyView(SUIButtons(items: node.nodes("items")).padding(.horizontal, 16))
        case "button": return AnyView(SUIButton(node: node).padding(.horizontal, 16))
        case "text": return AnyView(SUITextPiece(node: node))
        case "image": return AnyView(SUIImagePiece(node: node))
        case "stats": return AnyView(SUIStats(node: node))
        case "progress": return AnyView(SUIProgress(node: node))
        case "chart": return AnyView(SUIChart(node: node))
        case "map": return AnyView(SUIMap(node: node))
        case "web": return AnyView(SUIWebPiece(node: node))
        case "video": return AnyView(SUIVideo(node: node))
        case "banner": return AnyView(SUIBanner(node: node))
        case "empty": return AnyView(SUIEmpty(node: node).frame(maxWidth: .infinity))
        case "code": return AnyView(SUICode(node: node))
        case "divider": return AnyView(Divider().padding(.horizontal, 16))
        case "spacer": return AnyView(Color.clear.frame(height: CGFloat(min(max(node.double("height") ?? 16, 0), 400))))
        case "section": return AnyView(SUIInlineSection(node: node))
        case "field": return AnyView(SUIField(node: node))
        case "toggle": return AnyView(SUIToggle(node: node))
        case "picker": return AnyView(SUIPickerPiece(node: node))
        case "slider": return AnyView(SUISliderPiece(node: node))
        case "stepper": return AnyView(SUIStepperPiece(node: node))
        case "date": return AnyView(SUIDatePiece(node: node))
        case "photo": return AnyView(SUIPhoto(node: node))
        case "disclosure": return AnyView(SUIDisclosure(node: node))
        default: return AnyView(SUIUnknown(node: node))
        }
    }

    static func shape(circle: Bool, radius: CGFloat) -> AnyShape {
        circle ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

struct SUIPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.5 : 1)
    }
}

/// A piece whose type Satchel does not know. Shown, not hidden, so whoever
/// built the app can see what to fix.
struct SUIUnknown: View {
    let node: SUINode

    var body: some View {
        Text(verbatim: "Unknown piece \"" + node.type + "\"")
            .font(.caption)
            .foregroundStyle(.orange)
            .padding(.horizontal, 16)
    }
}

// MARK: - Pictures

@MainActor
final class SUIImageLoader: ObservableObject {
    private static let cache: NSCache<NSURL, UIImage> = {
        let cache = NSCache<NSURL, UIImage>()
        cache.countLimit = 300
        return cache
    }()

    @Published private(set) var image: UIImage?
    private var url: URL?

    static func cached(_ url: URL) -> UIImage? { cache.object(forKey: url as NSURL) }

    static func fetch(_ url: URL) async -> UIImage? {
        if let hit = cache.object(forKey: url as NSURL) { return hit }
        guard let result = try? await URLSession.shared.data(from: url), let made = UIImage(data: result.0) else { return nil }
        cache.setObject(made, forKey: url as NSURL)
        return made
    }

    func load(_ url: URL?) {
        guard url != self.url else { return }
        self.url = url
        guard let url else {
            image = nil
            return
        }
        if let hit = SUIImageLoader.cached(url) {
            image = hit
            return
        }
        image = nil
        Task { [weak self] in
            let made = await SUIImageLoader.fetch(url)
            guard let self, self.url == url else { return }
            self.image = made
        }
    }
}

/// A picture from the app's server (or the web), filling whatever frame it
/// is given. Until it arrives, a quiet tile with a symbol.
struct SUIPicture: View {
    @EnvironmentObject private var session: SatchelNativeSession
    @StateObject private var loader = SUIImageLoader()
    let source: String?
    var fallback: String = "photo"

    var body: some View {
        Color(.tertiarySystemFill)
            .overlay {
                if let image = loader.image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: SUISymbol.safe(fallback, fallback: "photo"))
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
            }
            .clipped()
            .onAppear { loader.load(session.url(source)) }
            .onChange(of: source) { changed in loader.load(session.url(changed)) }
    }
}

// MARK: - Rows

struct SUIRow: View {
    @EnvironmentObject private var session: SatchelNativeSession
    @Environment(\.suiRun) private var run
    @ObservedObject private var player = SatchelPlayer.shared
    let node: SUINode

    /// This row is the track now playing.
    private var playing: Bool {
        guard let key = node.filled("track"), let current = player.current else { return false }
        return current.key == key && player.appId == session.appId
    }

    private var showsChevron: Bool {
        guard let action = node.action() else { return false }
        let pushes = action.type == "open" && action.string("present") == nil
        return node.bool("chevron", pushes)
    }

    var body: some View {
        HStack(spacing: 4) {
            if let action = node.action() {
                Button {
                    run(action)
                } label: {
                    main
                }
                .buttonStyle(SUIPressStyle())
            } else {
                main
            }
            ForEach(Array(node.nodes("accessories").enumerated()), id: \.offset) { _, item in
                SUIAccessory(node: item, run: run)
            }
        }
        .contextMenu { SUIMenuItems(items: node.nodes("menu"), run: run) }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            SUISwipeItems(items: node.nodes("swipe"), run: run)
        }
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            SUISwipeItems(items: node.nodes("leadingSwipe"), run: run)
        }
    }

    private var main: some View {
        HStack(spacing: 12) {
            leading
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: node.text("title"))
                    .font(.body)
                    .foregroundStyle(playing ? Color.accentColor : Color.primary)
                    .lineLimit(max(1, node.int("lines") ?? 1))
                if let subtitle = node.filled("subtitle") {
                    Text(verbatim: subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(max(1, node.int("subtitleLines") ?? 1))
                }
            }
            Spacer(minLength: 8)
            if let detail = node.filled("detail") {
                Text(verbatim: detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            if let badge = node.filled("badge") {
                Text(verbatim: badge)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.accentColor.opacity(0.18)))
                    .foregroundStyle(Color.accentColor)
            }
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color(.tertiaryLabel))
            }
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder private var leading: some View {
        if node.has("check") {
            Image(systemName: node.bool("check") ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(node.bool("check") ? Color.accentColor : Color.secondary)
        }
        if let image = node.filled("image") {
            let side = CGFloat(min(max(node.double("imageSize") ?? 48, 24), 120))
            let shape = SUIPieces.shape(circle: node.string("imageShape") == "circle", radius: 8)
            SUIPicture(source: image)
                .frame(width: side, height: side)
                .overlay {
                    if playing {
                        ZStack {
                            Color.black.opacity(0.5)
                            SatchelSoundBars()
                        }
                    }
                }
                .clipShape(shape)
        } else if let icon = node.filled("icon") {
            Image(systemName: SUISymbol.safe(icon))
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Color.white)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(SUIColor.named(node.string("color")) ?? Color.accentColor))
        } else if let emoji = node.filled("emoji") {
            Text(verbatim: emoji).font(.title2)
        }
    }
}

/// A small button at the end of a row: a heart, a download, a menu.
struct SUIAccessory: View {
    let node: SUINode
    let run: (SUINode?) -> Void

    var body: some View {
        let menu = node.nodes("menu")
        if menu.isEmpty {
            Button {
                SatchelHaptics.tap()
                run(node.action())
            } label: {
                label
            }
            .buttonStyle(.borderless)
        } else {
            Menu {
                SUIMenuItems(items: menu, run: run)
            } label: {
                label
            }
            .buttonStyle(.borderless)
        }
    }

    private var label: some View {
        Image(systemName: SUISymbol.safe(node.string("icon"), fallback: "ellipsis"))
            .font(.system(size: 19))
            .foregroundStyle(SUIColor.named(node.string("color")) ?? Color.secondary)
            .frame(width: 38, height: 38)
            .contentShape(Rectangle())
            .accessibilityLabel(Text(verbatim: node.text("title")))
    }
}

// MARK: - Cards

struct SUICard: View {
    @Environment(\.suiRun) private var run
    let node: SUINode
    var width: CGFloat?

    private var circle: Bool { node.string("imageShape") == "circle" }

    var body: some View {
        Button {
            run(node.action())
        } label: {
            VStack(alignment: circle ? .center : .leading, spacing: 6) {
                SUIPicture(source: node.filled("image"), fallback: node.filled("icon") ?? "photo")
                    .aspectRatio(CGFloat(min(max(node.double("aspect") ?? 1, 0.3), 3)), contentMode: .fit)
                    .clipShape(SUIPieces.shape(circle: circle, radius: 12))
                    .overlay(alignment: .bottomTrailing) {
                        if let badge = node.filled("badge") {
                            Text(verbatim: badge)
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(Color.black.opacity(0.6)))
                                .padding(6)
                        }
                    }
                if let title = node.filled("title") {
                    Text(verbatim: title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Color.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(circle ? .center : .leading)
                }
                if let subtitle = node.filled("subtitle") {
                    Text(verbatim: subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(width: width, alignment: .topLeading)
            .contentShape(Rectangle())
        }
        .buttonStyle(SUIPressStyle())
        .contextMenu { SUIMenuItems(items: node.nodes("menu"), run: run) }
    }
}

/// A row of cards that scrolls sideways.
struct SUICarousel: View {
    let node: SUINode

    private var width: CGFloat {
        if let asked = node.double("width") { return CGFloat(min(max(asked, 60), 340)) }
        switch node.string("size") {
        case "small": return 104
        case "large": return 230
        default: return 148
        }
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 14) {
                ForEach(Array(node.nodes("items").enumerated()), id: \.offset) { _, item in
                    SUICard(node: item, width: width)
                }
            }
            .padding(.horizontal, 16)
        }
    }
}

struct SUIGrid: View {
    let node: SUINode

    var body: some View {
        let count = min(max(node.int("columns") ?? 2, 1), 5)
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: count), spacing: 18) {
            ForEach(Array(node.nodes("items").enumerated()), id: \.offset) { _, item in
                SUICard(node: item, width: nil)
            }
        }
        .padding(.horizontal, 16)
    }
}

/// Small rounded choices in a row that scrolls sideways: filters, moods.
struct SUIChips: View {
    @Environment(\.suiRun) private var run
    let node: SUINode

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(node.nodes("items").enumerated()), id: \.offset) { _, chip in
                    Button {
                        SatchelHaptics.tick()
                        run(chip.action())
                    } label: {
                        HStack(spacing: 6) {
                            if let color = SUIColor.named(chip.string("color")) {
                                Circle().fill(color).frame(width: 9, height: 9)
                            }
                            if let icon = chip.filled("icon") {
                                Image(systemName: SUISymbol.safe(icon)).font(.footnote)
                            }
                            Text(verbatim: chip.text("title")).font(.subheadline.weight(.medium))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .foregroundStyle(chip.bool("selected") ? Color.white : Color.primary)
                        .background(Capsule().fill(chip.bool("selected") ? Color.accentColor : Color(.secondarySystemFill)))
                    }
                    .buttonStyle(SUIPressStyle())
                }
            }
            .padding(.horizontal, 16)
        }
    }
}

// MARK: - Headings and buttons

/// The top of a detail screen: a picture, a name, and the main buttons.
struct SUIHero: View {
    let node: SUINode

    var body: some View {
        VStack(spacing: 14) {
            if let image = node.filled("image") {
                let side = CGFloat(min(max(node.double("imageSize") ?? 200, 60), 320))
                SUIPicture(source: image)
                    .frame(width: side, height: side)
                    .clipShape(SUIPieces.shape(circle: node.string("imageShape") == "circle", radius: 16))
                    .shadow(color: .black.opacity(0.25), radius: 16, y: 8)
            } else if let icon = node.filled("icon") {
                Image(systemName: SUISymbol.safe(icon))
                    .font(.system(size: 54))
                    .foregroundStyle(SUIColor.named(node.string("color")) ?? Color.accentColor)
            }
            VStack(spacing: 4) {
                if let eyebrow = node.filled("eyebrow") {
                    Text(verbatim: eyebrow)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                }
                if let title = node.filled("title") {
                    Text(verbatim: title)
                        .font(.title2.weight(.bold))
                        .multilineTextAlignment(.center)
                }
                if let subtitle = node.filled("subtitle") {
                    Text(verbatim: subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            if !node.nodes("buttons").isEmpty {
                SUIButtons(items: node.nodes("buttons"))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}

struct SUIButtons: View {
    let items: [SUINode]

    var body: some View {
        HStack(spacing: 12) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                SUIButton(node: item)
            }
        }
    }
}

struct SUIButton: View {
    @Environment(\.suiRun) private var run
    let node: SUINode

    var body: some View {
        switch node.string("style") {
        case "primary": base.buttonStyle(.borderedProminent)
        case "plain": base.buttonStyle(.borderless)
        default: base.buttonStyle(.bordered)
        }
    }

    private var base: some View {
        Button(role: node.bool("destructive") ? .destructive : nil) {
            SatchelHaptics.tap()
            run(node.action())
        } label: {
            HStack(spacing: 6) {
                if let icon = node.filled("icon") {
                    Image(systemName: SUISymbol.safe(icon))
                }
                if let title = node.filled("title") {
                    Text(verbatim: title).fontWeight(.semibold)
                }
            }
            .frame(maxWidth: node.bool("fill", true) ? .infinity : nil)
        }
        .controlSize(node.string("size") == "small" ? .regular : .large)
        .buttonBorderShape(.capsule)
    }
}

// MARK: - Words and pictures

struct SUITextPiece: View {
    let node: SUINode

    private var font: Font {
        switch node.string("style") {
        case "largeTitle": return .largeTitle.weight(.bold)
        case "title": return .title2.weight(.bold)
        case "headline": return .headline
        case "subheadline": return .subheadline
        case "footnote": return .footnote
        case "caption": return .caption
        case "mono": return .system(.body, design: .monospaced)
        default: return .body
        }
    }

    private var words: Text {
        let text = node.text("text")
        if node.bool("markdown"),
           let rich = try? AttributedString(markdown: text,
                                            options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
            return Text(rich)
        }
        return Text(verbatim: text)
    }

    var body: some View {
        let centred = node.string("align") == "center"
        words
            .font(font)
            .foregroundStyle(SUIColor.named(node.string("color")) ?? Color.primary)
            .multilineTextAlignment(centred ? .center : .leading)
            .frame(maxWidth: .infinity, alignment: centred ? .center : .leading)
            .padding(.horizontal, 16)
    }
}

struct SUIImagePiece: View {
    @Environment(\.suiRun) private var run
    let node: SUINode

    var body: some View {
        SUIPicture(source: node.filled("url") ?? node.filled("image"))
            .aspectRatio(CGFloat(min(max(node.double("aspect") ?? 1.6, 0.3), 4)), contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(.horizontal, 16)
            .onTapGesture { run(node.action()) }
    }
}

struct SUICode: View {
    let node: SUINode

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Text(verbatim: node.text("text"))
                .font(.system(.footnote, design: .monospaced))
                .textSelection(.enabled)
                .padding(12)
        }
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(.tertiarySystemFill)))
        .padding(.horizontal, 16)
    }
}

struct SUIBanner: View {
    @Environment(\.suiRun) private var run
    let node: SUINode

    private var color: Color {
        switch node.string("style") {
        case "success": return .green
        case "warning": return .orange
        case "error": return .red
        default: return SUIColor.named(node.string("color")) ?? .blue
        }
    }

    private var symbol: String {
        if let icon = node.filled("icon") { return SUISymbol.safe(icon) }
        switch node.string("style") {
        case "success": return "checkmark.circle.fill"
        case "warning": return "exclamationmark.triangle.fill"
        case "error": return "xmark.octagon.fill"
        default: return "info.circle.fill"
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(color)
            VStack(alignment: .leading, spacing: 2) {
                if let title = node.filled("title") {
                    Text(verbatim: title).font(.subheadline.weight(.semibold))
                }
                if let text = node.filled("text") {
                    Text(verbatim: text).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(color.opacity(0.14)))
        .padding(.horizontal, 16)
        .onTapGesture { run(node.action()) }
    }
}

/// What a screen shows when it has nothing yet.
struct SUIEmpty: View {
    @Environment(\.suiRun) private var run
    let node: SUINode

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: SUISymbol.safe(node.string("icon"), fallback: "tray"))
                .font(.system(size: 42))
                .foregroundStyle(.secondary)
            if let title = node.filled("title") {
                Text(verbatim: title).font(.headline)
            }
            if let text = node.filled("text") {
                Text(verbatim: text)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            if let button = node.node("button") {
                SUIButton(node: button).fixedSize().padding(.top, 4)
            }
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 48)
    }
}

/// A section somewhere a list section cannot go (inside another piece).
struct SUIInlineSection: View {
    let node: SUINode

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SUISectionHeader(node: node).padding(.horizontal, 16)
            ForEach(Array(node.nodes("items").enumerated()), id: \.offset) { _, item in
                if SUIPieces.rows.contains(item.type) {
                    SUIPieces.make(item).padding(.horizontal, 16)
                } else {
                    SUIPieces.make(item)
                }
            }
        }
    }
}

struct SUIDisclosure: View {
    let node: SUINode
    @State private var open = false

    var body: some View {
        DisclosureGroup(isExpanded: $open) {
            ForEach(Array(node.nodes("items").enumerated()), id: \.offset) { _, item in
                SUIPieces.make(item)
            }
        } label: {
            Text(verbatim: node.text("title"))
        }
        .onAppear { if node.bool("open") { open = true } }
    }
}

// MARK: - Numbers

struct SUIStats: View {
    @Environment(\.suiRun) private var run
    let node: SUINode

    var body: some View {
        let count = min(max(node.int("columns") ?? 2, 1), 4)
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: count), spacing: 12) {
            ForEach(Array(node.nodes("items").enumerated()), id: \.offset) { _, item in
                Button {
                    run(item.action())
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            if let icon = item.filled("icon") {
                                Image(systemName: SUISymbol.safe(icon))
                                    .foregroundStyle(SUIColor.named(item.string("color")) ?? Color.accentColor)
                            }
                            Text(verbatim: item.text("label"))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .font(.caption)
                        Text(verbatim: item.text("value"))
                            .font(.title2.weight(.bold))
                            .foregroundStyle(Color.primary)
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                        if let note = item.filled("note") {
                            Text(verbatim: note)
                                .font(.caption)
                                .foregroundStyle(SUIColor.named(item.string("noteColor")) ?? Color.secondary)
                                .lineLimit(1)
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(.tertiarySystemFill)))
                }
                .buttonStyle(SUIPressStyle())
                .disabled(item.action() == nil)
            }
        }
        .padding(.horizontal, 16)
    }
}

struct SUIProgress: View {
    let node: SUINode

    var body: some View {
        let total = max(node.double("total") ?? 1, 0.0001)
        let value = min(max(node.double("value") ?? 0, 0), total)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(verbatim: node.text("label"))
                Spacer()
                Text(verbatim: node.text("detail")).foregroundStyle(.secondary).monospacedDigit()
            }
            .font(.subheadline)
            ProgressView(value: value, total: total)
                .tint(SUIColor.named(node.string("color")) ?? Color.accentColor)
        }
        .padding(.horizontal, 16)
    }
}

struct SUIChartPoint: Identifiable {
    let id: Int
    let x: String
    let y: Double
    let series: String
}

struct SUIChart: View {
    let node: SUINode

    private var points: [SUIChartPoint] {
        node.nodes("points").enumerated().map { index, point in
            SUIChartPoint(id: index, x: point.text("x"), y: point.double("y") ?? 0, series: point.text("series"))
        }
    }

    var body: some View {
        let data = points
        let many = Set(data.map(\.series)).count > 1
        VStack(alignment: .leading, spacing: 8) {
            if let title = node.filled("title") {
                Text(verbatim: title).font(.subheadline.weight(.semibold))
            }
            chart(data)
                .chartLegend(many ? .automatic : .hidden)
                .frame(height: CGFloat(min(max(node.double("height") ?? 200, 80), 500)))
        }
        .padding(.horizontal, 16)
    }

    @ViewBuilder private func chart(_ data: [SUIChartPoint]) -> some View {
        switch node.string("kind") {
        case "line":
            Chart(data) { point in
                LineMark(x: .value("x", point.x), y: .value("y", point.y))
                    .foregroundStyle(by: .value("series", point.series))
            }
        case "area":
            Chart(data) { point in
                AreaMark(x: .value("x", point.x), y: .value("y", point.y))
                    .foregroundStyle(by: .value("series", point.series))
            }
        case "points":
            Chart(data) { point in
                PointMark(x: .value("x", point.x), y: .value("y", point.y))
                    .foregroundStyle(by: .value("series", point.series))
            }
        default:
            Chart(data) { point in
                BarMark(x: .value("x", point.x), y: .value("y", point.y))
                    .foregroundStyle(by: .value("series", point.series))
            }
        }
    }
}

struct SUIMapPin: Identifiable {
    let id: Int
    let coordinate: CLLocationCoordinate2D
}

struct SUIMap: View {
    let node: SUINode
    @State private var region: MKCoordinateRegion

    init(node: SUINode) {
        self.node = node
        let pins = SUIMap.pins(node)
        let centre = CLLocationCoordinate2D(latitude: node.double("latitude") ?? pins.first?.coordinate.latitude ?? 0,
                                            longitude: node.double("longitude") ?? pins.first?.coordinate.longitude ?? 0)
        let span = min(max(node.double("span") ?? 0.05, 0.001), 90)
        _region = State(initialValue: MKCoordinateRegion(center: centre,
                                                         span: MKCoordinateSpan(latitudeDelta: span, longitudeDelta: span)))
    }

    private static func pins(_ node: SUINode) -> [SUIMapPin] {
        node.nodes("pins").enumerated().compactMap { index, pin in
            guard let latitude = pin.double("latitude"), let longitude = pin.double("longitude"),
                  abs(latitude) <= 90, abs(longitude) <= 180 else { return nil }
            return SUIMapPin(id: index, coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude))
        }
    }

    var body: some View {
        Map(coordinateRegion: $region, annotationItems: SUIMap.pins(node)) { pin in
            MapMarker(coordinate: pin.coordinate)
        }
        .frame(height: CGFloat(min(max(node.double("height") ?? 220, 100), 600)))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal, 16)
    }
}

// MARK: - Web and video

/// A web page inside a native screen, for the one thing the pieces cannot do.
struct SUIWebPiece: View {
    @EnvironmentObject private var session: SatchelNativeSession
    let node: SUINode

    var body: some View {
        SUIWebView(url: session.url(node.string("url")), html: node.filled("html"), base: session.base,
                   appId: session.appId)
            .frame(height: CGFloat(min(max(node.double("height") ?? 300, 60), 2000)))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(.horizontal, node.bool("edge") ? 0 : 16)
    }
}

struct SUIWebView: UIViewRepresentable {
    let url: URL?
    let html: String?
    let base: URL?
    var appId: String? = nil

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        if let appId { SatchelAppBridge.prepare(configuration, appId: appId) }
        let page = WKWebView(frame: .zero, configuration: configuration)
        page.isOpaque = false
        page.backgroundColor = .clear
        page.scrollView.backgroundColor = .clear
        if let html {
            page.loadHTMLString(html, baseURL: base)
        } else if let url {
            page.load(URLRequest(url: url))
        }
        return page
    }

    func updateUIView(_ page: WKWebView, context: Context) {}
}

struct SUIVideo: View {
    @EnvironmentObject private var session: SatchelNativeSession
    let node: SUINode
    @State private var player: AVPlayer?

    var body: some View {
        VideoPlayer(player: player)
            .aspectRatio(CGFloat(min(max(node.double("aspect") ?? 16.0 / 9.0, 0.4), 3)), contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(.horizontal, 16)
            .onAppear {
                if player == nil, let url = session.url(node.string("url")) {
                    player = AVPlayer(url: url)
                }
            }
            .onDisappear { player?.pause() }
    }
}

// MARK: - Inputs

/// The name beside an input.
struct SUIInputLabel: View {
    let node: SUINode

    var body: some View {
        HStack(spacing: 12) {
            if let icon = node.filled("icon") {
                Image(systemName: SUISymbol.safe(icon))
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Color.white)
                    .frame(width: 30, height: 30)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(SUIColor.named(node.string("color")) ?? Color.accentColor))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: node.text("label"))
                if let note = node.filled("note") {
                    Text(verbatim: note).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct SUIField: View {
    @EnvironmentObject private var screen: SUIScreenModel
    @Environment(\.suiRun) private var run
    let node: SUINode

    private var keyboard: UIKeyboardType {
        switch node.string("keyboard") {
        case "number": return .numberPad
        case "decimal": return .decimalPad
        case "email": return .emailAddress
        case "url": return .URL
        case "phone": return .phonePad
        default: return .default
        }
    }

    var body: some View {
        let labelled = node.filled("label") != nil
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            if let label = node.filled("label") {
                Text(verbatim: label)
            }
            input.multilineTextAlignment(labelled ? .trailing : .leading)
        }
    }

    @ViewBuilder private var input: some View {
        let binding = screen.textBinding(node)
        let hint = node.text("placeholder")
        if node.bool("secure") {
            SecureField(hint, text: binding)
        } else if node.bool("multiline") {
            TextField(hint, text: binding, axis: .vertical)
                .lineLimit(3...8)
        } else {
            TextField(hint, text: binding)
                .keyboardType(keyboard)
                .textInputAutocapitalization(node.bool("plain") ? .never : .sentences)
                .autocorrectionDisabled(node.bool("plain"))
                .submitLabel(.done)
                .onSubmit { run(node.action("submit")) }
        }
    }
}

struct SUIToggle: View {
    @EnvironmentObject private var screen: SUIScreenModel
    @Environment(\.suiRun) private var run
    let node: SUINode

    var body: some View {
        Toggle(isOn: screen.flagBinding(node) { run(node.action()) }) {
            SUIInputLabel(node: node)
        }
    }
}

struct SUIPickerPiece: View {
    @EnvironmentObject private var screen: SUIScreenModel
    @Environment(\.suiRun) private var run
    let node: SUINode

    private var selection: Binding<String> {
        let id = node.text("id")
        return Binding(get: { (screen.values[id] as? String) ?? node.text("value") },
                       set: {
                           screen.values[id] = $0
                           run(node.action())
                       })
    }

    var body: some View {
        if node.string("style") == "segmented" {
            picker.pickerStyle(.segmented)
        } else {
            picker.pickerStyle(.menu)
        }
    }

    private var picker: some View {
        Picker(selection: selection) {
            ForEach(Array(node.nodes("options").enumerated()), id: \.offset) { _, option in
                Text(verbatim: option.text("title")).tag(option.string("value") ?? option.text("title"))
            }
        } label: {
            SUIInputLabel(node: node)
        }
    }
}

struct SUISliderPiece: View {
    @EnvironmentObject private var screen: SUIScreenModel
    @Environment(\.suiRun) private var run
    let node: SUINode

    var body: some View {
        let low = node.double("min") ?? 0
        let high = max(node.double("max") ?? 100, low + 0.0001)
        let step = node.double("step") ?? 0
        let binding = screen.numberBinding(node)
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(verbatim: node.text("label"))
                Spacer()
                Text(verbatim: SUINumber.short(binding.wrappedValue) + node.text("unit"))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            if step > 0, step < high - low {
                Slider(value: binding, in: low...high, step: step, onEditingChanged: { editing in
                    if !editing { run(node.action()) }
                })
            } else {
                Slider(value: binding, in: low...high, onEditingChanged: { editing in
                    if !editing { run(node.action()) }
                })
            }
        }
    }
}

struct SUIStepperPiece: View {
    @EnvironmentObject private var screen: SUIScreenModel
    @Environment(\.suiRun) private var run
    let node: SUINode

    var body: some View {
        let low = node.double("min") ?? 0
        let high = max(node.double("max") ?? 100, low + 0.0001)
        let step = max(node.double("step") ?? 1, 0.0001)
        let binding = screen.numberBinding(node) { run(node.action()) }
        Stepper(value: binding, in: low...high, step: step) {
            HStack {
                Text(verbatim: node.text("label"))
                Spacer()
                Text(verbatim: SUINumber.short(binding.wrappedValue) + node.text("unit"))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
    }
}

enum SUINumber {
    static func short(_ value: Double) -> String {
        if value == value.rounded(), abs(value) < 1e12 { return String(Int(value)) }
        return String(format: "%.2f", value)
    }
}

enum SUIDates {
    static func read(_ text: String) -> Date? {
        if let full = ISO8601DateFormatter().date(from: text) { return full }
        let plain = DateFormatter()
        plain.locale = Locale(identifier: "en_US_POSIX")
        for format in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd", "HH:mm"] {
            plain.dateFormat = format
            if let found = plain.date(from: text) { return found }
        }
        return nil
    }

    static func write(_ date: Date) -> String {
        let plain = DateFormatter()
        plain.locale = Locale(identifier: "en_US_POSIX")
        plain.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return plain.string(from: date)
    }
}

struct SUIDatePiece: View {
    @EnvironmentObject private var screen: SUIScreenModel
    @Environment(\.suiRun) private var run
    let node: SUINode

    private var selection: Binding<Date> {
        let id = node.text("id")
        return Binding(get: { SUIDates.read((screen.values[id] as? String) ?? node.text("value")) ?? Date() },
                       set: {
                           screen.values[id] = SUIDates.write($0)
                           run(node.action())
                       })
    }

    private var parts: DatePickerComponents {
        switch node.string("mode") {
        case "time": return .hourAndMinute
        case "datetime": return [.date, .hourAndMinute]
        default: return .date
        }
    }

    var body: some View {
        DatePicker(selection: selection, displayedComponents: parts) {
            SUIInputLabel(node: node)
        }
    }
}

/// Choose a photo to send to the app. It is sent as a JPEG, base64 encoded.
struct SUIPhoto: View {
    @EnvironmentObject private var screen: SUIScreenModel
    @Environment(\.suiRun) private var run
    let node: SUINode
    @State private var item: PhotosPickerItem?
    @State private var preview: UIImage?

    var body: some View {
        PhotosPicker(selection: $item, matching: .images) {
            HStack {
                SUIInputLabel(node: node)
                Spacer()
                if let preview {
                    Image(uiImage: preview)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                } else {
                    Image(systemName: "photo.badge.plus").foregroundStyle(.secondary)
                }
            }
        }
        .onChange(of: item) { picked in
            guard let picked else { return }
            Task {
                guard let data = try? await picked.loadTransferable(type: Data.self),
                      let image = UIImage(data: data) else { return }
                let small = SUIPhoto.shrink(image, to: CGFloat(min(max(node.double("maxSize") ?? 1600, 200), 4000)))
                preview = small
                screen.values[node.text("id")] = small.jpegData(compressionQuality: 0.8)?.base64EncodedString() ?? ""
                run(node.action())
            }
        }
    }

    private static func shrink(_ image: UIImage, to longest: CGFloat) -> UIImage {
        let largest = max(image.size.width, image.size.height)
        guard largest > longest, largest > 0 else { return image }
        let scale = longest / largest
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}
