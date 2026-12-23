// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import RNSKit
import Testing

@Suite("Presentation of offline delivery")
struct OfflinePresentationTests {
    /// A Gregorian calendar in UTC, so times read the same on every machine.
    static var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// A UTC time on 11 December 2026 (or `day`).
    static func time(_ hour: Int, _ minute: Int, day: Int = 11) -> Date {
        utc.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    /// A received message as the store keeps it.
    static func received(sent: Date, received: Date?, route: DeliveryRoute? = .propagated, usesReceiveTime: Bool? = nil) -> StoredMessage {
        StoredMessage(
            peer: Fixture.destination(0xA1),
            direction: .inbound,
            text: "I left the map in the cabin.",
            date: usesReceiveTime == true ? (received ?? sent) : sent,
            senderDate: sent,
            signature: .valid,
            messageHash: Fixture.hash(0xA1),
            receivedAt: received,
            route: route,
            usesReceiveTime: usesReceiveTime
        )
    }

    // MARK: - Receipts

    @Test("What happens next: trying now, the scheduled time, waiting for the connection, or no promise")
    func retryTexts() {
        let locale = Locale(identifier: "en_GB")
        let now = Self.time(10, 10)
        let sent = Self.time(10, 8)
        /// The receipt of a message in `state`, with its transfer and next step.
        func receipt(_ state: DeliveryState, transfer: OutboundTransferState? = nil, attempt: OutboundAttemptState?) -> DeliveryReceipt {
            DeliveryReceipt(message: Self.outgoing(sent: sent, state: state), now: now, calendar: Self.utc, locale: locale,
                            transfer: transfer, attempt: attempt)
        }
        #expect(receipt(.queued, transfer: .interrupted, attempt: .trying).interruptionText == "Transfer interrupted. Trying again now…")
        let waiting = receipt(.retrying(.unreachable), transfer: .interrupted, attempt: .scheduled(at: Self.time(10, 14)))
        #expect(waiting.interruptionText == "Transfer interrupted. Next attempt at 10:14.")
        // The time shows once, in the line of the transfer.
        #expect(waiting.note == "No relay answered.")
        #expect(waiting.spokenText == "Retrying delivery. No relay answered. Transfer interrupted. Next attempt at 10:14.")
        #expect(receipt(.queued, transfer: .interrupted, attempt: .waitingForConnection).interruptionText
            == "Transfer interrupted. Waiting for a connection to the server.")
        #expect(receipt(.queued, transfer: .interrupted, attempt: nil).interruptionText
            == "Transfer interrupted. Retrying while the app is open.")
        #expect(receipt(.retrying(.noRelay), attempt: .scheduled(at: Self.time(10, 14))).note
            == "The recipient couldn’t be reached directly. Next attempt at 10:14.")
        #expect(receipt(.storageUnconfirmed, attempt: .trying).note
            == "The relay stopped responding before confirming storage. Trying again now…")
        #expect(receipt(.retrying(.declined), attempt: .scheduled(at: Self.time(10, 3).addingTimeInterval(24 * 3600))).note
            == "The relay declined this attempt. Next attempt tomorrow at 10:03.")
        // A bar takes the place of the text, and a message that went out has neither.
        let progress = OutboundTransferState.progress(TransferProgress(completed: 1, total: 4))
        #expect(receipt(.queued, transfer: progress, attempt: .trying).interruptionText == nil)
        #expect(receipt(.sent(at: sent), transfer: .interrupted, attempt: .trying).interruptionText == nil)
    }

    @Test("A retry note splits before the sentence about what happens next, whose time keeps its preposition")
    func retryNoteLines() throws {
        let now = Self.time(23, 50)
        /// The receipt of a message to Alice in `state` at 23:50.
        func receipt(_ state: DeliveryState, transfer: OutboundTransferState? = nil, _ attempt: OutboundAttemptState?) -> DeliveryReceipt {
            DeliveryReceipt(message: Self.outgoing(sent: Self.time(23, 48), state: state), recipientName: "Alice", now: now, calendar: Self.utc,
                            locale: Locale(identifier: "en_GB"), transfer: transfer, attempt: attempt)
        }
        let today = receipt(.retrying(.recipientUnreachable), .scheduled(at: Self.time(23, 54)))
        #expect(today.note == "Alice couldn’t be reached directly. Next attempt at 23:54.")
        let lines = try #require(RetryNoteLines(today.note ?? "", nextStep: today.nextStep))
        #expect(lines.reason == "Alice couldn’t be reached directly.")
        #expect(lines.next == "Next attempt at\u{00A0}23:54.")
        // Across midnight the day is part of the sentence.
        let tomorrow = receipt(.retrying(.recipientUnreachable), .scheduled(at: Self.time(0, 4).addingTimeInterval(24 * 3600)))
        #expect(RetryNoteLines(tomorrow.note ?? "", nextStep: tomorrow.nextStep)?.next.hasPrefix("Next attempt tomorrow at\u{00A0}") == true)
        // An interrupted transfer tells it in its own line; the note is then one sentence.
        let interrupted = receipt(.retrying(.unreachable), transfer: .interrupted, .trying)
        #expect(RetryNoteLines(interrupted.interruptionText ?? "", nextStep: interrupted.nextStep)
            == RetryNoteLines("Transfer interrupted. Trying again now…", nextStep: "Trying again now…"))
        #expect(RetryNoteLines(interrupted.note ?? "", nextStep: interrupted.nextStep) == nil)
        // Notes without a next step stay one paragraph.
        for state in [DeliveryState.storedForDelivery(at: now), .relayFailed(.unreachable), .queued] {
            #expect(receipt(state, nil).nextStep == nil)
        }
    }

    @Test("Message info shows the next attempt only while one is scheduled")
    func nextAttemptRow() {
        let locale = Locale(identifier: "en_GB")
        let now = Self.time(10, 10)
        /// The Next attempt row of a message in `state`.
        func row(_ state: DeliveryState, _ attempt: OutboundAttemptState?) -> String? {
            OutboundMessageInfo(message: Self.outgoing(sent: Self.time(10, 8), state: state), now: now, calendar: Self.utc,
                                locale: locale, attempt: attempt).nextAttempt
        }
        let scheduled = OutboundAttemptState.scheduled(at: Self.time(10, 14))
        #expect(row(.retrying(.noRelay), scheduled) == "Today at 10:14")
        #expect(row(.waitingForPath, scheduled) == "Today at 10:14")
        #expect(row(.retrying(.noRelay), .trying) == nil)
        #expect(row(.queued, .waitingForConnection) == nil)
        #expect(row(.retrying(.noRelay), nil) == nil)
        #expect(row(.stopped, scheduled) == nil)
        // Across midnight the row names the day, and Trying until stays the deadline.
        let tomorrow = OutboundAttemptState.scheduled(at: Self.time(0, 5).addingTimeInterval(24 * 3600))
        let nextDay = row(.retrying(.unreachable), tomorrow)
        #expect(nextDay?.hasPrefix("Tomorrow at ") == true && nextDay?.hasSuffix("0:05") == true, "\(nextDay ?? "none")")
        let info = OutboundMessageInfo(message: Self.outgoing(sent: Self.time(10, 8), state: .retrying(.unreachable)), now: now,
                                       calendar: Self.utc, locale: locale, attempt: tomorrow)
        #expect(info.tryingUntil == "Tomorrow at 10:08")
    }

    @MainActor
    @Test("The model keeps what the engine does next until the message ends")
    func attemptStateInModel() throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        let model = MessengerModel(engine: MockMessengerEngine(ownDestination: Fixture.destination(0x99)), store: store)
        let id = UUID()
        let peer = Fixture.destination(0xB4)
        store.addOutbound(id: id, to: peer, text: "I'll leave the cabin key.", at: Date())
        /// What the model says about the stored message now.
        func state() -> OutboundAttemptState? { store.outboundMessage(id: id).flatMap(model.attemptState(for:)) }
        let scheduled = OutboundAttemptState.scheduled(at: Date(timeIntervalSince1970: 2_000))
        model.handle(.outboundSchedule(id: id, scheduled))
        #expect(state() == scheduled)
        model.handle(.outboundSchedule(id: id, .trying))
        #expect(state() == .trying)
        // Changes of the state are never spoken by themselves.
        #expect(model.announcement == nil)
        model.handle(.outboundSchedule(id: UUID(), .trying))
        #expect(model.outboundAttempts.count == 1)
        model.handle(.outbound(id: id, status: .delivered(at: Date())))
        #expect(state() == nil)
        #expect(model.outboundAttempts.isEmpty)
    }

    @Test("Offline receipts: texts, notes, Try again, and the two transition announcements")
    func offlineReceipts() {
        let date = Date(timeIntervalSince1970: 0)
        #expect(DeliveryReceipt(.preparing).text == "Preparing for offline delivery…")
        #expect(DeliveryReceipt(.sendingToRelay).text == "Sending to relay…")
        let stored = DeliveryReceipt(.storedForDelivery(at: date), recipientName: "Alice")
        #expect(stored.kind == .stored)
        #expect(stored.text == "Stored for delivery")
        #expect(stored.note == "Encrypted and ready for Alice to collect.")
        #expect(!stored.canRetry)
        #expect(DeliveryReceipt(.storedForDelivery(at: date), recipientName: nil).note
            == "Encrypted and ready for the recipient to collect.")
        let unconfirmed = DeliveryReceipt(.storageUnconfirmed)
        #expect(unconfirmed.text == "Storage unconfirmed")
        #expect(unconfirmed.note == "The relay stopped responding before confirming storage. Retrying while the app is open.")
        // Inside the window the engine retries an unconfirmed deposit by itself.
        #expect(!unconfirmed.canRetry)
        let noRelay = DeliveryReceipt(.relayFailed(.noRelay))
        #expect(noRelay.text == "Not delivered")
        #expect(noRelay.note == "No relay is available for offline delivery. Your message is saved on this device.")
        #expect(noRelay.canRetry)
        #expect(DeliveryReceipt(.relayFailed(.declined)).note
            == "The relay declined this message. Your message is saved on this device.")
        #expect(DeliveryReceipt(.failed(reason: "No path")).canRetry)
        #expect(stored.spokenText == "Stored for delivery. Encrypted and ready for Alice to collect.")
        #expect(DeliveryReceipt.transitionAnnouncement(for: .storedForDelivery(at: date)) == "Message stored for delivery.")
        #expect(DeliveryReceipt.transitionAnnouncement(for: .delivered(at: date)) == "Message delivered.")
        #expect(DeliveryReceipt.transitionAnnouncement(for: .sendingToRelay) == nil)
    }

    // MARK: - Inbox sync line

    @Test("The sync line: checking after 400 ms, progress, then nothing (no last-update row)")
    func syncLine() {
        let start = Date(timeIntervalSince1970: 1_000)
        let earlier = start.addingTimeInterval(-120)
        #expect(InboxSyncLine.make(progress: .idle, lastSuccess: nil, now: start) == .none)
        #expect(InboxSyncLine.make(progress: .idle, lastSuccess: earlier, now: start) == .none)
        #expect(InboxSyncLine.make(progress: .checking(since: start), lastSuccess: nil, now: start.addingTimeInterval(0.3)) == .none)
        #expect(InboxSyncLine.make(progress: .checking(since: start), lastSuccess: earlier, now: start.addingTimeInterval(0.3))
            == .none)
        #expect(InboxSyncLine.make(progress: .checking(since: start), lastSuccess: nil, now: start.addingTimeInterval(0.5)) == .checking)
        let downloading = InboxSyncLine.make(progress: .downloading(completed: 8, total: 12), lastSuccess: nil, now: start)
        #expect(downloading.title(now: start) == "Downloading messages…")
        #expect(downloading.countText == "8 of 12")
        #expect(InboxSyncLine.downloading(completed: 3, total: 0).countText == nil)
        #expect(InboxSyncLine.summaryText(messages: 12, chats: 3) == "12 new messages in 3 chats")
        #expect(InboxSyncLine.summaryText(messages: 1, chats: 1) == "1 new message in 1 chat")
        let settled = InboxSyncLine.make(progress: .finished(at: start, newMessages: 12, chats: 3), lastSuccess: start, now: start)
        #expect(settled == .none)
        #expect(settled.title(now: start) == nil)
        // An empty foreground check leaves no line either.
        let empty = InboxSyncLine.make(progress: .finished(at: start, newMessages: 0, chats: 0), lastSuccess: start, now: start)
        #expect(empty == .none)
    }

    @Test("Sync failures: titles, explanations, and the last successful time only after a success")
    func syncFailures() {
        let earlier = Date(timeIntervalSince1970: 880)
        let none = InboxSyncLine.make(progress: .failed(.noRelay), lastSuccess: nil, now: earlier)
        #expect(none.isProblem)
        #expect(none.title(now: earlier) == "Offline messages unavailable")
        #expect(none.detail == "No relay is available. You can still chat directly.")
        #expect(none.lastUpdated == nil)
        let interrupted = InboxSyncLine.make(progress: .failed(.interrupted), lastSuccess: earlier, now: earlier)
        #expect(interrupted.title(now: earlier) == "Couldn’t finish downloading")
        #expect(interrupted.detail == "The relay stopped responding. Downloaded messages are safe on this device.")
        #expect(interrupted.lastUpdated == earlier)
    }

    @Test("Relays known but not answering: its own title, the time of the next check, and Try again")
    func syncUnreachable() {
        let now = Self.time(14, 7)
        let retryAt = Self.time(14, 12)
        let line = InboxSyncLine.make(progress: .relayUnreachable(retryAt: retryAt), lastSuccess: nil, now: now)
        #expect(line == .unreachable(retryAt: retryAt, lastUpdated: nil))
        #expect(line.isProblem)
        #expect(line.title(now: now) == "Relay not responding")
        let detail = try? #require(line.detail(now: now))
        #expect(detail?.hasPrefix("No relay answered. Checking again at ") == true)
        #expect(detail?.hasSuffix(" You can still chat directly.") == true)
        #expect(line.detail(now: retryAt.addingTimeInterval(1)) == "No relay answered. Checking again shortly. You can still chat directly.")
        #expect(!InboxSyncProgress.relayUnreachable(retryAt: retryAt).isActive)
    }

    @MainActor
    @Test("Automatic relay retries that fail again stay quiet; a new failure is announced once")
    func unreachableAnnouncements() throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        let model = MessengerModel(engine: MockMessengerEngine(ownDestination: Fixture.destination(0x99)), store: store)
        model.handle(.inboxSync(.checking))
        model.handle(.inboxSync(.relayUnreachable(retryAt: Date(timeIntervalSince1970: 2_000))))
        #expect(model.announcement?.text == "Relay not responding.")
        let first = model.announcement?.id
        model.handle(.inboxSync(.relayUnreachable(retryAt: Date(timeIntervalSince1970: 3_000))))
        #expect(model.announcement?.id == first)
        #expect(model.inboxSync == .relayUnreachable(retryAt: Date(timeIntervalSince1970: 3_000)))
    }

    // MARK: - Retry window

    /// An outgoing message sent at `sent`, in `state`.
    static func outgoing(sent: Date, state: DeliveryState, lastAttempt: Date? = nil) -> StoredMessage {
        var message = StoredMessage(peer: Fixture.destination(0xB4), direction: .outbound, text: "I'll leave the cabin key.",
                                    date: sent, delivery: state)
        message.retryStartedAt = sent
        message.retryUntil = sent.addingTimeInterval(24 * 3600)
        message.lastAttemptAt = lastAttempt
        return message
    }

    @Test("Retry receipts: neutral while trying, Trying until after one hour, red with the reason at the end, Sending stopped")
    func retryReceipts() {
        let sent = Self.time(14, 6)
        let locale = Locale(identifier: "en_GB")
        let waiting = Self.outgoing(sent: sent, state: .waitingForPath)
        let early = DeliveryReceipt(message: waiting, now: sent.addingTimeInterval(59 * 60), calendar: Self.utc, locale: locale)
        #expect(early.text == "Waiting for path")
        #expect(early.deadlineText == nil)
        let late = DeliveryReceipt(message: waiting, now: Self.time(20, 6), calendar: Self.utc, locale: locale)
        #expect(late.deadlineText == "Trying until tomorrow at 14:06")
        #expect(late.spokenText == "Waiting for path. Trying until tomorrow at 14:06")
        let retrying = DeliveryReceipt(.retrying(.noRelay))
        #expect(retrying.kind == .retrying)
        #expect(retrying.text == "Retrying delivery")
        #expect(retrying.note == "The recipient couldn’t be reached directly. Retrying while the app is open.")
        #expect(DeliveryReceipt(.retrying(.declined)).note == "The relay declined this attempt. Retrying while the app is open.")
        let expired = DeliveryReceipt(.failed(reason: "No path to the recipient after 24 hours"))
        #expect(expired.kind == .failed)
        #expect(expired.text == "Not delivered: No path to the recipient after 24 hours.")
        #expect(expired.canRetry)
        #expect(DeliveryReceipt(.failed(reason: "Delivery was not confirmed within 24 hours")).text
            == "Not delivered: Delivery was not confirmed within 24 hours.")
        let stopped = DeliveryReceipt(.stopped)
        #expect(stopped.kind == .stopped)
        #expect(stopped.text == "Not delivered: Sending stopped.")
        #expect(stopped.canRetry)
        #expect(DeliveryReceipt.transitionAnnouncement(for: .stopped) == "Sending stopped.")
    }

    @Test("Message menus follow the board: actions and order by state")
    func messageActions() {
        let sent = Self.time(14, 6)
        func actions(_ state: DeliveryState) -> [MessageAction] {
            MessageAction.actions(for: Self.outgoing(sent: sent, state: state))
        }
        #expect(actions(.queued) == [.copy, .stopSending, .info])
        #expect(actions(.waitingForPath) == [.copy, .stopSending, .info])
        #expect(actions(.preparing) == [.copy, .stopSending, .info])
        #expect(actions(.sendingToRelay) == [.copy, .stopSending, .info])
        #expect(actions(.storageUnconfirmed) == [.copy, .stopSending, .info])
        #expect(actions(.retrying(.noRelay)) == [.copy, .stopSending, .info])
        #expect(actions(.sent(at: sent)) == [.copy, .info])
        #expect(actions(.storedForDelivery(at: sent)) == [.copy, .info])
        #expect(actions(.delivered(at: sent)) == [.copy, .info])
        #expect(actions(.failed(reason: "No path to the recipient after 24 hours")) == [.copy, .tryAgain, .info, .deleteMessage])
        #expect(actions(.stopped) == [.copy, .tryAgain, .info, .deleteMessage])
        let valid = Self.received(sent: sent, received: sent)
        #expect(MessageAction.actions(for: valid) == [.copy, .info])
        var invalid = valid
        invalid.signature = .invalid
        #expect(MessageAction.actions(for: invalid) == [.showMessage, .info])
        #expect(MessageAction.actions(for: invalid, isRevealed: true) == [.copy, .hideMessage, .info])
        #expect(MessageAction.stopSending.title == "Stop sending")
    }

    @Test("Message info of a retrying message: send time, deadline, last attempt, and the foreground hint")
    func outboundInfo() {
        let sent = Self.time(14, 6)
        let locale = Locale(identifier: "en_GB")
        let now = Self.time(20, 6)
        let fresh = OutboundMessageInfo(message: Self.outgoing(sent: sent, state: .queued), now: sent, calendar: Self.utc, locale: locale)
        #expect(fresh.sent == "Today at 14:06")
        #expect(fresh.tryingUntil == "Tomorrow at 14:06")
        #expect(fresh.lastAttempt == "No attempts yet")
        #expect(fresh.hint == OutboundMessageInfo.retryHint)
        #if os(macOS)
        #expect(OutboundMessageInfo.retryHint == "MagHop retries while it’s running, also with its window closed. Quitting MagHop stops the retries until it opens again.")
        #else
        #expect(OutboundMessageInfo.retryHint == "MagHop retries while the app is open.")
        #endif
        let waiting = OutboundMessageInfo(
            message: Self.outgoing(sent: sent, state: .waitingForPath, lastAttempt: Self.time(20, 2)), now: now,
            calendar: Self.utc, locale: locale
        )
        #expect(waiting.status == "Waiting for path")
        #expect(waiting.lastAttempt == "Today at 20:02")
        var legacy = Self.outgoing(sent: sent, state: .waitingForPath)
        legacy.retryStartedAt = nil
        #expect(OutboundMessageInfo(message: legacy, now: now, calendar: Self.utc, locale: locale).lastAttempt == "Unavailable")
        let expired = OutboundMessageInfo(
            message: Self.outgoing(sent: sent, state: .failed(reason: "No path to the recipient after 24 hours")),
            now: Self.time(15, 0, day: 12), calendar: Self.utc, locale: locale
        )
        #expect(expired.tryingUntil == nil)
        #expect(expired.hint == nil)
        #expect(expired.windowEnded == "Today at 14:06")
    }

    @MainActor
    @Test("A partial download, then Try again: 8 messages kept, 4 more in 2 chats, then up to date")
    func partialDownloadRetry() async throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        let engine = MockMessengerEngine(ownDestination: Fixture.destination(0x99))
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let model = MessengerModel(engine: engine, store: store, now: { now })
        let batch = DemoNetwork.offlineBatch
        func deliver(_ items: [DemoNetwork.OfflineItem]) {
            for item in items {
                model.handle(.received(item.inboundMessage(now: now, route: .propagated, receivedAt: now)))
            }
        }
        model.handle(.connection(.connected))

        model.handle(.inboxSync(.checking))
        deliver(batch.filter(\.isInPartialDownload))
        model.handle(.inboxSync(.failed(.interrupted)))
        #expect(model.announcement?.text == "Couldn’t finish downloading.")
        #expect(model.peers.reduce(0) { $0 + $1.unreadCount } == 8)

        await model.retryInboxSync()
        model.handle(.inboxSync(.checking))
        // The relay sends the whole batch again; only the four missing messages are new.
        deliver(batch)
        model.handle(.inboxSync(.finished(at: now, downloaded: batch.count)))
        #expect(model.announcement?.text == "4 new messages in 2 chats.")
        #expect(model.mobileChatsSyncStatus(now: now).result == "4 new messages in 2 chats")
        #expect(model.peers.reduce(0) { $0 + $1.unreadCount } == 12)

        await model.retryInboxSync()
        model.handle(.inboxSync(.checking))
        model.handle(.inboxSync(.finished(at: now, downloaded: 0)))
        #expect(model.announcement?.text == "Up to date.")
        // An empty manual check shows Up to date for 2.6 seconds, then leaves no last-update row.
        #expect(model.mobileChatsSyncStatus(now: now.addingTimeInterval(2.5)).result == "Up to date")
        #expect(model.mobileChatsSyncStatus(now: now.addingTimeInterval(2.6)).result == nil)
        #expect(model.inboxSyncLine(now: now) == .none)
    }

    @MainActor
    @Test("Reading a chat of a downloaded batch clears its unread count, notification and badge")
    func batchClearsWhenRead() async throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        let engine = MockMessengerEngine(ownDestination: Fixture.destination(0x99))
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let model = MessengerModel(engine: engine, store: store, now: { now })
        let notifier = RecordingNotifier()
        model.enableNotifications(notifier)
        let alice = Fixture.destination(0xA1)

        model.handle(.inboxSync(.checking))
        model.handle(.received(InboundMessage(
            messageHash: Fixture.hash(0xA1), source: alice, sentAt: now.addingTimeInterval(-600),
            receivedAt: now, title: "", content: "I left the map in the cabin.", signature: .valid,
            route: .propagated
        )))
        model.handle(.inboxSync(.finished(at: now, downloaded: 1)))
        await expectEventually { notifier.badges.last == 1 }

        model.openConversation(with: alice)
        model.closeConversation(with: alice)
        #expect(model.totalUnreadCount == 0)
        await expectEventually { notifier.badges.last == 0 }
        await expectEventually { notifier.removed == [alice] }
    }

    // MARK: - Message info

    @Test("Message info on one day: Today at both times, route and signature")
    func messageInfoSameDay() {
        let message = Self.received(sent: Self.time(8, 46), received: Self.time(9, 41))
        let info = MessageInfo(message: message, now: Self.time(9, 45), calendar: Self.utc, locale: Locale(identifier: "en_GB"))
        // The time style follows the locale's data ("8:46" or "08:46").
        #expect(info.sent?.hasPrefix("Today at ") == true && info.sent?.hasSuffix("8:46") == true)
        #expect(info.received?.hasPrefix("Today at ") == true && info.received?.hasSuffix("9:41") == true)
        #expect(info.route == "Offline delivery")
        #expect(info.signature == "Valid signature")
        #expect(message.isLate)
    }

    @Test("Message info across midnight shows the local date of both times")
    func messageInfoAcrossDays() throws {
        let message = Self.received(sent: Self.time(23, 50, day: 10), received: Self.time(0, 5))
        let info = MessageInfo(message: message, now: Self.time(0, 10), calendar: Self.utc, locale: Locale(identifier: "en_GB"))
        let sent = try #require(info.sent)
        let received = try #require(info.received)
        #expect(!sent.hasPrefix("Yesterday") && !received.hasPrefix("Today"))
        #expect(sent.contains("10") && sent.contains("Dec") && sent.contains("2026") && sent.hasSuffix("23:50"))
        #expect(received.contains("11") && received.contains("Dec") && received.hasSuffix(":05"))
    }

    @Test("An unusable sender time is replaced by the receive time, labelled Received")
    func messageInfoUnusableTime() {
        let message = Self.received(sent: Self.time(9, 41, day: 14), received: Self.time(9, 41), usesReceiveTime: true)
        let info = MessageInfo(message: message, now: Self.time(9, 45), calendar: Self.utc, locale: Locale(identifier: "en_GB"))
        #expect(info.sent == nil)
        #expect(info.received?.hasPrefix("Today at ") == true && info.received?.hasSuffix("9:41") == true)
        #expect(MessageInfo.timeLabel(for: message, time: "09:41") == "Received 09:41")
        #expect(MessageInfo.timeLabel(for: Self.received(sent: Self.time(8, 46), received: Self.time(9, 41)), time: "08:46") == "08:46")
    }

    @Test("A message that goes directly only names the contact, never a relay")
    func recipientUnreachable() {
        let state = DeliveryState.retrying(.recipientUnreachable)
        #expect(DeliveryReceipt(state, recipientName: "Maya").note == "Maya couldn’t be reached directly. Retrying while the app is open.")
        #expect(DeliveryReceipt(state, recipientName: " ", retryText: nil).note == "The recipient couldn’t be reached directly.")
        // The owner's relay is not involved either.
        #expect(DeliveryReceipt(state, recipientName: "Maya", chosenRelayName: "Home Relay", retryText: "Trying again now…").note
            == "Maya couldn’t be reached directly. Trying again now…")
        #expect(MessengerStore.expiryReason(for: state) == "Transfer timed out after 24 hours")
    }

    @Test("Retry copy: a relay is named only when one was tried, then exactly one sentence of the scheduler")
    func retryCopy() {
        let locale = Locale(identifier: "en_GB")
        let now = Self.time(10, 10)
        /// The line under a message to Maya whose attempt failed.
        func note(_ failure: RelayFailure, relay: String? = nil, name: String? = "Maya", _ attempt: OutboundAttemptState?) -> String? {
            DeliveryReceipt(message: Self.outgoing(sent: Self.time(10, 8), state: .retrying(failure)), recipientName: name, now: now,
                            calendar: Self.utc, locale: locale, chosenRelayName: relay, attempt: attempt).note
        }
        let scheduled = OutboundAttemptState.scheduled(at: Self.time(10, 14))
        // The examples of design/Implementation-review-2026-12-22.md.
        #expect(note(.recipientUnreachable, scheduled) == "Maya couldn’t be reached directly. Next attempt at 10:14.")
        #expect(note(.unreachable, .trying) == "No relay answered. Trying again now…")
        #expect(note(.unreachable, relay: "Home Relay", nil) == "Home Relay isn’t responding. Retrying while the app is open.")
        // No relay could be tried: only the direct attempt failed, also with a chosen relay.
        #expect(note(.noRelay, scheduled) == "Maya couldn’t be reached directly. Next attempt at 10:14.")
        #expect(note(.noRelay, relay: "Home Relay", .waitingForConnection)
            == "Maya couldn’t be reached directly. Waiting for a connection to the server.")
        #expect(note(.noRelay, name: " ", nil) == "The recipient couldn’t be reached directly. Retrying while the app is open.")
        // Every pair is a reason and one sentence about what happens next.
        let steps: [OutboundAttemptState?] = [scheduled, .trying, .waitingForConnection, nil]
        for failure in [RelayFailure.noRelay, .unreachable, .declined, .recipientUnreachable] {
            for relay in [nil, "Home Relay"] {
                for step in steps {
                    let next = OutboundRetryText.next(step, now: now, calendar: Self.utc, locale: locale)
                    let text = note(failure, relay: relay, step) ?? ""
                    #expect(text.hasSuffix(". " + next) && text.components(separatedBy: ". ").count == 2, "\(text)")
                }
            }
        }
    }

    @Test("Route and signature texts, including unknown values")
    func routeAndSignature() {
        #expect(MessageInfo.routeText(.direct) == "Direct link")
        #expect(MessageInfo.routeText(.opportunistic) == "Direct")
        #expect(MessageInfo.routeText(nil) == "Not recorded")
        #expect(MessageInfo.signatureText(.invalid) == "Invalid signature")
        #expect(MessageInfo.signatureText(.unknownSender) == "Not verified yet")
    }

    // MARK: - Relay row

    @Test("The Offline delivery row: named, unnamed, none, and disconnected")
    func relayRow() {
        let named = RelayStatusPresentation(relay: DemoNetwork.northRidge, isConnected: true)
        #expect(named.title == "Via North Ridge")
        #expect(named.detail == "Relay selected automatically.")
        #expect(named.isAvailable)
        let unnamed = RelayStatusPresentation(relay: RelaySelection(destination: Fixture.destination(1), name: "  ", hops: 1), isConnected: true)
        #expect(unnamed.title == "Via an automatic relay")
        let none = RelayStatusPresentation(relay: nil, isConnected: true)
        #expect(none.title == "Not available")
        #expect(none.detail == "Direct messaging is still available.")
        let offline = RelayStatusPresentation(relay: DemoNetwork.northRidge, isConnected: false)
        #expect(offline.title == "Not available")
        #expect(offline.detail == "Connect to check for a relay.")
    }

    // MARK: - Demo scenarios

    @Test("Every board scenario is reachable by name")
    func scenarioNames() {
        let names = [
            "off-queued", "off-direct", "off-direct-long", "off-quick", "off-waiting-path", "off-waiting-link", "off-prepare", "off-upload", "off-stored", "off-proof", "off-no-relay", "off-unconfirmed",
            "off-declined", "off-check", "off-batch", "off-done", "off-updated", "off-sync-none", "off-sync-fail",
            "off-late", "off-info", "off-received", "off-overnight", "off-route", "off-auto-route", "off-no-route", "composer",
        ]
        for name in names {
            let scenario = DemoScenario(rawValue: name)
            #expect(scenario?.usesOfflineNetwork == true, "\(name)")
        }
        #expect(DemoScenario.offSyncNone.relay == nil)
        #expect(DemoScenario.offAutoRoute.relay?.name == nil)
        #expect(DemoNetwork.offlineBatch.filter(\.isInPartialDownload).count == 8)
        let remaining = DemoNetwork.offlineBatch.filter { !$0.isInPartialDownload }
        #expect(remaining.count == 4)
        #expect(Set(remaining.map(\.peerIndex)).count == 2)
    }
}
