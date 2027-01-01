// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerUI
import SwiftUI
import Testing

/// The reading position across changes of width: iPhone Duo opened, closed and folded, and an
/// iPad window resized.
@MainActor
@Suite("Conversation reading position")
struct ConversationReadingTests {
    /// Places rows of the given heights, 10 pt apart, at a width; says which started a hold.
    private func fill(_ reading: ConversationReading, heights: [CGFloat], width: CGFloat) -> [Bool] {
        var top: CGFloat = 0
        return heights.enumerated().map { index, height in
            defer { top += height + 10 }
            return reading.place(AnyHashable(index), at: CGRect(x: 0, y: top, width: width, height: height))
        }
    }

    /// The visible part of a conversation of `total` points.
    private func viewport(top: CGFloat, width: CGFloat, height: CGFloat = 500, total: CGFloat) -> ConversationReading.Viewport {
        .init(top: top, width: width, height: height, distanceToEnd: total - top - height)
    }

    @Test("The first message in view and how much of it is hidden")
    func position() throws {
        let reading = ConversationReading()
        #expect(reading.position == nil)
        _ = fill(reading, heights: [100, 200, 300, 400], width: 382)
        #expect(!reading.show(viewport(top: 150, width: 382, total: 1_030)))
        let position = try #require(reading.position)
        #expect(position == ReadingPosition(id: AnyHashable(1), isNearBottom: false, offset: -40, height: 200))
        // Between two messages, the next one is a little below the header.
        #expect(!reading.show(viewport(top: 315, width: 382, total: 1_030)))
        #expect(reading.position?.id == AnyHashable(2))
        #expect(reading.position?.offset == 5)
        #expect(!reading.show(viewport(top: 500, width: 382, total: 1_030)))
        #expect(reading.position?.isNearBottom == true)
    }

    @Test("A new width holds the position until it is laid out, whichever is reported first", arguments: [true, false])
    func holds(rowsFirst: Bool) throws {
        let reading = ConversationReading()
        _ = fill(reading, heights: [100, 200, 300, 400], width: 382)
        _ = reading.show(viewport(top: 150, width: 382, total: 1_030))
        let before = try #require(reading.position)
        // Opened: shorter messages, and an offset that means another place.
        if rowsFirst {
            #expect(fill(reading, heights: [60, 100, 150, 200], width: 530) == [true, false, false, false])
            #expect(reading.show(viewport(top: 150, width: 570, total: 540)))
        } else {
            #expect(reading.show(viewport(top: 150, width: 570, total: 540)))
            #expect(fill(reading, heights: [60, 100, 150, 200], width: 530) == [false, false, false, false])
        }
        #expect(reading.isHeld)
        #expect(reading.position == before)
        // An arrangement in between, before this one is laid out, still goes back to the same
        // place: the fold can be missing for a moment while the device opens.
        #expect(reading.show(viewport(top: 0, width: 382, total: 1_030)))
        #expect(reading.show(viewport(top: 0, width: 570, total: 540)))
        #expect(reading.position == before)
        #expect(reading.height(of: before.id) == 100)
        _ = reading.show(viewport(top: 90, width: 570, total: 540))
        reading.release()
        #expect(!reading.isHeld)
        #expect(reading.position == ReadingPosition(id: before.id, isNearBottom: true, offset: -20, height: 100))
    }

