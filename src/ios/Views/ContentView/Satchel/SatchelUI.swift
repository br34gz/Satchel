//
//  SatchelUI.swift
//  Satchel
//
//  Switches for the places where Satchel's interface departs from upstream
//  OpenMinis. Kept in one file so a merge from upstream shows clearly what
//  Satchel turned off, and so each change is one flag away from upstream's
//  behaviour.
//

import SwiftUI
import UIKit

enum SatchelUI {
    /// The "icon + agent name" row above each assistant reply.
    static let showsAssistantHeader = false
    /// The category icon at the leading edge of each chat row in the sidebar.
    static let showsSessionIcons = false
    /// The model name / provider rows under the chat title. Off: the model
    /// picker sits in the composer instead.
    static let showsModelInChatTitle = false
    /// The status strip above the composer that repeated the current tool
    /// step, with its live preview tile. Off: the step shows in the chat.
    static let showsFloatingToolBar = false
    /// A card under a reply for each file it links to.
    static let showsArtifactCards = true
    /// The thinking level pill beside the composer's model chip.
    static let showsThinkingPillInComposer = false
    /// The "/" button in the composer. Typing "/" opens the menu regardless.
    static let showsSlashButton = false
    /// iPhone navigation: the chat is the main screen and the chat list
    /// slides over it from the left, leaving the chat's edge visible. Off:
    /// upstream's list-then-push navigation.
    static let usesDrawer = true
    /// The "1 hr ago" time at the trailing edge of each chat row.
    static let showsChatRowDate = false
    /// The last-message line under a chat's title. Off: the row is the title
    /// alone. A search result still shows the text that matched.
    static let showsChatRowPreview = false
    /// Corner radius of the chat list panel's trailing edge.
    static let panelCornerRadius: CGFloat = 38
    /// Choose models from a pinned list in the user's order, and start new
    /// chats on the last model used, instead of working through model groups.
    static let usesPinnedModels = true
    /// Keep the "<Model> is working" line under a reply for as long as the
    /// reply is in progress, so the text above it holds still.
    static let keepsWorkingLine = true
    /// While a reply is in progress, hold back a one-line remark written
    /// after a step until it is known what it is: the next step turns it into
    /// a working note, a second line makes it the answer. Shown at once it
    /// flashed up and vanished.
    static let holdsBackRemarks = true
    /// Replies set in the system serif. A setting (Chat > Reading Font), read
    /// once at launch: text already laid out keeps the font it was measured in.
    static let serifRepliesKey = "satchel.serifReplies"
    static let usesSerifReplies = (UserDefaults.standard.object(forKey: serifRepliesKey) as? Bool) ?? true
    /// The app's name and greetings, in the system serif.
    static func wordmarkFont(size: CGFloat) -> Font {
        .system(size: size, weight: .semibold, design: .serif)
    }
    /// Copy and Share buttons under each finished reply.
    static let showsReplyActions = true
    /// Tool steps as plain muted rows (icon, title, time) and not filled pills.
    static let usesPlainStepRows = true
    /// The typeface for step lines: rounded, so they read as the app's
    /// working notes and not as part of the reply.
    static let stepFont = Font.subheadline
    /// Chats filed in a project are left out of the main chat list.
    static let hidesProjectChatsInList = true
    /// "Move to Project" in a chat's long-press menu. Off: Chat Details moves it.
    static let showsMoveToProjectInChatMenu = false
    /// The description field and "AI Suggest" when creating a project. They
    /// only serve automatic filing, which Satchel leaves off.
    static let showsProjectAutoFilingControls = false
    /// The alternate app icons are still the original project's artwork.
    static let showsAlternateAppIcons = false
    /// Settings > About > Developer Items: sync forcing and other tools for
    /// finding faults, kept out of the everyday menus.
    static let developerItemsKey = "satchel.developerItems"
    static var showsDeveloperItems: Bool { UserDefaults.standard.bool(forKey: developerItemsKey) }
    /// "Keep Screen On" and "Use Screen Saver" in each chat's menu. Off: the
    /// app-wide Keep Screen Awake setting covers it.
    static let showsPerChatScreenControls = false
}

