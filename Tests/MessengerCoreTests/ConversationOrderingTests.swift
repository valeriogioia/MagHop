// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import RNSKit
import Testing

@Suite("Conversations in arrival order")
struct ConversationOrderingTests {
    /// The peer of most tests.
    private static let alice = Fixture.destination(0xA1)
    /// A second peer, for the Chats list.
    private static let bob = Fixture.destination(0xB2)
    /// The start of the tests' clock, on a whole second (the store saves milliseconds):
    /// 15 Jan 2027, 08:00 UTC.
    private static let start = Date(timeIntervalSince1970: 1_800_000_000)

    /// The time `minutes` after the start.
    private static func at(_ minutes: Double) -> Date {
        start.addingTimeInterval(minutes * 60)
    }

    /// A message from `source` the sender wrote at `sent` minutes and this device received at
    /// `received` minutes.
    private static func inbound(
        _ byte: UInt8, from source: Data = alice, sent: Double, received: Double, route: DeliveryRoute = .opportunistic
    ) -> InboundMessage {
        InboundMessage(
            messageHash: Fixture.hash(byte), source: source, sentAt: at(sent), receivedAt: at(received),
            title: "", content: "m\(byte)", signature: .valid, route: route
        )
    }

    /// A Gregorian calendar in UTC, for the label tests.
    private static var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// One second, in minutes.
    private static let second = 1.0 / 60

