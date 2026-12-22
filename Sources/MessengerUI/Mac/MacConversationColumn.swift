// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import SwiftUI

/// The one column of a Mac conversation, shared by the messages, the composer and everything
/// above it (desktop.css `.mac-flow` and `.mac-compose`): centered, up to 820 pt wide, with side
/// margins of 4% of the conversation's width between 18 and 38 pt.
///
/// A layout, not a measured width kept in state, so that the content has its final width in the
/// first pass and never reflows under the reader.
struct MacConversationColumn: Layout {
    /// The space left free before the content, for what stands above the message field; none in
    /// a narrow conversation.
    var leadingInset: CGFloat = 0

    /// The side margin in a conversation of `width` points, in whole points so that outlines
    /// stay sharp.
    static func margin(in width: CGFloat) -> CGFloat {
        min(max(18, (width * 0.04).rounded()), 38)
    }

    /// Where the content starts and how wide it is in a conversation of `width` points.
    static func content(in width: CGFloat, leadingInset: CGFloat = 0) -> (x: CGFloat, width: CGFloat) {
        let column = min(width, MacLayout.readingColumn)
        let margin = margin(in: width)
        let inset = width > MacLayout.narrowConversation ? leadingInset : 0
        return ((width - column) / 2 + margin + inset, max(0, column - 2 * margin - inset))
    }

    /// The full width offered, and the content's height in its column.
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: MacLayout.conversationMinimum, height: 0)).width
        let content = ProposedViewSize(width: Self.content(in: width, leadingInset: leadingInset).width, height: proposal.height)
        return CGSize(width: width, height: subviews.map { $0.sizeThatFits(content).height }.max() ?? 0)
    }

    /// Puts the content in its column.
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let content = Self.content(in: bounds.width, leadingInset: leadingInset)
        for subview in subviews {
            subview.place(
                at: CGPoint(x: bounds.minX + content.x, y: bounds.minY),
                proposal: ProposedViewSize(width: content.width, height: proposal.height)
            )
        }
    }
}
#endif
