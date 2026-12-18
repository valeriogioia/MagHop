// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import Testing

/// An engine that records the calls of the app model, with delivery receipts.
final class ReceiptRecordingEngine: MessengerEngine, DeliveryReceiptHandling, @unchecked Sendable {
    /// One call the model made.
    enum Call: Equatable {
        case start
        case send(id: UUID, content: String)
        case stopSending(UUID)
        case requests(Bool)
        case requestsFor(UUID, Bool)
        case receipt(id: UUID, to: Data, hashes: [Data], issuedAt: Date, retryUntil: Date)
    }

    private let lock = NSLock()
    private var recorded: [Call] = []
    let ownDestination = Data(repeating: 0x99, count: 16)
    let maximumContentLength = 1000

    /// Every call so far.
    var calls: [Call] {
        lock.withLock { recorded }
    }

    /// The receipt calls so far.
    var receipts: [(id: UUID, to: Data, hashes: [Data], issuedAt: Date, retryUntil: Date)] {
        calls.compactMap {
            if case .receipt(let id, let to, let hashes, let issuedAt, let retryUntil) = $0 { return (id, to, hashes, issuedAt, retryUntil) }
            return nil
        }
    }

    /// Records a call.
    private func record(_ call: Call) {
        lock.withLock { recorded.append(call) }
    }

    /// Returns a stream that never yields: the tests hand events to the model directly.
    func events() -> AsyncStream<MessengerEvent> {
        AsyncStream { _ in }
    }

    /// Records the start.
    func start(servers: [ServerEndpoint], displayName: String, knownPeers: [Data]) async {
        record(.start)
    }

    /// Does nothing.
    func updateServers(_ servers: [ServerEndpoint]) async {}

    /// Does nothing.
    func stop() async {}

    /// Does nothing.
    func announce() async {}

    /// Records the message.
    func send(id: UUID, to destination: Data, content: String, sentAt: Date, retryUntil: Date?) async {
        record(.send(id: id, content: content))
    }

    /// Records the stop.
    func stopSending(id: UUID) async {
        record(.stopSending(id))
    }

    /// Does nothing.
    func checkForMessages() async {}

    /// Records the setting.
    func setRequestsDeliveryReceipts(_ enabled: Bool) async {
        record(.requests(enabled))
    }

    /// Records the choice.
    func setRequestsDeliveryReceipt(_ requests: Bool, forMessage id: UUID) async {
        record(.requestsFor(id, requests))
    }

    /// Records the receipt.
    func sendDeliveryReceipt(id: UUID, to destination: Data, messageHashes: [Data], issuedAt: Date, retryUntil: Date) async {
        record(.receipt(id: id, to: destination, hashes: messageHashes, issuedAt: issuedAt, retryUntil: retryUntil))
    }
}

@MainActor
@Suite("Delivery receipts in the app model")
struct DeliveryReceiptModelTests {
    nonisolated static let now = Date(timeIntervalSince1970: 1_800_000_000)
    nonisolated static let peer = Data(repeating: 0x11, count: 16)
    nonisolated static let other = Data(repeating: 0x22, count: 16)
    nonisolated static let relay = Data(repeating: 0x33, count: 16)

    /// A model over a fresh store and a recording engine, launched.
    struct Harness {
        let directory: TemporaryDirectory
        let store: MessengerStore
        let engine: ReceiptRecordingEngine
        let model: MessengerModel

        @MainActor
        init(directory: TemporaryDirectory? = nil, launch: Bool = true) async throws {
            self.directory = try directory ?? TemporaryDirectory()
            store = try MessengerStore(directory: self.directory.url)
            var settings = store.settings
            settings.displayName = "Tester"
            settings.endpoint = NodeEndpoint(host: "192.0.2.10", port: 4242)
            store.updateSettings(settings)
            engine = ReceiptRecordingEngine()
            model = MessengerModel(engine: engine, store: store, now: { DeliveryReceiptModelTests.now })
            if launch {
                await model.launch()
            }
        }