/// A slow fade in and out while `active`, for the step that is running.
struct SatchelPulse: ViewModifier {
    let active: Bool
    @State private var dimmed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(active && dimmed ? 0.4 : 1)
            .onAppear { update() }
            .onChange(of: active) { _ in update() }
    }

    private func update() {
        guard active, !reduceMotion else {
            withAnimation(.easeOut(duration: 0.2)) { dimmed = false }
            return
        }
        dimmed = false
        withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
            dimmed = true
        }
    }
}

/// The short name shown while a reply is being produced: "Muse is working".
/// It is the first word of the model's display name, which in practice names
/// the model family ("Muse Ember 1.1 Free" -> "Muse"). Main thread only.
enum SatchelWorkingName {
    private(set) static var current = "Satchel"

    static func note(modelName: String) {
        current = shortName(for: modelName)
    }

    static func shortName(for modelName: String) -> String {
        let separators = CharacterSet(charactersIn: " -_/:")
        guard let first = modelName.components(separatedBy: separators).first(where: { !$0.isEmpty }) else {
            return "Satchel"
        }
        // "gpt" -> "GPT"; "claude" -> "Claude"; "DeepSeek" stays as written.
        if first.count <= 3 { return first.uppercased() }
        if first == first.lowercased() { return first.prefix(1).uppercased() + first.dropFirst() }
        return first
    }
}

/// The marker at the leading edge of a step row: a dot, with a short line
/// below it that points at the next step.
struct SatchelStepMarker: View {
    let color: Color

    var body: some View {
        ZStack(alignment: .top) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
                .padding(.top, 15)
            Rectangle()
                .fill(Color(UIColor.separator))
                .frame(width: 1, height: 10)
                .padding(.top, 26)
        }
        .frame(width: 14, height: 36, alignment: .top)
        .accessibilityHidden(true)
    }
}


// MARK: - Working mark

/// The "this chat is working" mark for a chat row: the outline of a small
/// rounded square, like the satchel's clasp, with a bright stroke running
/// round it. Driven by the clock rather than a repeating animation, so it
/// keeps moving in a reused list row. Still when Reduce Motion is on.
struct SatchelWorkingMark: View {
    var size: CGFloat = 16
    var color: Color = .accentColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if reduceMotion {
                mark(phase: 0.1)
            } else {
                TimelineView(.animation) { context in
                    let t = context.date.timeIntervalSinceReferenceDate
                    mark(phase: (t / 1.4).truncatingRemainder(dividingBy: 1))
                }
            }
        }
        .frame(width: size, height: size)
    }

    private func mark(phase: Double) -> some View {
        let line = max(1.5, size * 0.125)
        return ZStack {
            SatchelClaspRun(phase: 0, length: 1)
                .stroke(color.opacity(0.22), style: StrokeStyle(lineWidth: line))
            SatchelClaspRun(phase: phase, length: 0.34)
                .stroke(color, style: StrokeStyle(lineWidth: line, lineCap: .round))
        }
        .padding(line / 2)
    }
}

/// Part of a rounded square's outline: `length` of it, starting `phase` of the
/// way round, wrapping past the start.
private struct SatchelClaspRun: Shape {
    var phase: Double
    var length: Double

    func path(in rect: CGRect) -> Path {
        let radius = min(rect.width, rect.height) * 0.32
        let outline = Path(roundedRect: rect, cornerRadius: radius, style: .continuous)
        guard length < 1 else { return outline }
        let end = phase + length
        if end <= 1 { return outline.trimmedPath(from: phase, to: end) }
        var path = outline.trimmedPath(from: phase, to: 1)
        path.addPath(outline.trimmedPath(from: 0, to: end - 1))
        return path
    }
}


// MARK: - Chat list panel

