// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

private extension EngineCore {
    /// Runs one tick that starts `lead` seconds from now and during which the clock moves on by `duration`.
    func tick(after lead: TimeInterval, lasting duration: TimeInterval, on clock: ManualClock) {
        clock.advance(by: lead)
        clock.advanceAfterNextRead(by: duration)
        _ = tick(run: runNumber)
    }
}

/// A text too long for one packet: it goes over a link.
private let longText = String(repeating: "Field notes from the ridge. ", count: 60)

/// What the engine reports about a direct attempt: when it starts, when it ends, and what follows.
@Suite("Direct attempts as the engine reports them", .serialized)
struct DirectAttemptTests {
    private let north = RelayFactory.destination(RelayKeys.north)

    /// An engine on a manual clock, connected to a fake node.
    private struct Harness {
        let engine: LXMFMessengerEngine
        let node: FakeNode
        let events: EventLog
        let clock: ManualClock

        /// Starts them.
        ///
        /// - Parameters:
        ///   - knowsPeer: Whether the peer announced itself.
        ///   - change: Changes the test configuration.
        static func start(knowsPeer: Bool = true, _ change: (inout EngineConfiguration) -> Void = { _ in }) async throws -> Harness {
            var configuration = testConfiguration()
            configuration.linkEstablishmentTimeout = 10
            configuration.relayDiscoveryWait = 0.5
            configuration.retryInterval = 600
            configuration.maximumRetryInterval = 600
            change(&configuration)
            let clock = ManualClock(start: Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down)))
            let node = try FakeNode()
            let port = try await node.start()
            let engine = LXMFMessengerEngine(
                identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration, now: clock.now
            )
            let events = EventLog(engine.events())
            await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Attempts", knownPeers: [])
            #expect(await eventually { events.connectedCount >= 1 && node.connections >= 1 })
            if knowsPeer {
                node.send(PeerFactory.relayed(try PeerFactory.announce(emitted: clock.now())))
                #expect(await eventually { !events.peers.isEmpty })
            }
            return Harness(engine: engine, node: node, events: events, clock: clock)
        }

        /// Sends a long message that may be tried for two hours.
        func send(_ id: UUID, _ content: String = longText) async {
            let time = clock.now()
            await engine.send(id: id, to: PeerFactory.destination, content: content, sentAt: time, retryUntil: time.addingTimeInterval(7200))
        }

        /// The statuses, next steps and transfer reports of a message, in order, one word each; the
        /// repeated progress of one transfer counts once.
        func story(_ id: UUID) -> [String] {
            events.all.reduce(into: []) { story, event in
                let word: String
                switch event {
                case .outbound(id, let status):
                    switch status {
                    case .queued: word = "queued"
                    case .waitingForPath: word = "waiting for path"
                    case .preparing: word = "preparing"
                    case .sendingToRelay: word = "to relay"
                    case .sent: word = "sent"
                    case .delivered: word = "delivered"
                    case .retrying: word = "retrying"
                    default: word = "\(status)"
                    }
                case .outboundSchedule(id, let state):
                    switch state {
                    case .reachingRecipient?: word = "[reaching]"
                    case .waitingForLink?: word = "[waiting for link]"
                    case .waitingForAirtime?: word = "[waiting for airtime]"
                    case .waitingForServer?: word = "[waiting for a server]"
                    case .waitingForContact?: word = "[waiting for the contact]"
                    case .trying?: word = "[trying]"
                    case .scheduled?: word = "[scheduled]"
                    case .waitingForConnection?: word = "[offline]"
                    case nil: word = "[nothing]"
                    }
                case .outboundTransfer(id, .progress): word = "progress"
                case .outboundTransfer(id, .interrupted): word = "interrupted"
                default: return
                }
                if word != "progress" || story.last != word { story.append(word) }
            }
        }

        /// Stops the engine and the node.
        func finish() async {
            await engine.stop()
            node.stop()
        }
    }

    @Test("A link that opens ends the attempt, and the message goes on to its transfer with nothing between them")
    func linkOpens() async throws {
        let harness = try await Harness.start { $0.linkEstablishmentTimeout = 86_400 }
        let peer = LinkAgent(node: harness.node, identity: TestKeys.peer, fullName: KnownAspect.lxmfDelivery.rawValue)
        let id = UUID()
        var generator = SeededGenerator(seed: 7)
        // Does not compress: the resource has several parts.
        await harness.send(id, String((0 ..< 9_000).map { _ in "abcdefghijklmnopqrstuvwxyz0123456789".randomElement(using: &generator)! }))
        #expect(await eventually { harness.events.outbound(id).contains(where: isDelivered) })
        #expect(peer.linkRequests == 1)
        let story = harness.story(id)
        #expect(story.prefix(4) == ["queued", "[reaching]", "progress", "[trying]"], "\(story)")
        #expect(story.filter { $0 == "[reaching]" }.count == 1)
        await harness.finish()
    }

    @Test("Both links are one attempt, reported once, and a slow preparation follows it")
    func thenSlowPreparation() async throws {
        let harness = try await Harness.start { $0.minimumRelayStampCost = 40 }
        harness.node.send(try RelayFactory.announce(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge"))
        #expect(await eventually { !harness.events.relaysHeard.isEmpty })
        let id = UUID()
        await harness.send(id)
        #expect(await eventually { harness.story(id) == ["queued", "[reaching]"] })
        #expect(await harness.clock.advance(upTo: 60) { harness.events.outbound(id).last == .preparing })
        #expect(await eventually { harness.story(id) == ["queued", "[reaching]", "preparing", "[trying]"] }, "\(harness.story(id))")
        #expect(try await harness.engine.core.finishDepositForTest(id, node: north))
        #expect(await eventually { harness.story(id).last == "to relay" }, "\(harness.story(id))")
        await harness.finish()
    }

    @Test("A fast preparation is no step of its own: Sending to relay follows the attempt")
    func thenFastPreparation() async throws {
        let harness = try await Harness.start {
            $0.minimumRelayStampCost = 40
            $0.preparingReportDelay = 600
        }
        harness.node.send(try RelayFactory.announce(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge"))
        #expect(await eventually { !harness.events.relaysHeard.isEmpty })
        let id = UUID()
        await harness.send(id)
        var isPrepared = false
        for _ in 0 ..< 60 where !isPrepared {
            await harness.clock.step()
            isPrepared = try await harness.engine.core.finishDepositForTest(id, node: north)
        }
        #expect(isPrepared)
        #expect(await eventually { harness.story(id).count == 4 })
        #expect(harness.story(id) == ["queued", "[reaching]", "to relay", "[trying]"])
        await harness.finish()
    }

    @Test("The search for a path is an attempt only while its answer is due, and again with the next request")
    func pathSearch() async throws {
        let defaults = EngineConfiguration()
        let harness = try await Harness.start(knowsPeer: false) {
            $0.pathTimeout = defaults.pathTimeout
            $0.pathRequestRetryTimes = defaults.pathRequestRetryTimes
            $0.pathRequestBackoff = defaults.pathRequestBackoff
            $0.pathRequestGate = defaults.pathRequestGate
        }
        let id = UUID()
        let start = harness.clock.now()
        await harness.send(id)
        // The search first, so that the stored status never shows without it.
        #expect(await eventually { harness.story(id) == ["queued", "[reaching]", "waiting for path"] }, "\(harness.story(id))")
        // Requests go at 0, 50 and 110 s; the last answer is due until 170 s, the next request goes at 350 s.
        #expect(await harness.clock.advance(upTo: 200) { harness.story(id).last == "[scheduled]" })
        let ended = harness.clock.now().timeIntervalSince(start)
        #expect(ended >= 170 && ended < 180, "\(ended)")
        #expect(await harness.clock.advance(upTo: 220) { harness.story(id).last == "[reaching]" })
        #expect(harness.story(id) == ["queued", "[reaching]", "waiting for path", "[scheduled]", "[reaching]"])
        // Without a connection nothing is looked for.
        harness.node.dropClient()
        #expect(await eventually { harness.story(id).contains("[offline]") })
        await harness.finish()
    }

    @Test("A search that ends while a tick runs is not reported as ended when the next request is due then")
    func searchEndsDuringTick() async throws {
        let harness = try await Harness.start(knowsPeer: false) {
            $0.pathTimeout = 10
            $0.pathRequestRetryTimes = [5, 15]
            $0.pathRequestBackoff = 600
        }
        let id = UUID()
        await harness.send(id)
        // Requests go at 0, 5 and 15 s: the answer to the second is due until the third goes.
        await harness.clock.pass(14)
        #expect(harness.story(id) == ["queued", "[reaching]", "waiting for path"])
        await harness.engine.core.tick(after: 0.5, lasting: 1, on: harness.clock)
        await harness.clock.pass(2)
        #expect(harness.story(id) == ["queued", "[reaching]", "waiting for path"], "\(harness.story(id))")
        // The third request was the last for now: once its answer is overdue the search has ended.
        await harness.clock.pass(10)
        #expect(harness.story(id).last == "[scheduled]", "\(harness.story(id))")
        await harness.finish()
    }

    @Test("After a change of the network a search is not reported as ended when the next request is due then")
    func searchAfterNetworkChange() async throws {
        let harness = try await Harness.start(knowsPeer: false) {
            $0.pathTimeout = 10
            $0.pathRequestRetryTimes = [5, 15]
            $0.pathRequestBackoff = 600
        }
        let core = harness.engine.core
        await core.networkPathChanged(signature: "satisfied|wifi:en0")
        let id = UUID()
        await harness.send(id)
        await harness.clock.pass(12)
        // The connection keeps its address, which every tick now checks for a minute.
        await core.networkPathChanged(signature: "satisfied|wifi:en0|cellular:pdp_ip0")
        #expect(await core.addressWatch.until != nil)
        // The answer to the request of 5 s is due until 15 s, when the next one goes.
        await harness.clock.pass(6)
        #expect(harness.story(id) == ["queued", "[reaching]", "waiting for path"], "\(harness.story(id))")
        await harness.finish()
    }

    @Test("Once the path is found the message goes from the attempt to Sent, with nothing between them")
    func pathFound() async throws {
        let harness = try await Harness.start(knowsPeer: false) { $0.pathTimeout = 600 }
        let id = UUID()
        await harness.send(id, "Hi")
        #expect(await eventually { harness.story(id) == ["queued", "[reaching]", "waiting for path"] })
        harness.node.send(PeerFactory.relayed(try PeerFactory.announce(emitted: harness.clock.now())))
        #expect(await eventually { harness.story(id).contains("[trying]") })
        #expect(harness.story(id).prefix(5) == ["queued", "[reaching]", "waiting for path", "sent", "[trying]"], "\(harness.story(id))")
        await harness.finish()
    }

    @Test("A short message to a contact whose path is known shows no attempt at all")
    func shortMessage() async throws {
        let harness = try await Harness.start()
        let id = UUID()
        await harness.send(id, "Hi")
        #expect(await eventually { harness.story(id).contains("sent") })
        #expect(harness.story(id).prefix(3) == ["queued", "[trying]", "sent"], "\(harness.story(id))")
        await harness.finish()
    }

    @Test("Without a connection no attempt is reported")
    func offline() async throws {
        let engine = LXMFMessengerEngine(identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: testConfiguration())
        let harness = Harness(engine: engine, node: try FakeNode(), events: EventLog(engine.events()), clock: ManualClock())
        let id = UUID()
        await harness.send(id)
        #expect(await eventually { harness.story(id) == ["queued", "[offline]"] }, "\(harness.story(id))")
    }

    @Test("A message that only waits for one of the links to close is not being tried")
    func waitsForLink() async throws {
        let harness = try await Harness.start()
        let time = harness.clock.now()
        var message = OutboundMessage(
            id: UUID(), destination: PeerFactory.destination,
            message: LXMFMessage(destinationHash: PeerFactory.destination, sourceHash: PeerFactory.destination, timestamp: 0, content: "Hi"),
            windowStart: time, deadline: time.addingTimeInterval(7200)
        )
        message.phase = .linking
        // Nobody opens a link to the peer.
        #expect(await harness.engine.core.attemptState(of: message) == .waitingForLink)
        await harness.send(UUID())
        #expect(await harness.engine.core.attemptState(of: message) == .reachingRecipient)
        await harness.finish()
    }
}

/// The receipt of a message while it is being sent (design/Transfers-and-files-0.3.0.md, 20).
@Suite("What the sender sees")
struct SendingReceiptTests {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// The receipt of a message in `state` while the engine does `attempt`.
    static func receipt(
        _ state: DeliveryState, _ attempt: OutboundAttemptState?, name: String? = "Maya", transfer: OutboundTransferState? = nil,
        sentAgo: TimeInterval = 60
    ) -> DeliveryReceipt {
        let message = StoredMessage(
            peer: Fixture.destination(1), direction: .outbound, text: "Hi", date: now.addingTimeInterval(-sentAgo), delivery: state
        )
        return DeliveryReceipt(message: message, recipientName: name, now: now, transfer: transfer, attempt: attempt)
    }

    @Test("Each step has its text, and VoiceOver reads it without the ellipsis")
    func steps() {
        let steps: [(DeliveryState, OutboundAttemptState?, DeliveryReceipt.Kind, String, String)] = [
            (.queued, nil, .queued, "Queued", "Queued"),
            (.queued, .waitingForConnection, .queued, "Queued", "Queued"),
            (.queued, .reachingRecipient, .reaching, "Trying to reach Maya…", "Trying to reach Maya"),
            (.waitingForPath, .reachingRecipient, .reaching, "Trying to reach Maya…", "Trying to reach Maya"),
            (.waitingForPath, .scheduled(at: Self.now), .waitingForPath, "Waiting for path", "Waiting for path"),
            (.waitingForPath, .waitingForConnection, .queued, "Queued", "Queued"),
            (.waitingForPath, .trying, .queued, "Queued", "Queued"),
            (.queued, .waitingForLink, .waitingForLink, "Waiting for link", "Waiting for link"),
            (.preparing, .trying, .preparing, "Preparing for offline delivery…", "Preparing for offline delivery"),
            (.sendingToRelay, .trying, .sendingToRelay, "Sending to relay…", "Sending to relay"),
            (.retrying(.recipientUnreachable), .reachingRecipient, .reaching, "Trying to reach Maya…", "Trying to reach Maya"),
        ]
        for (state, attempt, kind, text, spoken) in steps {
            let receipt = Self.receipt(state, attempt)
            #expect(receipt.kind == kind)
            #expect(receipt.text == text)
            #expect(receipt.spokenText == spoken)
            #expect(receipt.note == nil && !receipt.canRetry)
        }
    }

    @Test("A text that waits for our radio says so, with a time only when it is known")
    func airtime() {
        let unknown = Self.receipt(.queued, .waitingForAirtime(until: nil))
        #expect(unknown.kind == .waitingForAirtime)
        #expect(unknown.text == "Radio limit reached · Will retry automatically")
        #expect(unknown.note == nil && !unknown.canRetry)
        let calendar = Calendar.current
        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: Self.now)!
        let message = StoredMessage(
            peer: Fixture.destination(1), direction: .outbound, text: "Hi", date: noon.addingTimeInterval(-60), delivery: .queued
        )
        for hours in [1.0, 13] {
            let until = noon.addingTimeInterval(hours * 3600)
            let time = OutboundRetryText.time(until, now: noon, calendar: calendar, locale: .current)
            #expect(time.hasPrefix(hours == 1 ? "at " : "tomorrow"))
            #expect(DeliveryReceipt(message: message, now: noon, attempt: .waitingForAirtime(until: until)).text == "Radio limit reached · Next try \(time)")
            let info = OutboundMessageInfo(message: message, now: noon, attempt: .waitingForAirtime(until: until))
            #expect(info.nextAttempt != nil && info.nextAttemptTitle == "Next try" && info.hint == OutboundMessageInfo.airtimeHint)
        }
        #expect(OutboundMessageInfo(message: message, now: noon, attempt: .waitingForAirtime(until: nil)).nextAttempt == nil)
        #expect(Self.receipt(.sent(at: Self.now), .waitingForAirtime(until: nil)).kind == .sent)
    }

    @Test("A message that cannot go by radio waits for a server")
    func needsServer() {
        for state in [DeliveryState.queued, .waitingForPath] {
            let receipt = Self.receipt(state, .waitingForServer)
            #expect(receipt.kind == .queued && receipt.text == "Waiting for server" && !receipt.canRetry)
        }
        #expect(Self.receipt(.sent(at: Self.now), .waitingForServer).kind == .sent)
    }

    @Test("A message that went out or ended keeps its receipt, whatever is tried")
    func settled() {
        for state in [DeliveryState.sent(at: Self.now), .delivered(at: Self.now), .storedForDelivery(at: Self.now), .stopped] {
            #expect(Self.receipt(state, .reachingRecipient).kind == Self.receipt(state, nil).kind)
        }
        // A transfer in progress says more than the attempt before it.
        let progress = OutboundTransferState.progress(TransferProgress(completed: 0, total: 4))
        #expect(Self.receipt(.queued, .reachingRecipient, transfer: progress).kind == .sending)
    }

    @Test("Without a name it is the recipient; emoji stay, and a right-to-left name keeps the words in order")
    func names() {
        for name in [nil, "", "  "] as [String?] {
            #expect(Self.receipt(.queued, .reachingRecipient, name: name).text == "Trying to reach the recipient…")
        }
        #expect(Self.receipt(.queued, .reachingRecipient, name: "Zoë 🛰️").text == "Trying to reach Zoë 🛰️…")
        #expect(Self.receipt(.queued, .reachingRecipient, name: "مها").text == "Trying to reach \u{2068}مها\u{2069}…")
    }

    @Test("An attempt keeps the retry window and Stop sending, and Message info shows the same status")
    func windowAndInfo() {
        let late = Self.receipt(.waitingForPath, .reachingRecipient, sentAgo: 2 * 3600)
        #expect(late.deadlineText?.hasPrefix("Trying until ") == true)
        let message = StoredMessage(
            peer: Fixture.destination(1), direction: .outbound, text: "Hi", date: Self.now, delivery: .waitingForPath
        )
        #expect(MessageAction.actions(for: message) == [.copy, .stopSending, .info])
        let info = OutboundMessageInfo(message: message, now: Self.now, attempt: .reachingRecipient, recipientName: "Maya")
        #expect(info.status == "Trying to reach Maya…")
        #expect(info.statusKind == .reaching)
        #expect(info.tryingUntil != nil)
    }

    @MainActor
    @Test("The model announces no attempt, and forgets it when the user stops the message")
    func model() async throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        let model = MessengerModel(engine: MockMessengerEngine(ownDestination: Fixture.destination(0x99)), store: store)
        let id = UUID()
        store.addOutbound(id: id, to: Fixture.destination(1), text: "Hi", at: Date())
        for state in [OutboundAttemptState.reachingRecipient, .scheduled(at: Self.now), .reachingRecipient] {
            model.handle(.outboundSchedule(id: id, state))
        }
        #expect(model.announcement == nil)
        let message = try #require(store.outboundMessage(id: id))
        #expect(model.attemptState(for: message) == .reachingRecipient)
        #expect(model.outboundMessageInfo(message, now: Date()).status == "Trying to reach the recipient…")
        await model.stopSending(messageID: id)
        #expect(model.outboundAttempts.isEmpty)
    }
}