        /// Sends a message and lets the engine report its hash.
        @MainActor
        func sendMessage(_ text: String, to peer: Data = DeliveryReceiptModelTests.peer, requests: Bool = true) async -> (UUID, Data) {
            #expect(await model.send(text, to: peer))
            let id = try! #require(model.messages(with: peer).last?.id)
            let hash = Data(SHA256Like.hash(text))
            model.handle(.outboundMessage(id: id, messageHash: hash, requestsReceipt: requests))
            return (id, hash)
        }

        /// The stored message.
        @MainActor
        func message(_ id: UUID, peer: Data = DeliveryReceiptModelTests.peer) -> StoredMessage? {
            model.messages(with: peer).first { $0.id == id }
        }

        /// A message from `source` collected as `route`.
        static func inbound(
            _ hash: Data, from source: Data = DeliveryReceiptModelTests.peer, route: DeliveryRoute = .propagated,
            marker: Bool = true, signature: MessageSignature = .valid
        ) -> InboundMessage {
            InboundMessage(
                messageHash: hash, source: source, sentAt: DeliveryReceiptModelTests.now.addingTimeInterval(-600),
                receivedAt: DeliveryReceiptModelTests.now, title: "", content: "Hi", signature: signature, route: route,
                requestsDeliveryReceipt: marker
            )
        }
    }