    @Test("What moves just before a new width belongs to it, and is not read", arguments: [true, false], [true, false])
    func movesBeforeWidth(rowsFirst: Bool, comesAtOnce: Bool) async throws {
        let reading = ConversationReading()
        _ = fill(reading, heights: [100, 200, 300, 400], width: 382)
        _ = reading.show(viewport(top: 150, width: 382, total: 1_030))
        let before = try #require(reading.position)
        // Measured on an iPhone Duo that opens: the old width with the new height, the rows in other
        // places, and a conversation that seems to end above the composer.
        if !rowsFirst { #expect(!reading.show(viewport(top: 150, width: 382, height: 490, total: 1_030))) }
        #expect(fill(reading, heights: [20, 60, 300, 400], width: 382) == [false, false, false, false])
        #expect(!reading.show(viewport(top: 150, width: 382, height: 490, total: 400)))
        let between = try #require(reading.position)
        #expect(between.id == AnyHashable(2) && between.isNearBottom)
        if !comesAtOnce { try await Task.sleep(for: .milliseconds(550)) }
        #expect(reading.show(viewport(top: 150, width: 570, height: 490, total: 1_030)))
        #expect(reading.position == (comesAtOnce ? before : between))
    }

    @Test("The latest message crossing the fold holds the end, before its row has a height", arguments: [true, false])
    func holdsWhileTheLatestMessageCrosses(returns: Bool) {
        let reading = ConversationReading()
        _ = fill(reading, heights: [100, 200, 300, 400], width: 382)
        var seated = viewport(top: 530, width: 382, total: 1_030)
        seated.hasLatest = !returns
        _ = reading.show(seated)
        #expect(reading.position?.isNearBottom == true)
        // The keyboard takes room and the message counts in the same moment.
        var typing = viewport(top: 530, width: 382, height: 300, total: returns ? 1_230 : 1_030)
        typing.hasLatest = returns
        #expect(reading.show(typing))
        #expect(reading.isHeld)
        #expect(reading.position?.isNearBottom == true)
        // Followed again from where the hold ends.
        typing.top = 930
        typing.distanceToEnd = 0
        #expect(!reading.show(typing))
        reading.release()
        #expect(reading.position?.isNearBottom == true)
    }

    @Test("What shows before the opening scroll arrives is not the reading position", arguments: [true, false])
    func opens(atEnd: Bool) async throws {
        let reading = ConversationReading()
        let opening = ReadingPosition(id: atEnd ? AnyHashable("bottom") : AnyHashable(2), isNearBottom: atEnd, offset: 52)
        reading.open(at: opening)
        // Without rows the conversation is reported at its end, which is not an arrival.
        #expect(!reading.show(viewport(top: 0, width: 382, total: 12)))
        #expect(!reading.showsOpening)
        // The lazy rows are built, and the scroll view is still at the top.
        _ = fill(reading, heights: [500, 200, 300, 400], width: 382)
        #expect(!reading.showsOpening)
        #expect(!reading.show(viewport(top: 0, width: 382, total: 1_430)))
        #expect(reading.position == opening && !reading.showsOpening)
        // The columns change now: the hold keeps the opening position, and so does its end.
        #expect(reading.show(viewport(top: 0, width: 570, total: 1_430)))
        reading.release()
        #expect(reading.position == opening && reading.isOpening)
        // A busy device takes longer than the rows need to settle: it still does not count.
        try await Task.sleep(for: .milliseconds(1_050))
        #expect(!reading.show(viewport(top: 1, width: 570, total: 1_430)))
        #expect(reading.position == opening && reading.isOpening)
        // It arrives.
        #expect(!reading.show(viewport(top: atEnd ? 918 : 720, width: 570, total: 1_430)))
        #expect(!reading.isOpening && reading.position?.isNearBottom == atEnd)
        #expect(reading.position?.id == AnyHashable(2))
    }

    @Test("A place read in another layout is reached only with the same words at the top")
    func arrivesAtTheSameWords() {
        let reading = ConversationReading()
        // Three quarters of the message were above the visible part.
        reading.open(at: ReadingPosition(id: AnyHashable(1), isNearBottom: false, offset: -150, height: 200))
        _ = fill(reading, heights: [100, 400, 300, 700], width: 382)
        // The first scroll shows the message from its start.
        #expect(!reading.show(viewport(top: 110, width: 382, total: 1_530)))
        #expect(!reading.showsOpening)
        #expect(!reading.show(viewport(top: 410, width: 382, total: 1_530)))
        #expect(reading.showsOpening)
        // Higher up it cannot go when the conversation ends here.
        #expect(!reading.show(viewport(top: 300, width: 382, height: 1_230, total: 1_530)))
        #expect(reading.showsOpening)
    }

    @Test("A reader who scrolls before the chat arrived takes over at once")
    func takesOver() {
        let reading = ConversationReading()
        reading.open(at: ReadingPosition(id: AnyHashable("bottom"), isNearBottom: true))
        _ = fill(reading, heights: [100, 200, 300, 400], width: 382)
        #expect(!reading.show(viewport(top: 0, width: 382, total: 1_030)))
        #expect(reading.isOpening)
        reading.arrive()
        #expect(!reading.isOpening)
        #expect(reading.position == ReadingPosition(id: AnyHashable(0), isNearBottom: false, offset: 0, height: 100))
    }

    @Test("The keyboard and a taller composer change the height, not the position")
    func heightOnly() {
        let reading = ConversationReading()
        _ = fill(reading, heights: [100, 200, 300, 400], width: 382)
        _ = reading.show(viewport(top: 150, width: 382, total: 1_030))
        #expect(!reading.show(viewport(top: 150, width: 382, height: 200, total: 1_030)))
        #expect(!reading.isHeld)
        #expect(reading.position?.offset == -40)
    }

    @Test("A view without a size, on its way in or out, is not read")
    func noSize() {
        let reading = ConversationReading()
        _ = fill(reading, heights: [100, 200, 300, 400], width: 382)
        _ = reading.show(viewport(top: 150, width: 382, total: 1_030))
        #expect(!reading.show(viewport(top: 0, width: 0, height: 0, total: 0)))
        #expect(!reading.isHeld)
        #expect(reading.position?.offset == -40)
    }

    @Test("The scroll puts the same words under the header")
    func scrollAnchor() {
        let cut = ReadingPosition(id: AnyHashable(1), isNearBottom: false, offset: -50, height: 200)
        // Wrapped to half the height, a quarter of the message is still hidden.
        #expect(cut.offset(forHeight: 100) == -25)
        #expect(cut.scrollAnchor(newHeight: 100, visibleHeight: 500).y * (500 - 100) == -25)
        let whole = ReadingPosition(id: AnyHashable(1), isNearBottom: false, offset: 30, height: 200)
        #expect(whole.scrollAnchor(newHeight: 100, visibleHeight: 500).y * 400 == 30)
        // Not built yet, or as tall as the screen: its top.
        #expect(whole.scrollAnchor(newHeight: nil, visibleHeight: 500) == .top)
        #expect(whole.scrollAnchor(newHeight: 500, visibleHeight: 500) == .top)
    }

    /// Beside Chats the stack of iPhone Duo holds the conversation and what is pushed over it;
    /// contact details and sheets have their own places.
    @Test func keptRoutes() {
        let maya = Data(repeating: 0xEE, count: 16)
        func stacked(_ path: [MainRoute]) -> [MainRoute] { Array(path[SplitRoutes(path: path).stacked]) }
        #expect(stacked([]) == [])
        #expect(stacked([.settings, .privacy]) == [])
        #expect(stacked([.chat(maya)]) == [.chat(maya)])
        #expect(stacked([.chat(maya), .contact(maya), .deliveryPath(maya)]) == [.chat(maya)])
        #expect(stacked([.chat(maya), .settings]) == [.chat(maya)])
        #expect(stacked([.chat(maya), .messageInfo(maya, nil)]) == [.chat(maya), .messageInfo(maya, nil)])
    }

    #if DEBUG
    /// The poses for tests on an iPhone: only with the mock engine, unknown names left out.
    @Test func poseArguments() {
        let options = MessengerLaunchOptions(arguments: ["--mock-engine", "--duo-poses", "closed,open,flat,seated", "--duo-interval", "3"])
        #expect(options.duoPoses == [.closed, .open, .seated])
        #expect(options.duoPoseInterval == 3)
        #expect(MessengerLaunchOptions(arguments: ["--duo-poses", "open"]).duoPoses == nil)
        #expect(DuoPose.closed.arrangement(isAccessibilitySize: false) == .single)
        #expect(DuoPose.open.arrangement(isAccessibilitySize: false).windowLayout == .columns)
        guard case .columns(_, let gap) = DuoPose.book.arrangement(isAccessibilitySize: false), gap > 0 else {
            Issue.record("The book pose has no gap at the fold")
            return
        }
        guard case .seated = DuoPose.seated.arrangement(isAccessibilitySize: false) else {
            Issue.record("The seated pose is not seated")
            return
        }
        // With a keyboard the composer has no room below the fold.
        let typing = DuoPose.typing
        let seating = typing.arrangement(isAccessibilitySize: false).seating(in: typing.measurements)
        #expect(seating != nil && seating?.lowerHalf(composer: 64) == nil)
    }
    #endif
}
