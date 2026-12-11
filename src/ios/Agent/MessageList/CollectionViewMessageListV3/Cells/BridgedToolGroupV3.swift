//
//  BridgedToolGroupV3.swift
//  Minis - V3 chat message list (Agent/MessageList/CollectionViewMessageListV3)
//
//  Cell content for a folded run of tool calls ("Ran N tools", ToolGroupRowView);
//  expanding / collapsing is handled by +ToolFolding. Hosted by ToolGroupCellV3.
//
//  File map and split rules: CollectionViewMessageListV3.swift (this folder).
//

import SwiftUI
import UIKit
import Combine
import UniformTypeIdentifiers

/// [T-fold-consecutive-tools] Cell content for a `.toolGroup` row: the
/// folded-run summary line, laid out with the same width cap and gutter as
/// the block cells so it lines up with the capsules it stands in for.
struct BridgedToolGroupV3: View {
    @ObservedObject var message: ChatMessage
    /// [Satchel] Says whether this message is the one being produced, so the
    /// row's time can count up while it is.
    @ObservedObject var bridge: CellStateBridgeV2
    let firstBlockId: UUID
    let group: ToolFoldPlanner.Group
    let duration: TimeInterval?
    let isExpanded: Bool
    var maxWidth: CGFloat
    /// When `duration` last changed (a step finished), or the row appeared.
    @State private var liveAnchor = Date()

    /// The run this row stands for is still open: its message is being
    /// produced and no multi-line text (which ends a run) follows it.
    private var isLiveRun: Bool {
        guard bridge.isActiveMessage else { return false }
        let blocks = message.blocks
        let next = group.range.upperBound + 1
        guard next <= blocks.count else { return false }
        return !blocks[next...].contains { block in
            guard case .text = block.kind else { return false }
            return block.content.contains(where: { !$0.isWhitespace })
                && !ToolFoldPlanner.isSingleLine(block.content)
        }
    }

    var body: some View {
        ToolGroupRowView(
            firstBlockId: firstBlockId,
            toolCount: group.toolCount,
            failedCount: group.failedCount,
            cancelledCount: group.cancelledCount,
            duration: duration,
            liveSince: isLiveRun ? liveAnchor : nil,
            isExpanded: isExpanded
        )
        .onChange(of: duration) { _ in liveAnchor = Date() }
        .frame(maxWidth: maxWidth > 0 ? maxWidth : nil, alignment: .leading)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
        .opacity(message.isCompactedHistory ? 0.5 : 1.0)
        .accessibilityIdentifier("assistantToolGroup")
    }
}
