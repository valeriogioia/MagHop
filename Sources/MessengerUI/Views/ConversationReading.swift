// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import SwiftUI

/// Where a conversation is being read, to the point: the first message in view, how far its top
/// is from the top of the visible part, and whether the reader follows the end.
///
/// A change of width wraps the messages again, so an offset in the content means nothing after
/// it. This one is measured from a message, and goes with it.
struct ReadingPosition: Equatable {
    /// The scroll id of the first message in view.
    let id: AnyHashable
    /// Whether the reader was at the end, which is kept instead of the message.
    let isNearBottom: Bool
    /// The top of the message from the top of the visible part; negative when it starts above.
    var offset: CGFloat = 0
    /// The height of the message when it was measured; 0 when unknown.
    var height: CGFloat = 0

    /// The offset that keeps the same words at the top when the message is now `newHeight` tall:
    /// a message cut by the header keeps the share that was hidden, any other its distance.
    func offset(forHeight newHeight: CGFloat) -> CGFloat {
        guard offset < 0, height > 0, newHeight > 0 else { return offset }
        return offset * newHeight / height
    }

    /// The anchor that scrolls the message to its place. A scroll puts the point of the message at
    /// this share of its height on the point of the visible part at the same share.
    ///
    /// - Parameters:
    ///   - newHeight: The height of the message now; nil before its row exists, for a first scroll
    ///     that builds it.
    ///   - visibleHeight: The height between the header and the composer.
    func scrollAnchor(newHeight: CGFloat?, visibleHeight: CGFloat) -> UnitPoint {
        // A message as tall as the visible part has no such share.
        guard let newHeight, abs(visibleHeight - newHeight) >= 1 else { return .top }
        return UnitPoint(x: 0.5, y: offset(forHeight: newHeight) / (visibleHeight - newHeight))
    }
}

/// Follows the reading position of the conversation on screen, and holds it while a new width
/// (iPhone Duo opened, closed or folded; an iPad window resized) moves everything, or while the
/// latest message crosses the fold (iPhone Duo half open, with the keyboard). Not observed:
/// scrolling never renders the conversation again.
///
/// Rows report their place in the content, which scrolling does not change, so a scroll costs one
/// look at the rows built.
@MainActor
final class ConversationReading {
    /// The part of the content between the header and the composer.
    struct Viewport: Equatable {
        /// The top of the visible part, in the content.
        var top: CGFloat
        /// The width of the conversation.
        var width: CGFloat
        /// The height between the header and the composer.
        var height: CGFloat
        /// How much of the conversation is below the visible part.
        var distanceToEnd: CGFloat
        /// Whether the latest message is in the conversation, not below the fold of an iPhone Duo.
        var hasLatest = true
    }

    /// The latest position; the one before the change while it is held.
    private(set) var position: ReadingPosition?
    /// Whether a new width, or the latest message in its new place, is being laid out: the
    /// position waits, and nothing counts as seen.
    private(set) var isHeld = false
    /// The rows built, by scroll id, in the content.
    private var rows: [AnyHashable: CGRect] = [:]
    /// The visible part last reported.
    private var viewport: Viewport?

    /// The height of a row, if it is built.
    func height(of id: AnyHashable) -> CGFloat? {
        rows[id]?.height
    }

    /// The height between the header and the composer; 0 before the first layout.
    var visibleHeight: CGFloat {
        viewport?.height ?? 0
    }

    /// Whether the visible part last reported is not the end. A chat that just went to its end and
    /// still reads elsewhere missed the report of the end.
    var isAwayFromEnd: Bool {
        viewport.map { $0.distanceToEnd > ConversationViewport.followDistance } ?? false
    }

    /// Records where a row is.
    ///
    /// - Returns: true when its width starts a hold, which the caller ends with `release`.
    func place(_ id: AnyHashable, at frame: CGRect) -> Bool {
        let previous = rows.updateValue(frame, forKey: id)
        guard let previous, abs(previous.width - frame.width) > 0.5, !isHeld else {
            update()
            return false
        }
        return hold()
    }

    /// Forgets a row that is no longer built.
    func remove(_ id: AnyHashable) {
        rows[id] = nil
    }

