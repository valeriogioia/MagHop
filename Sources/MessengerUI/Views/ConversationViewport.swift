// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import SwiftUI

/// What the conversation shows of its content on iPhone and iPad, measured between the header
/// and the composer.
///
/// `ScrollGeometry.containerSize` already leaves out the content insets there, so the end is
/// measured from `visibleRect`, which spans the whole scroll view behind the bars.
struct ConversationViewport: Equatable {
    /// How far from the end new arrivals are still followed.
    static let followDistance: CGFloat = 44

    /// The height of the conversation.
    let contentHeight: CGFloat
    /// The scroll offset.
    let offset: CGFloat
    /// The height between the header and the composer (or the keyboard).
    let visibleHeight: CGFloat
    /// How much of the conversation is below the visible part; negative when it ends above.
    let distanceToEnd: CGFloat

    /// The viewport of a scroll view.
    init(_ geometry: ScrollGeometry) {
        self.init(
            contentHeight: geometry.contentSize.height, offset: geometry.contentOffset.y,
            insetTop: geometry.contentInsets.top, insetBottom: geometry.contentInsets.bottom,
            visibleRect: geometry.visibleRect
        )
    }

    /// The viewport for a content height, an offset, the insets of the header and the composer,
    /// and the part of the content the whole scroll view spans.
    init(contentHeight: CGFloat, offset: CGFloat, insetTop: CGFloat, insetBottom: CGFloat, visibleRect: CGRect) {
        self.contentHeight = contentHeight
        self.offset = offset
        visibleHeight = visibleRect.height - insetTop - insetBottom
        distanceToEnd = contentHeight + insetBottom - visibleRect.maxY
    }

    /// Whether the whole conversation is visible without scrolling.
    var contentFits: Bool {
        contentHeight <= visibleHeight
    }

    /// Whether the reader is at the end, given the viewport before the change. A message that
    /// arrives makes the content taller before it is followed: a reader who was at the end
    /// still counts as there.
    func isNearEnd(after previous: ConversationViewport, wasNearEnd: Bool) -> Bool {
        let grewInPlace = contentHeight > previous.contentHeight && offset == previous.offset && visibleHeight == previous.visibleHeight
        return (wasNearEnd && grewInPlace) || distanceToEnd <= Self.followDistance
    }

    /// Whether the keyboard or a taller composer took room from a reader at the end, who then
    /// keeps the latest message in view. A conversation that still fits stays where it is.
    func coversEnd(after previous: ConversationViewport) -> Bool {
        !contentFits && visibleHeight < previous.visibleHeight - 0.5 && previous.distanceToEnd <= Self.followDistance
    }

    /// Whether a conversation that was whole on screen no longer is because it grew, by a
    /// message, a transfer card or a longer receipt. The end is followed from here, since the
    /// message can be handled before or after its row has a height.
    func outgrows(_ previous: ConversationViewport) -> Bool {
        previous.contentFits && !contentFits && contentHeight > previous.contentHeight
    }
}

/// The rows at least half visible in the conversation. Not observed: scrolling never renders
/// the conversation again.
@MainActor
final class ConversationVisibleRows {
    /// The scroll ids of the rows.
    var ids: Set<AnyHashable> = []
}
