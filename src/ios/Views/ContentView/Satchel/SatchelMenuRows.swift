//
//  SatchelMenuRows.swift
//  Satchel
//
//  The rows at the top of the home list that lead to Projects, Artifacts and Usage.
//  Each row holds only the action channel (a class reference), never the
//  home screen itself: see FABActionChannel for why that matters.
//

import SwiftUI

struct SatchelMenuRow: View {
    let title: String
    let systemImage: String
    let action: FABActionChannel.Action
    let channel: FABActionChannel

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

    var body: some View {
        Section {
            Text(verbatim: "Satchel")
                .font(.system(size: 28, weight: .bold))
                .foregroundStyle(Color(UIColor.label))
                .frame(maxWidth: .infinity, alignment: .leading)
                .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 8, trailing: 16))
                .listRowSeparator(.hidden)
                .accessibilityAddTraits(.isHeader)
            SatchelMenuRow(title: "Projects", systemImage: "folder", action: .openProjects, channel: channel)
            SatchelMenuRow(title: "Artifacts", systemImage: "square.grid.2x2", action: .openArtifacts, channel: channel)
            SatchelMenuRow(title: "Usage", systemImage: "gauge.with.dots.needle.33percent", action: .openUsage, channel: channel)
        }
    }
}