    /// Waits until the recording engine has `count` receipts, or a moment passes.
    func receipts(_ engine: ReceiptRecordingEngine, count: Int) async -> Bool {
        for _ in 0..<100 where engine.receipts.count < count {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return engine.receipts.count == count
    }

    @Test("The setting defaults to on, reaches the engine at start, persists, and is reciprocal")
    func settingReachesEngine() async throws {
        let harness = try await Harness()
        #expect(harness.model.sendsDeliveryReceipts)
        #expect(harness.engine.calls.first == .requests(true))
        await harness.model.setSendsDeliveryReceipts(false)
        #expect(harness.engine.calls.last == .requests(false))
        let reopened = try await Harness(directory: harness.directory, launch: false)
        #expect(!reopened.model.sendsDeliveryReceipts)
        #expect(!reopened.store.settings.sendsDeliveryReceipts)
    }

    @Test("A matching receipt upgrades a stored message to delivered, keeping its relay details, and stops its attempts")
    func receiptDelivers() async throws {
        let harness = try await Harness()
        let (id, hash) = await harness.sendMessage("Stored")
        #expect(harness.message(id)?.outboundHash == hash)
        #expect(harness.message(id)?.requestsReceipt == true)
        let storedAt = Self.now.addingTimeInterval(-3600)
        harness.model.handle(.outbound(id: id, status: .storedForDelivery(at: storedAt, node: Self.relay)))
        harness.model.handle(.deliveryReceipt(IncomingDeliveryReceipt(
            source: Self.peer, messageHashes: [hash], receivedAt: Self.now, route: .propagated
        )))
        let message = try #require(harness.message(id))
        #expect(message.delivery == .delivered(at: Self.now))
        #expect(message.confirmation == DeliveryConfirmation(source: .deliveryReceipt, confirmedAt: Self.now))
        #expect(message.route == .propagated)
        #expect(message.storedOnRelayAt == storedAt)
        #expect(message.storedOnRelay == Self.relay)
        #expect(harness.model.peers.first { $0.destination == Self.peer }?.unreadCount == 0)
        #expect(harness.model.messages(with: Self.peer).count == 1)
        for _ in 0..<50 where !harness.engine.calls.contains(.stopSending(id)) {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(harness.engine.calls.contains(.stopSending(id)))

        // A second receipt changes nothing; a later proof does not replace the source.
        harness.model.handle(.deliveryReceipt(IncomingDeliveryReceipt(
            source: Self.peer, messageHashes: [hash], receivedAt: Self.now.addingTimeInterval(60), route: .direct
        )))
        harness.model.handle(.outbound(id: id, status: .delivered(at: Self.now.addingTimeInterval(90))))
        #expect(harness.message(id)?.delivery == .delivered(at: Self.now))
        #expect(harness.message(id)?.confirmation?.source == .deliveryReceipt)
    }

    @Test("A direct proof records its own confirmation source")
    func proofSource() async throws {
        let harness = try await Harness()
        let (id, _) = await harness.sendMessage("Direct")
        harness.model.handle(.outbound(id: id, status: .delivered(at: Self.now)))
        #expect(harness.message(id)?.confirmation == DeliveryConfirmation(source: .deliveryProof, confirmedAt: Self.now))
    }

    @Test("Receipts from another sender, for unknown hashes, or for messages that did not ask are ignored")
    func receiptRejections() async throws {
        let harness = try await Harness()
        let (id, hash) = await harness.sendMessage("To peer")
        let (unrequested, unrequestedHash) = await harness.sendMessage("No request", requests: false)
        for message in [id, unrequested] {
            harness.model.handle(.outbound(id: message, status: .storedForDelivery(at: Self.now, node: Self.relay)))
        }
        harness.model.handle(.deliveryReceipt(IncomingDeliveryReceipt(
            source: Self.other, messageHashes: [hash], receivedAt: Self.now, route: .propagated
        )))
        harness.model.handle(.deliveryReceipt(IncomingDeliveryReceipt(
            source: Self.peer, messageHashes: [Data(repeating: 0xEE, count: 32), Data(count: 5), unrequestedHash],
            receivedAt: Self.now, route: .propagated
        )))
        #expect(harness.message(id)?.delivery == .storedForDelivery(at: Self.now))
        #expect(harness.message(unrequested)?.delivery == .storedForDelivery(at: Self.now))
        #expect(harness.model.messages(with: Self.other).isEmpty)
        #expect(!harness.engine.calls.contains(.stopSending(id)))
    }

    @Test("A valid receipt still wins after the window ended or the user stopped")
    func lateReceiptWins() async throws {
        let harness = try await Harness()
        let (failed, failedHash) = await harness.sendMessage("Failed")
        harness.model.handle(.outbound(id: failed, status: .failed(reason: "No path to the recipient")))
        let (stopped, stoppedHash) = await harness.sendMessage("Stopped")
        #expect(await harness.model.stopSending(messageID: stopped))
        harness.model.handle(.deliveryReceipt(IncomingDeliveryReceipt(
            source: Self.peer, messageHashes: [failedHash, stoppedHash], receivedAt: Self.now, route: .propagated
        )))
        #expect(harness.message(failed)?.delivery == .delivered(at: Self.now))
        #expect(harness.message(stopped)?.delivery == .delivered(at: Self.now))
        // Delivered messages offer neither Try again nor Delete.
        #expect(harness.message(failed)?.isLocallyDeletable == false)
    }

    @Test("A message collected from a relay with the marker gets one receipt; direct, unmarked, and invalid ones none")
    func answersRelayDownloads() async throws {
        let harness = try await Harness()
        let relayed = Data(repeating: 0xA1, count: 32)
        let second = Data(repeating: 0xA2, count: 32)
        harness.model.handle(.inboxSync(.checking))
        harness.model.handle(.received(Harness.inbound(relayed)))
        harness.model.handle(.received(Harness.inbound(second)))
        harness.model.handle(.received(Harness.inbound(relayed)))
        harness.model.handle(.received(Harness.inbound(Data(repeating: 0xB1, count: 32), route: .direct)))
        harness.model.handle(.received(Harness.inbound(Data(repeating: 0xB2, count: 32), marker: false)))
        harness.model.handle(.received(Harness.inbound(Data(repeating: 0xB3, count: 32), signature: .invalid)))
        harness.model.handle(.inboxSync(.finished(at: Self.now, downloaded: 2)))
        #expect(await receipts(harness.engine, count: 1))
        let receipt = try #require(harness.engine.receipts.first)
        #expect(receipt.to == Self.peer)
        #expect(receipt.hashes == [relayed, second])
        #expect(receipt.issuedAt == Self.now)
        #expect(receipt.retryUntil == Self.now.addingTimeInterval(MessengerModel.receiptWindow))
        // Receipts never appear in the chat: only the two received texts.
        #expect(harness.model.messages(with: Self.peer).count == 5)

        // The same message downloaded again after a relaunch is not answered twice.
        let relaunched = try await Harness(directory: harness.directory)
        #expect(await receipts(relaunched.engine, count: 1))
        #expect(relaunched.engine.receipts.first?.id == receipt.id)
        #expect(relaunched.engine.receipts.first?.hashes == receipt.hashes)
        relaunched.model.handle(.received(Harness.inbound(relayed)))
        relaunched.model.handle(.inboxSync(.finished(at: Self.now, downloaded: 0)))
        try await Task.sleep(nanoseconds: 200_000_000)
        #expect(relaunched.engine.receipts.count == 1)
    }

    @Test("A finished receipt is forgotten; its events never touch a conversation")
    func receiptOutcome() async throws {
        let harness = try await Harness()
        harness.model.handle(.received(Harness.inbound(Data(repeating: 0xC1, count: 32))))
        harness.model.handle(.inboxSync(.finished(at: Self.now, downloaded: 1)))
        #expect(await receipts(harness.engine, count: 1))
        let id = try #require(harness.engine.receipts.first?.id)
        harness.model.handle(.outboundAttempt(id: id, at: Self.now))
        harness.model.handle(.outbound(id: id, status: .storedForDelivery(at: Self.now, node: Self.relay)))
        harness.model.saveNow()
        #expect(harness.model.messages(with: Self.peer).count == 1)
        let relaunched = try await Harness(directory: harness.directory)
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(relaunched.engine.receipts.isEmpty)
    }

    @Test("A message verified later is answered then; support is recorded only from verified markers")
    func verificationAndSupport() async throws {
        let harness = try await Harness()
        #expect(harness.model.receiptSupport(of: Self.peer) == .notSeenYet)
        harness.model.handle(.received(Harness.inbound(Data(repeating: 0xD0, count: 32), from: Self.other, route: .direct, signature: .invalid)))
        #expect(harness.model.receiptSupport(of: Self.other) == .notSeenYet)
        let pending = Data(repeating: 0xD1, count: 32)
        harness.model.handle(.received(Harness.inbound(pending, signature: .unknownSender)))
        #expect(harness.model.receiptSupport(of: Self.peer) == .notSeenYet)
        harness.model.handle(.signatureUpdated(messageHash: pending, signature: .valid))
        #expect(harness.model.receiptSupport(of: Self.peer) == .supported(since: Self.now))
        #expect(ReceiptSupport.supported(since: Self.now).text == "Supported")
        #expect(ReceiptSupport.notSeenYet.text == "Not seen yet")
        harness.model.handle(.inboxSync(.finished(at: Self.now, downloaded: 1)))
        #expect(await receipts(harness.engine, count: 1))
        #expect(harness.engine.receipts.first?.hashes == [pending])
        // A direct message with the marker shows support too, without a receipt.
        harness.model.handle(.received(Harness.inbound(Data(repeating: 0xD2, count: 32), from: Self.other, route: .direct)))
        #expect(harness.model.receiptSupport(of: Self.other) == .supported(since: Self.now))
        let reopened = try await Harness(directory: harness.directory, launch: false)
        #expect(reopened.model.receiptSupport(of: Self.other) == .supported(since: Self.now))
    }

    @Test("Turning receipts off drops queued and pending receipts, and turning them on never sends a backlog")
    func reciprocityAndNoBacklog() async throws {
        let harness = try await Harness()
        harness.model.handle(.received(Harness.inbound(Data(repeating: 0xE1, count: 32))))
        harness.model.handle(.inboxSync(.finished(at: Self.now, downloaded: 1)))
        #expect(await receipts(harness.engine, count: 1))
        let pendingID = try #require(harness.engine.receipts.first?.id)
        harness.model.handle(.received(Harness.inbound(Data(repeating: 0xE2, count: 32))))

        await harness.model.setSendsDeliveryReceipts(false)
        #expect(harness.engine.calls.contains(.stopSending(pendingID)))
        harness.model.handle(.received(Harness.inbound(Data(repeating: 0xE3, count: 32))))
        harness.model.handle(.inboxSync(.finished(at: Self.now, downloaded: 1)))
        try await Task.sleep(nanoseconds: 2_500_000_000)
        #expect(harness.engine.receipts.count == 1)

        await harness.model.setSendsDeliveryReceipts(true)
        harness.model.handle(.received(Harness.inbound(Data(repeating: 0xE3, count: 32))))
        harness.model.handle(.inboxSync(.finished(at: Self.now, downloaded: 0)))
        try await Task.sleep(nanoseconds: 200_000_000)
        #expect(harness.engine.receipts.count == 1)
        // A new message after turning it on again is answered.
        harness.model.handle(.received(Harness.inbound(Data(repeating: 0xE4, count: 32))))
        harness.model.handle(.inboxSync(.finished(at: Self.now, downloaded: 1)))
        #expect(await receipts(harness.engine, count: 2))
        #expect(harness.engine.receipts.last?.hashes == [Data(repeating: 0xE4, count: 32)])
        // A restart hands back no dropped receipt.
        let relaunched = try await Harness(directory: harness.directory)
        #expect(await receipts(relaunched.engine, count: 1))
        #expect(relaunched.engine.receipts.first?.hashes == [Data(repeating: 0xE4, count: 32)])
    }

    @Test("Messages keep their marker choice across a relaunch and Try again, whatever the setting is now")
    func choiceSurvivesRelaunch() async throws {
        let harness = try await Harness()
        let (asked, _) = await harness.sendMessage("Asked")
        let (failed, _) = await harness.sendMessage("Failed later")
        harness.model.handle(.outbound(id: failed, status: .failed(reason: "No path to the recipient")))
        await harness.model.setSendsDeliveryReceipts(false)
        harness.model.saveNow()

        let relaunched = try await Harness(directory: harness.directory)
        let calls = relaunched.engine.calls
        #expect(calls.first == .requests(false))
        let choice = try #require(calls.firstIndex(of: .requestsFor(asked, true)))
        let start = try #require(calls.firstIndex(of: .start))
        #expect(choice < start)
        #expect(await relaunched.model.retry(messageID: failed))
        let retryCalls = relaunched.engine.calls
        let retryChoice = try #require(retryCalls.lastIndex(of: .requestsFor(failed, true)))
        let retrySend = try #require(retryCalls.lastIndex(of: .send(id: failed, content: "Failed later")))
        #expect(retryChoice < retrySend)
    }

    @Test("The hourly limit holds receipts back, and one receipt names at most 32 messages")
    func rateLimit() async throws {
        let harness = try await Harness()
        for index in 0..<40 {
            harness.model.handle(.received(Harness.inbound(Data(repeating: UInt8(index), count: 32))))
        }
        for peerIndex in 0..<(MessengerModel.receiptsPerHour + 5) {
            let source = Data(repeating: UInt8(0x40 + peerIndex), count: 16)
            harness.model.handle(.received(Harness.inbound(Data(repeating: UInt8(0x80 + peerIndex), count: 32), from: source)))
        }
        harness.model.handle(.inboxSync(.finished(at: Self.now, downloaded: 75)))
        #expect(await receipts(harness.engine, count: MessengerModel.receiptsPerHour))
        try await Task.sleep(nanoseconds: 200_000_000)
        #expect(harness.engine.receipts.count == MessengerModel.receiptsPerHour)
        #expect(harness.engine.receipts[0].hashes.count == 32)
        #expect(harness.engine.receipts[1].hashes.count == 8)
        #expect(harness.engine.receipts.allSatisfy { $0.hashes.count <= 32 })
    }
}

/// A stand-in for a message hash: 32 bytes derived from the text.
enum SHA256Like {
    /// 32 bytes that differ for different texts.
    static func hash(_ text: String) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 32)
        for (index, byte) in text.utf8.enumerated() {
            bytes[index % 32] = bytes[index % 32] &+ byte &+ UInt8(index % 251)
        }
        bytes[31] = UInt8(truncatingIfNeeded: text.utf8.count)
        return bytes
    }
}

