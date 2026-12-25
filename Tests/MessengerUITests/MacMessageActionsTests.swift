// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import AppKit
@testable import MessengerCore
@testable import MessengerUI
import SwiftUI
import Testing

/// Reply and More of a message on Mac: beside the painted bubble, whatever stands below it
/// (`design/macos/Boards.html#system`).
@MainActor
struct MacMessageActionsTests {
    /// The origin leaves the nearest button 5 pt outside the bubble and 4 pt below its top.
    @Test func origin() {
        let bubble = CGRect(x: 100, y: 10, width: 44, height: 36)
        #expect(MacLayout.hoverActionsOrigin(bubble: bubble, count: 2, leading: true) == CGPoint(x: 39, y: 14))
        #expect(MacLayout.hoverActionsOrigin(bubble: bubble, count: 1, leading: true) == CGPoint(x: 67, y: 14))
        #expect(MacLayout.hoverActionsOrigin(bubble: bubble, count: 2, leading: false) == CGPoint(x: 149, y: 14))
        #expect(2 * MacLayout.hoverActionSize + MacLayout.hoverActionsGap <= MacLayout.hoverActionsRoom, "they fit beside the widest bubble")
    }

    /// A wide receipt, a note under it or a reaction does not move them from a short message.
    @Test func ourMessage() throws {
        let heart = MessageReactions(entries: [MessageReaction(author: .peer(DemoReferences.maya), emoji: "❤️", isPending: false)])
        for (state, reactions) in [
            (.delivered(at: Date()), MessageReactions()), (.delivered(at: Date()), heart), (.retrying(.recipientUnreachable), MessageReactions()),
        ] as [(DeliveryState, MessageReactions)] {
            let drawn = try draw(StoredMessage(peer: DemoReferences.maya, direction: .outbound, text: "Ok", date: Date(), delivery: state), reactions)
            expectDesignedPlace(drawn, leading: true, "\(state), \(reactions.entries.count) reactions")
        }
    }

    /// A received message has them on the other side, also with a reaction.
    @Test func receivedMessage() throws {
        let thumb = MessageReactions(entries: [MessageReaction(author: .you, emoji: "👍", isPending: false)])
        for reactions in [MessageReactions(), thumb] {
            let message = StoredMessage(peer: DemoReferences.maya, direction: .inbound, text: "Ok", date: Date(), signature: .valid)
            expectDesignedPlace(try draw(message, reactions), leading: false, "\(reactions.entries.count) reactions")
        }
    }

    // MARK: - Drawing

    /// The width of the drawn row.
    private static let width: CGFloat = 500

    /// The frames found in a drawn row, in points from its top leading corner.
    private struct Drawn {
        /// The extent of the bubble and of the two buttons on the line of the buttons' centers.
        let bubble: ClosedRange<CGFloat>, actions: ClosedRange<CGFloat>
        /// The tops of the bubble and of the nearest button.
        let bubbleTop: CGFloat, actionsTop: CGFloat
    }

    /// Checks the gap, the width and the top of Reply and More.
    private func expectDesignedPlace(_ drawn: Drawn, leading: Bool, _ comment: String) {
        let gap = leading ? drawn.bubble.lowerBound - drawn.actions.upperBound : drawn.actions.lowerBound - drawn.bubble.upperBound
        #expect(abs(gap - 5) <= 1, "\(comment): gap \(gap) pt")
        #expect(abs(drawn.actions.upperBound - drawn.actions.lowerBound - 56) <= 1, "\(comment): \(drawn.actions)")
        #expect(abs(drawn.actionsTop - drawn.bubbleTop - 4) <= 1, "\(comment): \(drawn.actionsTop) pt, bubble \(drawn.bubbleTop) pt")
    }

