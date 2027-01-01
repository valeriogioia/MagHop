// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CoreGraphics
@testable import MessengerUI
import Observation
import SwiftUI
import Synchronization
import Testing

/// The end of a conversation on iPhone, with the numbers measured on an iPhone 17: 874 pt of
/// screen, a header of 116 pt and a composer of 106 pt.
@Suite("Conversation viewport")
struct ConversationViewportTests {
    /// The viewport for a conversation of `height` points scrolled to `offset`.
    private func viewport(height: CGFloat, offset: CGFloat, bottom: CGFloat = 106) -> ConversationViewport {
        ConversationViewport(
            contentHeight: height, offset: offset, insetTop: 116, insetBottom: bottom,
            visibleRect: CGRect(x: 0, y: offset, width: 402, height: 874)
        )
    }

    @Test("A short conversation fits, so nothing scrolls it")
    func shortFits() {
        let short = viewport(height: 267, offset: -116)
        #expect(short.visibleHeight == 652)
        #expect(short.contentFits)
        #expect(short.distanceToEnd < 0)
        #expect(!viewport(height: 734, offset: -46).contentFits)
    }

    @Test("At the end of a long conversation the distance is zero")
    func atEnd() {
        let end = viewport(height: 2734, offset: 2734 + 106 - 874)
        #expect(end.distanceToEnd == 0)
        #expect(end.isNearEnd(after: end, wasNearEnd: false))
    }

    @Test("A conversation past its end or moved to the side is not at its end")
    func pastTheEnd() {
        // Measured on an iPhone 17: the scroll went to the end for an estimated height of 18,588
        // pt, then the rows on screen turned out shorter.
        let past = viewport(height: 18_001, offset: 17_496)
        #expect(past.distanceToEnd == -263)
        #expect(!past.isAtEnd)
        #expect(viewport(height: 18_001, offset: 17_233).isAtEnd)
        #expect(viewport(height: 18_001, offset: 17_221).isAtEnd)
        #expect(!viewport(height: 18_001, offset: 17_218).isAtEnd)
        // 16 pt to the left, with the end in the right place.
        let aside = ConversationViewport(
            contentHeight: 18_001, offset: 17_233, insetTop: 116, insetBottom: 106,
            visibleRect: CGRect(x: 16, y: 17_233, width: 402, height: 874), sideways: 16
        )
        #expect(aside.distanceToEnd == 0)
        #expect(!aside.isAtEnd)
        // What fits always has room below it.
        #expect(viewport(height: 267, offset: -116).isAtEnd)
    }

    @Test("Scrolled up by more than 44 pt, a new message is not followed")
    func scrolledUp() {
        // Ten messages dragged to the top: 82 pt of the conversation are below the composer.
        let top = viewport(height: 734, offset: -116)
        #expect(top.distanceToEnd == 82)
        #expect(!top.isNearEnd(after: top, wasNearEnd: true))
    }

    @Test("A message that arrives at the end is still followed, one that arrives above it is not")
    func arrival() {
        let before = viewport(height: 734, offset: -24)
        let after = viewport(height: 1017, offset: -24)
        #expect(after.isNearEnd(after: before, wasNearEnd: true))
        #expect(!after.isNearEnd(after: before, wasNearEnd: false))
    }

    @Test("A message that makes a whole visible conversation taller than the screen is followed")
    func outgrows() {
        // Seven messages, then a photo; and a text that adds just enough.
        let seven = viewport(height: 530, offset: -116)
        #expect(viewport(height: 813, offset: -116).outgrows(seven))
        let full = viewport(height: 640, offset: -116)
        #expect(viewport(height: 708, offset: -116).outgrows(full))
        #expect(!full.outgrows(seven))
        #expect(!viewport(height: 1017, offset: -46).outgrows(viewport(height: 734, offset: -46)))
        // The keyboard in a conversation that fits only without it.
        #expect(viewport(height: 530, offset: -116, bottom: 400).coversEnd(after: seven))
        #expect(!viewport(height: 200, offset: -116, bottom: 400).coversEnd(after: viewport(height: 200, offset: -116)))
    }

    @Test("The keyboard keeps the latest message in view only for a reader at the end")
    func keyboard() {
        let end = viewport(height: 2734, offset: 1966)
        #expect(viewport(height: 2734, offset: 1966, bottom: 400).coversEnd(after: end))
        let up = viewport(height: 2734, offset: 1500)
        #expect(!viewport(height: 2734, offset: 1500, bottom: 400).coversEnd(after: up))
        #expect(!end.coversEnd(after: end))
    }

