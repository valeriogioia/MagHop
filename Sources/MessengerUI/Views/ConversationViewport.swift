// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import SwiftUI

/// What the conversation shows of its content, measured between the header and the composer.
///
/// `ScrollGeometry.containerSize` already leaves out the content insets, so the end is
/// measured from `visibleRect`, which spans the whole scroll view behind the bars.
struct ConversationViewport: Equatable {
    /// How far from the end new arrivals are still followed.
    static let followDistance: CGFloat = 44
    /// How far below the visible part the conversation ends when it is at its end: the 12 pt of
    /// margin, more or less a little.
    static let endDistances: ClosedRange<CGFloat> = -2...14

    /// The height of the conversation.
    let contentHeight: CGFloat
    /// The scroll offset.
    let offset: CGFloat
    /// The top of the visible part, below the header, in the content.
    let top: CGFloat
    /// The height between the header and the composer (or the keyboard).
    let visibleHeight: CGFloat
    /// How much of the conversation is below the visible part; negative when it ends above.
    let distanceToEnd: CGFloat
    /// How far the conversation is moved to the side; 0 where it belongs.
    let sideways: CGFloat

    /// The viewport of a scroll view.
    init(_ geometry: ScrollGeometry) {
        self.init(
            contentHeight: geometry.contentSize.height, offset: geometry.contentOffset.y,
            insetTop: geometry.contentInsets.top, insetBottom: geometry.contentInsets.bottom,
            visibleRect: geometry.visibleRect, sideways: geometry.contentOffset.x + geometry.contentInsets.leading
        )
    }

    /// The viewport for a content height, an offset, the insets of the header and the composer,
    /// the part of the content the whole scroll view spans, and how far it is moved to the side.
    init(contentHeight: CGFloat, offset: CGFloat, insetTop: CGFloat, insetBottom: CGFloat, visibleRect: CGRect, sideways: CGFloat = 0) {
        self.contentHeight = contentHeight
        self.offset = offset
        top = visibleRect.minY + insetTop
        visibleHeight = visibleRect.height - insetTop - insetBottom
        distanceToEnd = contentHeight + insetBottom - visibleRect.maxY
        self.sideways = sideways
    }

    /// Whether the whole conversation is visible without scrolling.
    var contentFits: Bool {
        contentHeight <= visibleHeight
    }

    /// Whether the conversation ends where it belongs, just above the composer, with nothing of
    /// the latest message covered. A scroll to the end leaves the 12 pt of margin below it out of
    /// sight. One that went past the end, as when rows turn out shorter than estimated, or to the
    /// side is not there; a conversation that fits has no other place.
    var isAtEnd: Bool {
        contentFits || (Self.endDistances.contains(distanceToEnd) && abs(sideways) < 1)
    }

    /// Whether the reader is at the end, given the viewport before the change. A message that
    /// arrives makes the content taller before it is followed: a reader who was at the end
    /// still counts as there.
    func isNearEnd(after previous: ConversationViewport, wasNearEnd: Bool) -> Bool {
        let grewInPlace = contentHeight > previous.contentHeight && offset == previous.offset && visibleHeight == previous.visibleHeight
        return (wasNearEnd && grewInPlace) || distanceToEnd <= Self.followDistance
    }

    /// Whether the end went further away although nobody scrolled: a message arrived, or the composer
    /// or the keyboard took room. What follows the end does so right after this is reported.
    func pushesEndAway(after previous: ConversationViewport) -> Bool {
        offset == previous.offset && distanceToEnd > previous.distanceToEnd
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

extension EnvironmentValues {
    /// Whether the conversation takes a report of its viewport; nil in the app, where it takes
    /// all. A test loses one here, as SwiftUI does on a busy device.
    @Entry var takesViewportReport: (@MainActor (ConversationViewport) -> Bool)?
    /// Told whenever Jump to latest message comes or goes; nil in the app. A test sees here also what
    /// shows for a moment only.
    @Entry var jumpToLatestChanged: (@MainActor (_ isShown: Bool) -> Void)?
}

/// The rows at least half visible in the conversation, and the message of a jump. Not observed:
/// scrolling never renders the conversation again.
@MainActor
final class ConversationVisibleRows {
    /// The scroll ids of the rows at least half visible; empty on the Mac.
    var ids: Set<AnyHashable> = []
    /// The message of the last jump and where its row is in the content; nil while the row is not
    /// built.
    var revealed: (message: UUID, frame: CGRect)?
    /// The visible part last reported.
    var viewport: ConversationViewport?
    /// Until when the conversation counts as being at its end, because a scroll takes it there.
    private var headsToEndUntil = Date.distantPast

    /// Whether a scroll to the end is under way: messages that arrive meanwhile are followed.
    var headsToEnd: Bool {
        Date() < headsToEndUntil
    }

    /// Records a scroll to the end, which takes less than a second.
    func startsToEnd() {
        headsToEndUntil = Date().addingTimeInterval(1)
    }

    /// Records that the reader, or a jump to a message, takes the conversation elsewhere.
    func leavesEnd() {
        headsToEndUntil = .distantPast
    }

    /// Whether a message is whole between the header and the composer, or fills the space.
    func shows(_ message: UUID) -> Bool {
        guard let revealed, revealed.message == message, let viewport else { return false }
        let frame = revealed.frame
        let visible = min(frame.maxY, viewport.top + viewport.visibleHeight) - max(frame.minY, viewport.top)
        return visible >= min(frame.height, viewport.visibleHeight) - 1
    }
}

/// Measures the row of the message of a jump, from behind it, while the jump settles. One view for
/// one row: SwiftUI works out the frame again for each scroll step, too much for every row.
struct RevealProbe: View {
    /// The message of the row.
    let message: UUID
    /// Where the frame is kept.
    let rows: ConversationVisibleRows

    /// An empty view with the size of the row.
    var body: some View {
        Color.clear
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(ConversationReading.space)) } action: { frame in
                rows.revealed = (message, frame)
            }
            .onDisappear {
                if rows.revealed?.message == message {
                    rows.revealed = nil
                }
            }
    }
}