    /// Records the visible part.
    ///
    /// - Returns: true when its width, or the latest message that came or went, starts or prolongs
    ///   a hold, which the caller ends with `release` once the conversation is laid out.
    func show(_ new: Viewport) -> Bool {
        let previous = viewport
        // A view on its way in or out has no size: nothing is read there.
        guard new.width > 0, new.height > 0 else { return false }
        viewport = new
        // The latest message moves the end away before its row has a height, so the reader's
        // place is the one before.
        if let previous, abs(previous.width - new.width) > 0.5 || previous.hasLatest != new.hasLatest {
            return hold()
        }
        update()
        return false
    }

    /// Ends a hold: positions are followed again from what is on screen.
    func release() {
        isHeld = false
        update()
    }

    /// Starts or prolongs a hold, if there is a position to keep.
    private func hold() -> Bool {
        guard position != nil else { return false }
        isHeld = true
        return true
    }

    /// Reads the position from the rows and the visible part.
    private func update() {
        guard !isHeld, let viewport else { return }
        var first: (key: AnyHashable, value: CGRect)?
        for row in rows where row.value.maxY > viewport.top + 0.5 && row.value.minY < first?.value.minY ?? .infinity {
            first = row
        }
        guard let first else { return }
        position = ReadingPosition(
            id: first.key, isNearBottom: viewport.distanceToEnd <= ConversationViewport.followDistance,
            offset: first.value.minY - viewport.top, height: first.value.height
        )
    }
}

extension ConversationReading.Viewport {
    /// The visible part of a scroll view that shows the latest message or leaves it out.
    init(_ geometry: ScrollGeometry, hasLatest: Bool) {
        let viewport = ConversationViewport(geometry)
        self.init(
            top: geometry.visibleRect.minY + geometry.contentInsets.top, width: geometry.containerSize.width,
            height: viewport.visibleHeight, distanceToEnd: viewport.distanceToEnd, hasLatest: hasLatest
        )
    }
}

extension View {
    /// Reports a row of the conversation to `reading`; nil, on iPhone and on the Mac, reports
    /// nothing.
    func readingRow(_ id: AnyHashable, in reading: ConversationReading?, changed: @escaping () -> Void) -> some View {
        onGeometryChange(for: CGRect.self) { proxy in
            reading == nil ? .zero : proxy.frame(in: .named(ConversationReading.space))
        } action: { frame in
            if reading?.place(id, at: frame) == true { changed() }
        }
        .onDisappear {
            reading?.remove(id)
        }
    }

    /// Reports the visible part of the conversation to `reading`, and calls `changed` when a new
    /// width, or the latest message that comes or goes (`hasLatest`), starts to move the messages;
    /// nil, on iPhone and on the Mac, reports nothing.
    func readingViewport(
        _ reading: ConversationReading?, hasLatest: Bool, changed: @escaping () -> Void, moved: @escaping () -> Void
    ) -> some View {
        modifier(ReadingViewportTracking(reading: reading, hasLatest: hasLatest, changed: changed, moved: moved))
    }
}

/// Applies `readingViewport(_:hasLatest:changed:moved:)`.
private struct ReadingViewportTracking: ViewModifier {
    let reading: ConversationReading?
    let hasLatest: Bool
    let changed: () -> Void
    let moved: () -> Void
    /// Which reports count: all, except in tests.
    @Environment(\.takesReadingReport) private var takesReport

    /// The conversation with the observer of its visible part.
    func body(content: Content) -> some View {
        content.onScrollGeometryChange(for: ConversationReading.Viewport?.self) { geometry in
            reading == nil ? nil : ConversationReading.Viewport(geometry, hasLatest: hasLatest)
        } action: { _, viewport in
            guard let reading, let viewport, takesReport?(viewport) != false else { return }
            if reading.show(viewport) { changed() }
            if !reading.isHeld { moved() }
        }
    }
}

extension EnvironmentValues {
    /// Whether the reading position takes a report of the visible part; nil in the app, where it
    /// takes all. A test loses one here, as SwiftUI does on a busy device.
    @Entry var takesReadingReport: (@MainActor (ConversationReading.Viewport) -> Bool)?
}

extension ConversationReading {
    /// The coordinate space of the content, which scrolling does not move.
    nonisolated static let space = "conversation-content"
}
