// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import Testing

@Suite("Where a conversation opens (RM-062)")
struct ConversationUnreadTests {
    /// A peer of the tests.
    private static let peer = Data(repeating: 0xB0, count: 16)
    /// The start of the tests' clock.
    private static let start = Date(timeIntervalSince1970: 1_800_000_000)

    /// A message sent `minutes` after the start, received `receivedMinutes` after it.
    private func message(_ direction: StoredMessage.Direction, _ minutes: Double, received receivedMinutes: Double? = nil) -> StoredMessage {
        StoredMessage(peer: Self.peer, direction: direction, text: "m\(minutes)",
                      date: Self.start.addingTimeInterval(minutes * 60),
                      receivedAt: direction == .inbound ? Self.start.addingTimeInterval((receivedMinutes ?? minutes) * 60) : nil)
    }

    @Test("Nothing unread opens at the latest message")
    func nothingUnread() {
        let messages = [message(.inbound, 1), message(.outbound, 2)]
        #expect(ConversationUnread.firstUnreadMessageID(in: messages, unreadCount: 0) == nil)
        #expect(ConversationUnread.firstUnreadMessageID(in: [], unreadCount: 3) == nil)
        #expect(ConversationUnread(messages: messages, unreadCount: 0).count == 0)
    }

    @Test("The earliest of the unread received messages in conversation order; sent messages never count")
    func earliestOfTheUnread() {
        let read = message(.inbound, 1)
        let firstUnread = message(.inbound, 2)
        let ours = message(.outbound, 3)
        let lastUnread = message(.inbound, 4)
        let messages = [read, firstUnread, ours, lastUnread]
        let unread = ConversationUnread(messages: messages, unreadCount: 2)
        #expect(unread.ids == [firstUnread.id, lastUnread.id])
        #expect(unread.firstID == firstUnread.id)
        #expect(!unread.contains(ours.id))
        #expect(!unread.isInterleaved)
        #expect(ConversationUnread.firstUnreadMessageID(in: messages, unreadCount: 1) == lastUnread.id)
    }

    @Test("200 unread messages open at the earliest; a larger count stops at the first received")
    func manyUnread() {
        let messages = (0..<230).map { message($0 % 23 == 0 ? .outbound : .inbound, Double($0)) }
        let incoming = messages.filter { $0.direction == .inbound }
        let unread = ConversationUnread(messages: messages, unreadCount: 200)
        #expect(unread.count == 200)
        #expect(unread.firstID == incoming[incoming.count - 200].id)
        #expect(ConversationUnread(messages: messages, unreadCount: 999).firstID == incoming.first?.id)
    }

    @Test("Relay history that arrived late is captured at the end, where it landed in arrival order")
    func lateHistory() {
        let ours = message(.outbound, 10)
        let tickets = message(.inbound, 12)
        let ferry = message(.inbound, 6, received: 30)
        let cash = message(.inbound, 14, received: 30)
        let messages = [message(.inbound, 1), ours, tickets, ferry, cash]
        let unread = ConversationUnread(messages: messages, unreadCount: 2)
        #expect(unread.ids == [ferry.id, cash.id])
        #expect(!unread.isInterleaved)
        #expect(!unread.contains(tickets.id))
    }

    @Test("Divider and live count read in the singular and plural")
    func titles() {
        #expect(ConversationUnread.dividerTitle(1) == "1 unread message")
        #expect(ConversationUnread.dividerTitle(3) == "3 unread messages")
        #expect(ConversationUnread.newMessagesTitle(1) == "1 new message")
        #expect(ConversationUnread.newMessagesTitle(2) == "2 new messages")
    }

    @Test("New incoming messages exclude sent and known ones")
    func newIncoming() {
        let known = message(.inbound, 1)
        let ours = message(.outbound, 2)
        let fresh = message(.inbound, 3)
        #expect(ConversationUnread.newIncoming(in: [known, ours, fresh], known: [known.id, ours.id]) == [fresh.id])
    }
}
