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
    /// Whether the message goes to the middle, as an opened search result does.
    var isCentered = false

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
    /// The position before rows moved in the content, or the height changed, and when. A device that
    /// opens or folds reports these first, with the old width and rows in places that are only
    /// estimated, and the new width right after.
    private var beforeLayout: (position: ReadingPosition, changed: Date)?
    /// How soon after them a new width belongs to the same change, also on a busy device.
    private static let changeTime: TimeInterval = 0.5
    /// Since when the conversation is on its way to where it opens: the scroll arrives only once the
    /// rows are built, and what is on screen before that was never read. nil once it arrived.
    private var opensSince: Date?
    /// Whether the visible part last reported shows the place where the conversation opens.
    private(set) var showsOpening = false
    /// How many rows and visible parts were reported: it grows only while the device lays out.
    private(set) var reports = 0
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
        reports += 1
        let previous = rows.updateValue(frame, forKey: id)
        guard let previous, abs(previous.width - frame.width) > 0.5, !isHeld else {
            if let previous, abs(previous.minY - frame.minY) > 0.5 || abs(previous.height - frame.height) > 0.5 { keepBeforeLayout() }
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
        reports += 1
        // The latest message moves the end away before its row has a height, so the reader's
        // place is the one before.
        if let previous, abs(previous.width - new.width) > 0.5 || previous.hasLatest != new.hasLatest {
            return hold()
        }
        if let previous, abs(previous.height - new.height) > 0.5 { keepBeforeLayout() }
        update()
        return false
    }

    /// The position before rows moved or the height changed, while a new width can still belong to it.
    private var latestBeforeLayout: ReadingPosition? {
        beforeLayout.flatMap { Date().timeIntervalSince($0.changed) < Self.changeTime ? $0.position : nil }
    }

    /// Keeps the position from before the first of these changes.
    private func keepBeforeLayout() {
        guard !isHeld, let position, latestBeforeLayout == nil else { return }
        beforeLayout = (position, Date())
    }

    /// Whether the conversation is on its way to where it opens: for a second, while its rows settle,
    /// and on a busy device until it shows that place, however long that takes, or until `arrive`.
    var isOpening: Bool {
        guard let opensSince else { return false }
        return !showsOpening || Date().timeIntervalSince(opensSince) < 1
    }

    /// Records where the conversation opens, before its scroll arrives. This stays the position until
    /// it arrived, or until the reader takes over (`arrive`).
    func open(at opening: ReadingPosition) {
        position = opening
        showsOpening = false
        opensSince = Date()
    }

    /// Ends the opening, because it arrived, cannot arrive, or the reader scrolls: the position is
    /// what is on screen.
    func arrive() {
        opensSince = nil
        beforeLayout = nil
        update()
    }

    /// Ends a hold: positions are followed again from what is on screen.
    func release() {
        isHeld = false
        update()
    }

    /// Starts or prolongs a hold, if there is a position to keep.
    private func hold() -> Bool {
        guard position != nil else { return false }
        if !isHeld, let latestBeforeLayout { position = latestBeforeLayout }
        beforeLayout = nil
        isHeld = true
        return true
    }

    /// Whether the visible part shows a position. A conversation without rows is at its end too, and
    /// is still reported like that when its first rows come: the end counts only with every row above it.
    /// A position that was read before, in another layout, counts only with the same words at the top,
    /// as far as the conversation goes: a first scroll knows no height yet and shows the message whole.
    private func shows(_ position: ReadingPosition, in viewport: Viewport) -> Bool {
        guard position.isNearBottom else {
            guard let row = rows[position.id] else { return false }
            guard row.maxY > viewport.top, row.minY < viewport.top + viewport.height else { return false }
            let miss = row.minY - viewport.top - position.offset(forHeight: row.height)
            // The end of the conversation stops a message that belongs further up, its start one further down.
            return position.height == 0 || abs(miss) <= 4
                || miss > 0 && viewport.distanceToEnd <= 1 || miss < 0 && viewport.top <= 1
        }
        let end = viewport.top + viewport.height + viewport.distanceToEnd
        return !isAwayFromEnd && !rows.isEmpty && rows.values.allSatisfy { $0.maxY <= end + 1 }
    }

    /// Reads the position from the rows and the visible part.
    private func update() {
        guard let viewport else { return }
        if opensSince != nil, let position {
            showsOpening = shows(position, in: viewport)
        }
        guard !isHeld, !isOpening else { return }
        opensSince = nil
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
