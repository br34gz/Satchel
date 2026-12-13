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

    var body: some View {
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
        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
        .listRowSeparator(.hidden)
    }
}

struct SatchelMenuSection: View {
    let channel: FABActionChannel
    @ObservedObject private var usage = SatchelUsageSummary.shared
    @ObservedObject private var apps = SatchelAppStore.shared

    var body: some View {
        Section {
            SatchelMenuRow(title: "Projects", systemImage: "folder", action: .openProjects, channel: channel)
            SatchelMenuRow(title: "Artifacts", systemImage: "square.grid.2x2", action: .openArtifacts, channel: channel)
            SatchelMenuRow(title: "Apps", systemImage: "app.badge", action: .openApps, channel: channel,
                           detail: apps.runningCount > 0 ? "\(apps.runningCount) running" : nil)
            SatchelMenuRow(title: "Usage", systemImage: "gauge.with.dots.needle.33percent", action: .openUsage, channel: channel,
                           detail: usage.highestPercent.map { "\($0)%" })
                .onAppear { usage.refreshIfStale() }
            SatchelMenuRow(title: "Terminal", systemImage: "terminal", action: .openTerminal, channel: channel)
            SatchelMenuRow(title: "Browser", systemImage: "globe", action: .openBrowser, channel: channel)
        }
    }
}
