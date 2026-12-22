// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CoreGraphics
@testable import MessengerUI
import SwiftUI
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
}