    /// Draws `message` in Pop Light on magenta, which nothing in the row has, with Reply and More.
    private func draw(_ message: StoredMessage, _ reactions: MessageReactions) throws -> Drawn {
        let row = MessageRow(
            message: message, senderName: "Maya Chen", recipientName: "Maya Chen", now: Date(), isRevealed: false, toggleReveal: {},
            reply: {}, reactions: reactions, openMenu: { _ in }
        )
        .environment(\.alwaysShowsMessageActions, true)
        .environment(\.magHopTheme, .pop)
        .environment(\.colorScheme, .light)
        .environment(\.displayScale, 2)
        .frame(width: Self.width, height: 160, alignment: .top)
        .background(Color(red: 1, green: 0, blue: 1))
        let host = NSHostingView(rootView: row)
        host.frame = CGRect(x: 0, y: 0, width: Self.width, height: 160)
        host.layoutSubtreeIfNeeded()
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(Self.width) * 2, pixelsHigh: 320, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        bitmap.size = host.bounds.size
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let data = try #require(bitmap.bitmapData)
        func isEmpty(_ x: Int, _ y: Int) -> Bool {
            let pixel = data + y * bitmap.bytesPerRow + x * 4
            return pixel[0] > 200 && pixel[1] < 90 && pixel[2] > 200
        }
        /// The runs of drawn pixels on the line `y`, without the background's.
        func runs(_ y: Int) -> [ClosedRange<Int>] {
            var found: [ClosedRange<Int>] = []
            for x in 0..<bitmap.pixelsWide where !isEmpty(x, y) {
                if let last = found.last, last.upperBound == x - 1 {
                    found[found.count - 1] = last.lowerBound...x
                } else {
                    found.append(x...x)
                }
            }
            return found
        }
        func top(of run: ClosedRange<Int>) -> Int? {
            let middle = (run.lowerBound + run.upperBound) / 2
            return (0..<bitmap.pixelsHigh).first { !isEmpty(middle, $0) }
        }
        // 18 pt below the top: the centers of the buttons, beside the bubble and above the receipt.
        // The two circles meet there, or leave a hairline between them.
        let found = runs(36)
        let bubble = try #require(message.direction == .outbound ? found.last : found.first, "no bubble was drawn")
        let buttons = message.direction == .outbound ? found.dropLast() : found.dropFirst()
        let first = try #require(buttons.first, "no buttons were drawn"), last = try #require(buttons.last)
        return Drawn(
            bubble: CGFloat(bubble.lowerBound) / 2...CGFloat(bubble.upperBound + 1) / 2,
            actions: CGFloat(first.lowerBound) / 2...CGFloat(last.upperBound + 1) / 2,
            bubbleTop: CGFloat(try #require(top(of: bubble))) / 2,
            // The top of a circle is above its center, 14 pt from its side.
            actionsTop: CGFloat(try #require(top(of: last.upperBound - 28...last.upperBound - 28))) / 2
        )
    }
}

/// The note under a message that is tried again: where its lines break (`mvp-retryWait`).
@MainActor
struct RetryNoteTextTests {
    private static let next = "Next attempt at 21:50."
    private static let reason = "Alice couldn’t be reached directly."

    /// The size of `view` in a line of `width` points.
    private func size(_ view: some View, width: CGFloat = 2_000) -> CGSize {
        NSHostingController(rootView: view.font(.system(size: 13))).sizeThatFits(in: CGSize(width: width, height: 2_000))
    }

    /// One line when it fits; else the reason and the whole second sentence, each on its line;
    /// the second sentence wraps only when it is wider than the line.
    @Test func lines() {
        let note = RetryNoteText(text: "\(Self.reason) \(Self.next)", nextStep: Self.next)
        let whole = size(Text("\(Self.reason) \(Self.next)")), reason = size(Text(Self.reason)), next = size(Text(Self.next))
        #expect(abs(size(note, width: whole.width + 1).width - whole.width) <= 1)
        #expect(abs(size(note, width: whole.width + 1).height - whole.height) <= 1)
        // Wide enough for "Next attempt" beside the reason, which must not stay there.
        for width in [whole.width - 4, reason.width + 4] {
            let narrow = size(note, width: width)
            #expect(abs(narrow.width - reason.width) <= 1, "\(width) pt: \(narrow)")
            #expect(abs(narrow.height - 2 * whole.height) <= 2, "\(width) pt: \(narrow)")
        }
        // As at accessibility sizes: both wrap, and nothing is cut.
        #expect(size(note, width: next.width - 10).height >= 4 * whole.height - 3)
    }

    /// A note without a next step is one paragraph, as before.
    @Test func plainNote() {
        let text = "Encrypted and ready for Alice to collect."
        #expect(size(RetryNoteText(text: text, nextStep: nil), width: 150) == size(Text(text).fixedSize(horizontal: false, vertical: true), width: 150))
    }
}
#endif