@Suite("Delivery confirmation in Message info")
struct DeliveryConfirmationInfoTests {
    static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()
    static let locale = Locale(identifier: "en_GB")
    static let sent = Date(timeIntervalSince1970: 1_800_000_000)

    /// An outbound message in `state`.
    static func message(
        _ state: DeliveryState, requests: Bool? = true, confirmation: DeliveryConfirmation? = nil, storedAt: Date? = nil
    ) -> StoredMessage {
        var message = StoredMessage(peer: Data(repeating: 1, count: 16), direction: .outbound, text: "Hi", date: sent, delivery: state)
        message.requestsReceipt = requests
        message.confirmation = confirmation
        message.storedOnRelayAt = storedAt
        message.route = storedAt == nil ? .direct : .propagated
        return message
    }

    /// The confirmation info of a message.
    static func info(_ message: StoredMessage, support: ReceiptSupport = .notSeenYet, relay: String? = "North Ridge") -> OutboundConfirmationInfo {
        OutboundConfirmationInfo(
            message: message, now: sent.addingTimeInterval(3600), calendar: utc, locale: locale, relayName: relay,
            receiptSupport: support
        )
    }

    @Test("Proof and receipt confirmations name their source and explain themselves")
    func confirmedSources() {
        let proof = Self.info(Self.message(
            .delivered(at: Self.sent), confirmation: DeliveryConfirmation(source: .deliveryProof, confirmedAt: Self.sent)
        ))
        #expect(proof.confirmedBy == "Delivery proof")
        #expect(proof.note == OutboundConfirmationInfo.proofNote)
        #expect(proof.storedOnRelay == nil && proof.relayName == nil)
        #expect(!proof.showsStatus)
        #expect(proof.delivered == "Today at 8:00")

        let storedAt = Self.sent.addingTimeInterval(60)
        let confirmedAt = Self.sent.addingTimeInterval(1800)
        let receipt = Self.info(Self.message(
            .delivered(at: confirmedAt), confirmation: DeliveryConfirmation(source: .deliveryReceipt, confirmedAt: confirmedAt),
            storedAt: storedAt
        ))
        #expect(receipt.confirmedBy == "Delivery receipt")
        #expect(receipt.note == OutboundConfirmationInfo.receiptNote)
        #expect(receipt.storedOnRelay == "Today at 8:01")
        #expect(receipt.relayName == "North Ridge")
        #expect(receipt.delivered == "Confirmed at 8:30")
        #expect(receipt.note == "The message may have arrived earlier.")
        #expect(OutboundMessageInfo(message: Self.message(
            .delivered(at: confirmedAt), confirmation: DeliveryConfirmation(source: .deliveryReceipt, confirmedAt: confirmedAt),
            storedAt: storedAt
        ), now: Self.sent).route == "Offline delivery")
    }

    @Test("A receipt confirmed on another day names the day")
    func confirmedOtherDay() {
        let confirmedAt = Self.sent.addingTimeInterval(-86_400)
        let info = OutboundConfirmationInfo(
            message: Self.message(.delivered(at: confirmedAt), confirmation: DeliveryConfirmation(source: .deliveryReceipt, confirmedAt: confirmedAt)),
            now: Self.sent, calendar: Self.utc, locale: Self.locale
        )
        #expect(info.delivered == "Confirmed yesterday at 8:00")
    }

    @Test("A stored message explains a missing confirmation with its request at send time")
    func storedNotes() {
        let stored = DeliveryState.storedForDelivery(at: Self.sent)
        #expect(Self.info(Self.message(stored), support: .supported(since: Self.sent)).note == OutboundConfirmationInfo.pendingNote)
        #expect(Self.info(Self.message(stored)).note == OutboundConfirmationInfo.unknownSupportNote)
        #expect(Self.info(Self.message(stored, requests: false), support: .supported(since: Self.sent)).note
            == OutboundConfirmationInfo.notRequestedNote)
        let unknown = Self.info(Self.message(stored, requests: nil))
        #expect(unknown.note == nil && unknown.receiptRequest == "Not recorded")
        let earlier = OutboundConfirmationInfo(
            message: Self.message(stored, requests: nil), now: Self.sent, calendar: Self.utc, locale: Self.locale,
            receiptsAvailableSince: Self.sent.addingTimeInterval(1)
        )
        #expect(earlier.note == "This message was sent before delivery receipts were available.")
        #expect(earlier.receiptRequest == nil)
        #expect(Self.info(Self.message(stored)).receiptRequest == nil)
        let info = Self.info(Self.message(stored))
        #expect(info.showsStatus && info.confirmedBy == nil && info.delivered == nil)
        #expect(info.storedOnRelay == "Today at 8:00")
        #expect(Self.info(Self.message(.sent(at: Self.sent))).note == nil)
    }
}
