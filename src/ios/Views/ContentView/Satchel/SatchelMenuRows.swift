//
//  SatchelMenuRows.swift
//  Satchel
//
//  The rows at the top of the home list that lead to Projects, Artifacts and Usage.
//  Each row holds only the action channel (a class reference), never the
//  home screen itself: see FABActionChannel for why that matters.
//

import SwiftUI
import UIKit

struct SatchelMenuRow: View {
    let title: String
    let systemImage: String
    let action: FABActionChannel.Action
    let channel: FABActionChannel
    /// A short value shown before the chevron, such as "42%".
    var detail: String? = nil
    /// Sound is coming from here. Shown as moving bars; tapping them pauses it.
    var sound: Bool = false
    var onQuiet: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 10) {
            Button {
                channel.send(action)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: systemImage)
                        .font(.system(size: 17))
                        .foregroundStyle(Color(UIColor.secondaryLabel))
                        .frame(width: 26)
                    Text(verbatim: title)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(Color(UIColor.label))
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if sound {
                Button {
                    SatchelHaptics.tap()
                    onQuiet?()
                } label: {
                    HStack(spacing: 6) {
                        SatchelSoundBars()
                        Image(systemName: "pause.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: "Pause sound in " + title))
            }
            Button {
                channel.send(action)
            } label: {
                HStack(spacing: 12) {
                    if let detail {
                        Text(verbatim: detail)
                            .font(.system(size: 14))
                            .monospacedDigit()
                            .foregroundStyle(Color(UIColor.secondaryLabel))
                    }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color(UIColor.tertiaryLabel))
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHidden(true)
        }
        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
        .listRowSeparator(.hidden)
        // The list draws its own background in 1.16; rows sit on it, not on black.
        .listRowBackground(Color.clear)
    }
}

struct SatchelMenuSection: View {
    let channel: FABActionChannel
    @ObservedObject private var usage = SatchelUsageSummary.shared
    @ObservedObject private var apps = SatchelAppStore.shared
    @ObservedObject private var sound = SatchelSound.shared

    /// The rows used less often sit under "More". The choice is kept.
    @AppStorage("satchel.menu.showsMore") private var showsMore = false

    var body: some View {
        Section {
            // The three on top carry what is live: running apps and sound.
            SatchelMenuRow(title: "Apps", systemImage: "app.badge", action: .openApps, channel: channel,
                           detail: apps.runningCount > 0 ? "\(apps.runningCount) running" : nil,
                           sound: !sound.apps.isEmpty,
                           onQuiet: { SatchelBackgroundAudio.shared.quiet(apps: true) })
            SatchelMenuRow(title: "Browser", systemImage: "globe", action: .openBrowser, channel: channel,
                           sound: sound.browser,
                           onQuiet: { SatchelBackgroundAudio.shared.quiet(apps: false) })
            SatchelMenuRow(title: "Projects", systemImage: "folder", action: .openProjects, channel: channel)
            if showsMore {
                SatchelMenuRow(title: "Artifacts", systemImage: "square.grid.2x2", action: .openArtifacts, channel: channel)
                SatchelMenuRow(title: "Terminal", systemImage: "terminal", action: .openTerminal, channel: channel)
                SatchelMenuRow(title: "Usage", systemImage: "gauge.with.dots.needle.33percent", action: .openUsage, channel: channel,
                               detail: usage.highestPercent.map { "\($0)%" })
                    .onAppear { usage.refreshIfStale() }
            }
            Button {
                SatchelHaptics.tap()
                withAnimation(.easeInOut(duration: 0.2)) { showsMore.toggle() }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 17))
                        .foregroundStyle(Color(UIColor.secondaryLabel))
                        .frame(width: 26)
                    Text(showsMore ? "Less" : "More")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(Color(UIColor.secondaryLabel))
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color(UIColor.tertiaryLabel))
                        .rotationEffect(.degrees(showsMore ? 180 : 0))
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
            .listRowSeparator(.hidden)
        // The list draws its own background in 1.16; rows sit on it, not on black.
        .listRowBackground(Color.clear)
            .accessibilityHint(Text(showsMore ? "Hides Artifacts, Terminal and Usage" : "Shows Artifacts, Terminal and Usage"))
        }
    }
}