    @Test("Messages are shown in the order they reached this device")
    func arrivalOrder() throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        store.addInbound(Self.inbound(1, sent: 0, received: 0))
        store.addInbound(Self.inbound(3, sent: 3, received: 4))
        store.addOutbound(id: UUID(), to: Self.alice, text: "mine", at: Self.at(5))
        // Sent second, arrives last through a relay: at the bottom.
        store.addInbound(Self.inbound(2, sent: 1, received: 30))
        #expect(store.messages(with: Self.alice).map(\.text) == ["m1", "m3", "mine", "m2"])
    }

    @Test("A late relay batch lands at the bottom, ordered among itself by send time")
    func lateRelayBatch() throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        store.addInbound(Self.inbound(1, sent: 0, received: 0), read: true)
        store.addOutbound(id: UUID(), to: Self.alice, text: "mine", at: Self.at(10))
        // Written offline at 3, 1 and 4 minutes, downloaded an hour later in another order,
        // each within a second of the previous one.
        store.addInbound(Self.inbound(3, sent: 3, received: 60, route: .propagated), read: false)
        store.addInbound(Self.inbound(2, sent: 1, received: 60 + Self.second, route: .propagated), read: false)
        store.addInbound(Self.inbound(4, sent: 4, received: 60 + 2 * Self.second, route: .propagated), read: false)
        let messages = store.messages(with: Self.alice)
        #expect(messages.map(\.text) == ["m1", "mine", "m2", "m3", "m4"])
        // The batch shares the arrival of its first message.
        #expect(Set(messages.suffix(3).map(\.orderingTime)) == [Self.at(60)])
        #expect(zip(messages, messages.dropFirst()).allSatisfy { !MessengerStore.orders($1, before: $0) })

        // A message that arrives after a pause starts a new batch, even with an older send time.
        store.addInbound(Self.inbound(5, sent: 2, received: 61, route: .propagated))
        #expect(store.messages(with: Self.alice).map(\.text) == ["m1", "mine", "m2", "m3", "m4", "m5"])
    }

    @Test("Messages that came live are separate events, even a second apart")
    func liveMessagesNeverBatch() throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        store.addInbound(Self.inbound(2, sent: 2, received: 60, route: .direct))
        store.addInbound(Self.inbound(1, sent: 1, received: 60 + Self.second, route: .direct))
        // A relayed message right after a live one does not join it either.
        store.addInbound(Self.inbound(3, sent: 0, received: 60 + 2 * Self.second, route: .propagated))
        #expect(store.messages(with: Self.alice).map(\.text) == ["m2", "m1", "m3"])
    }

    @Test("Messages of one inbox check form one batch however far apart they arrive")
    func inboxCheckBatch() throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        let check = UUID()
        store.addInbound(Self.inbound(2, sent: 2, received: 30, route: .propagated), batch: check)
        // The next download of the same check comes half a minute later.
        store.addInbound(Self.inbound(1, sent: 1, received: 30.5, route: .propagated), batch: check)
        #expect(store.messages(with: Self.alice).map(\.text) == ["m1", "m2"])
        // A later check is a new batch.
        store.addInbound(Self.inbound(3, sent: 0, received: 31, route: .propagated), batch: UUID())
        #expect(store.messages(with: Self.alice).map(\.text) == ["m1", "m2", "m3"])

        // Without a check, the same half-minute gap separates them.
        let other = try TemporaryDirectory()
        let separate = try MessengerStore(directory: other.url)
        separate.addInbound(Self.inbound(2, sent: 2, received: 30, route: .propagated))
        separate.addInbound(Self.inbound(1, sent: 1, received: 30.5, route: .propagated))
        #expect(separate.messages(with: Self.alice).map(\.text) == ["m2", "m1"])
    }

    @Test("Our message sent between two of theirs stays between them")
    func ourMessageBetween() throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        store.addInbound(Self.inbound(1, sent: 0, received: 0))
        store.addOutbound(id: UUID(), to: Self.alice, text: "mine", at: Self.at(1))
        store.addInbound(Self.inbound(2, sent: 2, received: 2))
        #expect(store.messages(with: Self.alice).map(\.text) == ["m1", "mine", "m2"])

        // Ours ends a batch: a message of the burst that arrives after it goes below it, even
        // within the batch gap and with an older send time.
        let other = try TemporaryDirectory()
        let burst = try MessengerStore(directory: other.url)
        burst.addInbound(Self.inbound(3, sent: 3, received: 60, route: .propagated))
        burst.addOutbound(id: UUID(), to: Self.alice, text: "reply", at: Self.at(60 + 0.5 * Self.second))
        burst.addInbound(Self.inbound(4, sent: 2, received: 60 + Self.second, route: .propagated))
        #expect(burst.messages(with: Self.alice).map(\.text) == ["m3", "reply", "m4"])
    }

    @Test("Equal times are ordered by arrival, then received before ours, then by hash")
    func ties() throws {
        // Same send and arrival time: by message hash, whatever the insertion order.
        for bytes: [UInt8] in [[4, 3], [3, 4]] {
            let directory = try TemporaryDirectory()
            let tied = try MessengerStore(directory: directory.url)
            bytes.forEach { tied.addInbound(Self.inbound($0, sent: 4, received: 4)) }
            #expect(tied.messages(with: Self.alice).map(\.text) == ["m3", "m4"])
        }

        // Two of ours at the same instant keep the order they were written in.
        let directory = try TemporaryDirectory()
        let tied = try MessengerStore(directory: directory.url)
        tied.addInbound(Self.inbound(5, sent: 7, received: 7))
        tied.addOutbound(id: UUID(), to: Self.alice, text: "first", at: Self.at(7))
        tied.addOutbound(id: UUID(), to: Self.alice, text: "second", at: Self.at(7))
        #expect(tied.messages(with: Self.alice).map(\.text) == ["m5", "first", "second"])
    }

    @Test("A clock that went back never places a message above earlier arrivals")
    func clockWentBack() throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        store.addInbound(Self.inbound(1, sent: 10, received: 10))
        store.addOutbound(id: UUID(), to: Self.alice, text: "mine", at: Self.at(5))
        store.addInbound(Self.inbound(2, sent: 3, received: 4))
        #expect(store.messages(with: Self.alice).map(\.text) == ["m1", "mine", "m2"])
    }

    @Test("A sender time far in the future or the past falls back to the receive time, kept for Message info")
    func clockSkew() throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        store.addInbound(Self.inbound(1, sent: 0, received: 0))
        store.addOutbound(id: UUID(), to: Self.alice, text: "mine", at: Self.at(10))
        // An hour in the future: placed at its receipt, after ours.
        let future = try #require(store.addInbound(Self.inbound(2, sent: 80, received: 20)))
        #expect(future.date == Self.at(20))
        #expect(future.usesReceiveTime == true)
        #expect(future.senderDate == Self.at(80))
        // Three years old: placed at its receipt too.
        let ancient = try #require(store.addInbound(Self.inbound(3, sent: -3 * 365 * 24 * 60, received: 30)))
        #expect(ancient.date == Self.at(30))
        #expect(ancient.usesReceiveTime == true)
        #expect(ancient.senderDate == Self.at(-3 * 365 * 24 * 60))
        // A minute ahead, inside the tolerance: the sender time stands, capped at the receipt.
        let ahead = try #require(store.addInbound(Self.inbound(4, sent: 41, received: 40)))
        #expect(ahead.date == Self.at(40))
        #expect(ahead.usesReceiveTime == nil)
        #expect(store.messages(with: Self.alice).map(\.text) == ["m1", "mine", "m2", "m3", "m4"])
        // Placed by receipt ("Received 09:41"), so never labelled as late.
        #expect(ConversationLateness.deliveredLater(in: store.messages(with: Self.alice)).isEmpty)
    }

    @Test("A message that took more than two minutes shows its send time and its arrival")
    func lateLabelThreshold() throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        let onTime = try #require(store.addInbound(Self.inbound(1, sent: 0, received: 2)))
        let late = try #require(store.addInbound(Self.inbound(2, sent: 0, received: 2 + Self.second)))
        store.addOutbound(id: UUID(), to: Self.alice, text: "mine", at: Self.at(3))
        let ours = try #require(store.messages(with: Self.alice).last)
        #expect(ConversationLateness.delayThreshold == 120)
        #expect(!ConversationLateness.isLabelled(onTime))
        #expect(ConversationLateness.isLabelled(late))
        #expect(!ConversationLateness.isLabelled(ours))
        #expect(ConversationLateness.deliveredLater(in: store.messages(with: Self.alice)) == [late.id])

        let gb = Locale(identifier: "en_GB")
        #expect(ConversationLateness.timeLabel(for: onTime, now: Self.at(10), calendar: Self.utc, locale: gb) == nil)
        #expect(ConversationLateness.timeLabel(for: late, now: Self.at(10), calendar: Self.utc, locale: gb) == "Sent 8:00 · Arrived 8:02")
        #expect(ConversationLateness.timeLabel(for: late, now: Self.at(10), stacked: true, calendar: Self.utc, locale: gb)
            == "Sent 8:00\nArrived 8:02")
        #expect(ConversationLateness.spokenLabel(for: late, now: Self.at(10), calendar: Self.utc, locale: gb)
            == "Sent at 8:00, arrived at 8:02")
    }

    @Test("The send time of the timing line gets yesterday or a date when it was another day")
    func lateLabelDates() throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        let gb = Locale(identifier: "en_GB")
        // Sent at 22:10 the evening before, arrived at 08:05 (15 Jan).
        let overnight = try #require(store.addInbound(Self.inbound(1, sent: -9 * 60 - 50, received: 5)))
        // Read the same morning: "yesterday".
        #expect(ConversationLateness.timeLabel(for: overnight, now: Self.at(60), calendar: Self.utc, locale: gb)
            == "Sent yesterday, 22:10 · Arrived 8:05")
        #expect(ConversationLateness.spokenLabel(for: overnight, now: Self.at(60), calendar: Self.utc, locale: gb)
            == "Sent yesterday at 22:10, arrived at 8:05")
        // Read two days later: the date, as the day chip no longer reads Today.
        #expect(ConversationLateness.timeLabel(for: overnight, now: Self.at(2 * 24 * 60), calendar: Self.utc, locale: gb)
            == "Sent 14 Jan, 22:10 · Arrived 8:05")
        // Sent days before: the date, in the locale's order.
        let days = try #require(store.addInbound(Self.inbound(2, sent: -3 * 24 * 60, received: 6)))
        #expect(ConversationLateness.timeLabel(for: days, now: Self.at(60), calendar: Self.utc, locale: gb)
            == "Sent 12 Jan, 8:00 · Arrived 8:06")
        let us = ConversationLateness.timeLabel(for: days, now: Self.at(60), calendar: Self.utc, locale: Locale(identifier: "en_US"))
        #expect(us == "Sent Jan 12, 8:00\u{202F}AM · Arrived 8:06\u{202F}AM")
        #expect(ConversationLateness.spokenLabel(for: days, now: Self.at(60), calendar: Self.utc, locale: gb)
            == "Sent 12 Jan at 8:00, arrived at 8:06")
        // Sent in an earlier year: with the year, outside the current year.
        let lastYear = try #require(store.addInbound(Self.inbound(3, sent: -20 * 24 * 60, received: 7)))
        #expect(ConversationLateness.timeLabel(for: lastYear, now: Self.at(60), calendar: Self.utc, locale: gb)
            == "Sent 26 Dec 2026, 8:00 · Arrived 8:07")
    }

    @Test("Day separators follow arrival, so a late message starts the day it arrived")
    func daySeparators() throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        store.addInbound(Self.inbound(1, sent: -60, received: -60))
        // Sent the evening before, arrived this morning, after a message of this morning.
        store.addInbound(Self.inbound(2, sent: -10 * 60, received: 5))
        let messages = store.messages(with: Self.alice)
        #expect(messages.map(\.text) == ["m1", "m2"])
        #expect(ConversationDays.firstOfDay(in: messages, calendar: Self.utc) == [messages[0].id])
    }

    @Test("The unread divider goes above a late batch, at the bottom where it landed")
    func unreadAnchorWithLateMessages() throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        store.addInbound(Self.inbound(1, sent: 0, received: 0), read: true)
        store.addInbound(Self.inbound(4, sent: 5, received: 5), read: true)
        store.addOutbound(id: UUID(), to: Self.alice, text: "mine", at: Self.at(6))
        // Two messages written before ours, downloaded together later.
        store.addInbound(Self.inbound(3, sent: 3, received: 50, route: .propagated))
        store.addInbound(Self.inbound(2, sent: 2, received: 50 + Self.second, route: .propagated))
        #expect(store.peer(Self.alice)?.unreadCount == 2)

        let messages = store.messages(with: Self.alice)
        #expect(messages.map(\.text) == ["m1", "m4", "mine", "m2", "m3"])
        let unread = ConversationUnread(messages: messages, unreadCount: 2)
        #expect(unread.ids == messages.suffix(2).map(\.id))
        #expect(unread.firstID == messages[3].id)
        #expect(!unread.isInterleaved)
    }

    @Test("The Chats list is sorted by the latest arrival, and shows the last message in arrival order")
    func chatsByArrival() throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        store.addInbound(Self.inbound(1, from: Self.bob, sent: 20, received: 20), read: true)
        store.addInbound(Self.inbound(2, from: Self.alice, sent: 30, received: 30), read: true)
        #expect(store.sortedPeers.map(\.destination) == [Self.alice, Self.bob])

        // Bob's message from before both arrives now: it bumps his chat and is its preview.
        store.addInbound(Self.inbound(3, from: Self.bob, sent: 10, received: 90))
        #expect(store.sortedPeers.map(\.destination) == [Self.bob, Self.alice])
        #expect(store.peer(Self.bob)?.lastMessageAt == Self.at(90))
        let summary = ChatSummary(peer: try #require(store.peer(Self.bob)), lastMessage: store.messages(with: Self.bob).last)
        #expect(summary.preview == "m3")
        #expect(summary.time == Self.at(90))
        #expect(store.peer(Self.bob)?.unreadCount == 1)
    }

    @Test("The order survives a relaunch")
    func persistence() throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        store.addInbound(Self.inbound(1, sent: 0, received: 0))
        store.addOutbound(id: UUID(), to: Self.alice, text: "mine", at: Self.at(5))
        store.addInbound(Self.inbound(3, sent: 3, received: 40, route: .propagated))
        store.addInbound(Self.inbound(2, sent: 2, received: 40 + Self.second, route: .propagated))
        try store.flush()
        let expected = ["m1", "mine", "m2", "m3"]
        #expect(store.messages(with: Self.alice).map(\.text) == expected)

        let reloaded = try MessengerStore(directory: directory.url)
        #expect(reloaded.messages(with: Self.alice).map(\.text) == expected)
        #expect(reloaded.messages(with: Self.alice).allSatisfy { $0.orderedAt != nil })
    }

    @Test("Records of earlier versions without an arrival time load in arrival order, without loss")
    func legacyRecords() throws {
        let directory = try TemporaryDirectory()
        let conversations = directory.url.appendingPathComponent("conversations")
        try FileManager.default.createDirectory(at: conversations, withIntermediateDirectories: true)
        let hash: (UInt8) -> String = { Fixture.hash($0).base64EncodedString() }
        let ms: (Double) -> Int64 = { Int64(Self.at($0).timeIntervalSince1970 * 1000) }
        let peer = Self.alice.base64EncodedString()
        // As an earlier version saved them, in send order: no "orderedAt". m2 and m3 came in one
        // relay download an hour later (a second apart); m0 is so old it has no receive time.
        let json = """
        [
          {"id":"00000000-0000-0000-0000-000000000000","peer":"\(peer)","direction":"inbound","title":"","text":"m0",
           "date":\(ms(-10)),"messageHash":"\(hash(9))"},
          {"id":"00000000-0000-0000-0000-000000000001","peer":"\(peer)","direction":"inbound","title":"","text":"m1",
           "date":\(ms(0)),"receivedAt":\(ms(0)),"messageHash":"\(hash(1))"},
          {"id":"00000000-0000-0000-0000-000000000002","peer":"\(peer)","direction":"inbound","title":"","text":"m2",
           "date":\(ms(2)),"senderDate":\(ms(2)),"receivedAt":\(ms(60) + 1000),"messageHash":"\(hash(2))","route":"propagated"},
          {"id":"00000000-0000-0000-0000-000000000003","peer":"\(peer)","direction":"inbound","title":"","text":"m3",
           "date":\(ms(3)),"senderDate":\(ms(3)),"receivedAt":\(ms(60)),"messageHash":"\(hash(3))","route":"propagated"},
          {"id":"00000000-0000-0000-0000-000000000004","peer":"\(peer)","direction":"outbound","title":"","text":"mine",
           "date":\(ms(5))}
        ]
        """
        try Data(json.utf8).write(to: conversations.appendingPathComponent("\(Self.alice.hex).json"))

        let store = try MessengerStore(directory: directory.url)
        let messages = store.messages(with: Self.alice)
        #expect(messages.map(\.text) == ["m0", "m1", "mine", "m2", "m3"])
        // The best available time: the sender's time without a receive time, the receive time
        // otherwise, shared by the relay download.
        #expect(messages[0].orderingTime == Self.at(-10))
        #expect(messages[3].orderingTime == Self.at(60))
        #expect(messages[4].orderingTime == Self.at(60))
        #expect(messages[4].senderDate == Self.at(3))
        #expect(store.hasReceived(messageHash: Fixture.hash(2)))
        #expect(store.peer(Self.alice)?.lastMessageAt == Self.at(60) + 1)

        // Saved with the ordering times, so the next launch loads the file as it is.
        try store.flush()
        let reloaded = try MessengerStore(directory: directory.url)
        #expect(reloaded.messages(with: Self.alice) == messages)
        #expect(reloaded.messages(with: Self.alice).allSatisfy { $0.orderedAt != nil })
    }

    @Test("Inserting into a long conversation keeps it ordered")
    func longConversation() throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        // Bursts of five, each a second apart, with scrambled send times.
        let order = (0..<200).map { ($0 * 73) % 200 }
        for (arrival, sent) in order.enumerated() {
            let burst = Double(arrival / 5) * 10 + Double(arrival % 5) * Self.second
            store.addInbound(InboundMessage(
                messageHash: Data(repeating: UInt8(sent % 256), count: 31) + Data([UInt8(sent / 256 + 1)]),
                source: Self.alice, sentAt: Self.at(Double(sent) - 400), receivedAt: Self.at(burst),
                title: "", content: "\(sent)", signature: .valid, route: .propagated
            ))
        }
        let messages = store.messages(with: Self.alice)
        #expect(messages.count == min(200, StoreLimits.standard.messagesPerConversation))
        #expect(zip(messages, messages.dropFirst()).allSatisfy { !MessengerStore.orders($1, before: $0) })
    }
}