/// A rectangle whose two trailing corners are rounded.
struct SatchelPanelShape: Shape {
    var radius: CGFloat

    func path(in rect: CGRect) -> Path {
        let r = min(radius, rect.width / 2, rect.height / 2)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        path.addArc(center: CGPoint(x: rect.maxX - r, y: rect.minY + r), radius: r,
                    startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        path.addArc(center: CGPoint(x: rect.maxX - r, y: rect.maxY - r), radius: r,
                    startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// Just the trailing edge of `SatchelPanelShape`: down the side and round both
/// corners, so a stroke draws no line along the top, bottom or leading edge.
struct SatchelPanelEdge: Shape {
    var radius: CGFloat

    func path(in rect: CGRect) -> Path {
        let inset: CGFloat = 0.5
        let maxX = rect.maxX - inset
        let r = min(radius, rect.width / 2, rect.height / 2)
        var path = Path()
        path.move(to: CGPoint(x: maxX - r, y: rect.minY + inset))
        path.addArc(center: CGPoint(x: maxX - r, y: rect.minY + inset + r), radius: r,
                    startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
        path.addLine(to: CGPoint(x: maxX, y: rect.maxY - inset - r))
        path.addArc(center: CGPoint(x: maxX - r, y: rect.maxY - inset - r), radius: r,
                    startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        return path
    }
}


// MARK: - Tools

/// A tool that takes the chat's place on screen: opened from the list, shown
/// full size, with the list's menu button at its top-left like a chat.
enum SatchelTool: String {
    case terminal, browser

    /// Tools open in the chat area on iPhone. iPad keeps its sheets.
    static var opensInChatArea: Bool {
        SatchelUI.usesDrawer && UIDevice.current.userInterfaceIdiom == .phone
    }
}


// MARK: - Haptics

enum SatchelHaptics {
    /// A light tap for a small, deliberate action: sending, opening the list.
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    /// A reply finished.
    static func done() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    /// A firmer tap: something took hold (pull to refresh let go, a tab closed).
    static func firm() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
    /// The lightest tick, for moving between choices.
    static func tick() { UISelectionFeedbackGenerator().selectionChanged() }
    /// The user is needed: a model has stopped to ask before going on.
    static func attention() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
    /// Something did not work.
    static func failed() { UINotificationFeedbackGenerator().notificationOccurred(.error) }
}

// MARK: - Empty chat

/// What a new chat shows above the composer: a greeting and a few starting
/// points. Tapping one fills the composer; nothing is sent until the user does.
struct SatchelEmptyChat: View {
    let onPick: (String) -> Void

    private static let starters: [(title: String, symbol: String, prompt: String)] = [
        ("Build an app", "app.badge", "Build me an app that "),
        ("Research a topic", "magnifyingglass", "Research this and give me a short summary with sources: "),
        ("Work on a file", "doc.text", "I'm attaching a file. Please "),
        ("Write and run a script", "terminal", "Write a script that "),
    ]

    private var greeting: String {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<12: return "Good morning"
        case 12..<18: return "Good afternoon"
        default: return "Good evening"
        }
    }

    var body: some View {
        VStack(spacing: 22) {
            Text(verbatim: greeting)
                .font(SatchelUI.wordmarkFont(size: 30))
                .foregroundStyle(Color(UIColor.label))
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(Self.starters, id: \.title) { starter in
                    Button {
                        SatchelHaptics.tap()
                        onPick(starter.prompt)
                    } label: {
                        VStack(alignment: .leading, spacing: 10) {
                            Image(systemName: starter.symbol)
                                .font(.system(size: 20))
                                .foregroundStyle(SatchelStyle.accent)
                            Text(verbatim: starter.title)
                                .font(SatchelStyle.detail.weight(.medium))
                                .foregroundStyle(SatchelStyle.text)
                                .multilineTextAlignment(.leading)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color(UIColor.secondarySystemBackground))
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: 300)
        }
        .padding(.horizontal, 24)
    }
}