    /// A long conversation with `distance` points below the visible part.
    private func away(_ distance: CGFloat, bottom: CGFloat = 106) -> ConversationViewport {
        viewport(height: 2734, offset: 2734 + bottom - 874 - distance, bottom: bottom)
    }

    @Test("Jump to latest shows from 88 pt above the end and hides within 44 pt", arguments: [
        (distance: CGFloat(0), hidden: false, shown: false), (44, false, false), (44.5, false, true), (87, false, true),
        (88, true, true), (2000, true, true),
    ])
    func jumpToLatest(distance: CGFloat, hidden: Bool, shown: Bool) {
        #expect(JumpToLatest.shows(viewport: away(distance), isShown: false) == hidden)
        #expect(JumpToLatest.shows(viewport: away(distance), isShown: true) == shown)
    }

    @Test("Jump to latest stays away from a conversation that fits, and when there is no room for it")
    func noJumpToLatest() {
        #expect(!JumpToLatest.shows(viewport: viewport(height: 267, offset: -116), isShown: true))
        // Only 38 pt are left between the header and the keyboard.
        #expect(!JumpToLatest.shows(viewport: away(400, bottom: 720), isShown: true))
    }

    @Test("A seated iPhone Duo counts what is left of the message below the fold too")
    func jumpToLatestBelowTheFold() {
        #expect(!JumpToLatest.shows(viewport: away(50), latestDistance: 30, isShown: false))
        #expect(JumpToLatest.shows(viewport: away(50), latestDistance: 40, isShown: false))
        #expect(JumpToLatest.shows(viewport: away(0), latestDistance: 90, isShown: false))
        #expect(JumpToLatest.shows(viewport: viewport(height: 267, offset: -116), latestDistance: 90, isShown: false))
    }

    @Test("A message or the keyboard pushes the end away, a scroll does not")
    func pushedAway() {
        let end = viewport(height: 2734, offset: 1966)
        #expect(viewport(height: 2963, offset: 1966).pushesEndAway(after: end))
        #expect(viewport(height: 2734, offset: 1966, bottom: 400).pushesEndAway(after: end))
        #expect(!viewport(height: 2734, offset: 1737).pushesEndAway(after: end))
        #expect(!viewport(height: 2963, offset: 2100).pushesEndAway(after: end))
        #expect(!end.pushesEndAway(after: end))
    }

    @MainActor
    @Test("Jump to latest does not come on the way to the end, but leaves there")
    func jumpToLatestOnTheWay() {
        let jump = JumpToLatest()
        jump.isOnWayToEnd = true
        // Measured on an iPhone 17: a message of 229 pt, followed.
        for distance in [CGFloat(241), 180, 90, 40, 12] {
            jump.update(away(distance))
            #expect(!jump.isShown)
        }
        // What is left below the fold of a seated iPhone Duo is not on the way.
        jump.latestDistance = 90
        jump.update(away(241))
        #expect(jump.isShown)
        jump.latestDistance = 0
        jump.update(away(241))
        #expect(jump.isShown)
        jump.update(away(40))
        #expect(!jump.isShown)
        // The reader takes over.
        jump.isOnWayToEnd = false
        jump.update(away(241))
        #expect(jump.isShown)
    }

    @MainActor
    @Test("Scrolling renders Jump to latest only when it shows or hides")
    func jumpToLatestRenders() {
        let jump = JumpToLatest()
        let changes = Mutex(0)
        /// Counts the next change that a view would render, then observes again.
        @MainActor func observe() {
            withObservationTracking { _ = jump.isShown } onChange: { changes.withLock { $0 += 1 } }
        }
        observe()
        // Up 2000 pt and back, one report for each point.
        for distance in Array(0 ... 2000) + Array((0 ... 2000).reversed()) {
            let before = changes.withLock { $0 }
            jump.update(away(CGFloat(distance)))
            if changes.withLock({ $0 }) != before { observe() }
        }
        #expect(changes.withLock { $0 } == 2)
    }

    @MainActor
    @Test("A conversation counts as on its way to the end until the reader takes over")
    func headsToEnd() {
        let rows = ConversationVisibleRows()
        #expect(!rows.headsToEnd)
        rows.startsToEnd()
        #expect(rows.headsToEnd)
        rows.leavesEnd()
        #expect(!rows.headsToEnd)
    }
}
