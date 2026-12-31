// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
@testable import RNSKit
import Testing

/// Two engines that hear each other by radio, on a manual clock.
@Suite("Links by radio", .serialized)
struct EngineRadioLinkTests {
    /// SF8 at 125 kHz in a band of 1 %.
    private static let settings = RNodeSettings(frequency: 867_200_000, bandwidth: 125_000, txPower: 14, spreadingFactor: 8, codingRate: 5)

    /// One end.
    struct End {
        let engine: LXMFMessengerEngine
        let events: EventLog
        let line: FakeLine

        /// Starts an engine with a radio that is on.
        static func start(_ identity: Identity, stamp: Data, clock: ManualClock, budget: RadioBudget) async -> End {
            let engine = LXMFMessengerEngine(identity: identity, announceStamp: stamp, configuration: testConfiguration(), now: clock.now)
            let events = EventLog(engine.events())
            await engine.core.start(servers: [], displayName: "End", knownPeers: [])
            let line = FakeLine(clock: clock)
            _ = await engine.core.useRadio(line, store: RadioStore(record: .init(budget: budget)))
            line.say(.session(.ready(EngineRadioLinkTests.settings)))
            return End(engine: engine, events: events, line: line)
        }
    }

    /// The two ends and the air between them.
    final class Air {
        let clock: ManualClock
        let own: End
        let other: End
        /// Packets passed on so far, by end.
        private var passed = (0, 0)
        /// Whether what the other end says arrives.
        var hearsOther = true

        /// Starts both and waits until each has heard the other's announce.
        init(budget: RadioBudget = RadioBudget()) async {
            clock = ManualClock(start: Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down)))
            own = await End.start(TestKeys.engine, stamp: TestKeys.engineStamp, clock: clock, budget: budget)
            other = await End.start(TestKeys.peer, stamp: TestKeys.peerStamp, clock: clock, budget: RadioBudget())
            await pass(8)
        }

        /// Moves the clock second by second, and carries what each radio sent to the other one.
        func pass(_ seconds: Int) async {
            for _ in 0 ..< seconds {
                await clock.step()
                try? await Task.sleep(for: .milliseconds(30))
                let sent = (own.line.sent, other.line.sent)
                for packet in sent.0.dropFirst(passed.0) { other.line.say(.session(.packet(packet, .init(rssi: -90, snr: 6)))) }
                if hearsOther {
                    for packet in sent.1.dropFirst(passed.1) { own.line.say(.session(.packet(packet, .init(rssi: -90, snr: 6)))) }
                }
                passed = (sent.0.count, sent.1.count)
                try? await Task.sleep(for: .milliseconds(30))
            }
        }

        /// The link requests that our radio took.
        var requests: Int { own.line.sent.count { (try? Packet(raw: $0))?.packetType == .linkRequest } }

        /// Sends a text to the other end.
        func send(_ id: UUID, _ content: String) async {
            let time = clock.now()
            await own.engine.send(id: id, to: PeerFactory.destination, content: content, sentAt: time, retryUntil: time.addingTimeInterval(86_400))
        }

        /// Stops both.
        func finish() async {
            for end in [own, other] {
                await end.engine.core.stopRadio()
                await end.engine.stop()
            }
        }
    }

    /// A text of `length` bytes that does not compress.
    static func text(_ length: Int) -> String {
        String((0 ..< length).map { _ in "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789".randomElement()! })
    }

    /// Whether a message was delivered.
    private static func isDelivered(_ id: UUID, _ events: EventLog) -> Bool {
        events.outbound(id).contains { if case .delivered = $0 { true } else { false } }
    }

    /// A long text arrives over one link, with Sent before Delivered, and the link closes after a
    /// minute without use.
    @Test func deliversALongText() async throws {
        let air = await Air()
        #expect(!air.own.events.peers.isEmpty)
        let id = UUID()
        let content = Self.text(2000)
        await air.send(id, content)
        await air.pass(45)
        #expect(Self.isDelivered(id, air.own.events))
        #expect(air.other.events.received.map(\.content) == [content])
        #expect(air.requests == 1)
        let states = air.own.events.outbound(id)
        #expect(states.firstIndex { if case .sent = $0 { true } else { false } } ?? 99 < states.count - 1)
        #expect(await air.own.engine.core.radio?.link != nil)
        #expect(await air.own.engine.core.radio?.link?.initiator.rtt ?? 0 >= 1)
        // Both ends ask early for what the air lost; links over servers do not.
        #expect(await air.own.engine.core.radio?.link?.initiator.transfers?.configuration.asksAgainEarly == true)
        let responder = await air.other.engine.core.responders[EngineCore.radioInterface]
        #expect(responder?.sessions.values.allSatisfy(\.transfers.configuration.asksAgainEarly) == true && responder?.sessions.isEmpty == false)
        #expect(!LinkResponder(identity: TestKeys.peer).asksAgainEarly && !LinkTransfers.Configuration().asksAgainEarly)
        await air.pass(70)
        #expect(await air.own.engine.core.radio?.link == nil)
        #expect(await air.other.engine.core.responders[EngineCore.radioInterface]?.sessions.isEmpty == true)
        await air.finish()
    }

    /// Two long texts use one link, one after the other.
    @Test func sharesTheLink() async throws {
        let air = await Air()
        let ids = [UUID(), UUID()]
        for id in ids { await air.send(id, Self.text(900)) }
        await air.pass(60)
        #expect(ids.allSatisfy { Self.isDelivered($0, air.own.events) })
        #expect(air.requests == 1)
        await air.finish()
    }

    /// Nobody answers: the link is asked for twice, then nothing goes until the contact is heard.
    @Test func asksTwiceAtMost() async throws {
        let air = await Air()
        air.hearsOther = false
        let id = UUID()
        await air.send(id, Self.text(1000))
        await air.pass(240)
        #expect(air.requests == 2)
        #expect(await air.own.engine.core.outbound[id] != nil)
        air.hearsOther = true
        air.own.line.say(.session(.packet(try PeerFactory.announce(emitted: air.clock.now()), .init(rssi: -90, snr: 6))))
        await air.pass(40)
        #expect(Self.isDelivered(id, air.own.events))
        #expect(air.requests == 3)
        await air.finish()
    }

    /// A long text starts only when the hour has room for all of it, and says when that is.
    @Test func waitsForRoomForAllOfIt() async throws {
        var budget = RadioBudget()
        budget.record(.text, airtime: 24, at: Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down)))
        let air = await Air(budget: budget)
        let id = UUID()
        await air.send(id, Self.text(2000))
        await air.pass(20)
        #expect(air.requests == 0)
        guard case .waitingForAirtime(.some)? = await air.own.engine.core.radioState(of: id) else {
            Issue.record("The text does not say that it waits for airtime")
            return await air.finish()
        }
        await air.clock.step(by: 3600)
        await air.pass(45)
        #expect(Self.isDelivered(id, air.own.events))
        await air.finish()
    }

    /// A file goes by radio only when the user chose it for this file. Until then it waits for a server.
    /// One that is too long for an hour never goes.
    @Test func sendsFilesOnlyWhenAsked() async throws {
        let air = await Air()
        let core = air.own.engine.core
        let time = air.clock.now()
        let ids = [UUID(), UUID(), UUID()]
        for id in ids[1 ... 2] { await air.own.engine.setRadioChoice(Self.settings, for: id) }
        for (id, size) in zip(ids, [1000, 1500, 40_000]) {
            let file = LXMFAttachmentFields(files: [.init(name: "a.bin", data: Data((0 ..< size).map { _ in UInt8.random(in: 0 ... 255) }))])
            await core.send(id: id, to: PeerFactory.destination, content: "", sentAt: time, retryUntil: time.addingTimeInterval(86_400), attachments: file)
        }
        await air.pass(60)
        #expect(!Self.isDelivered(ids[0], air.own.events) && Self.isDelivered(ids[1], air.own.events) && !Self.isDelivered(ids[2], air.own.events))
        #expect(await core.outbound[ids[0]]?.reportedAttempt == .waitingForServer)
        #expect(await core.outbound[ids[2]]?.reportedAttempt == .waitingForServer)
        #expect(air.requests == 1)
        // Chosen with faster settings: it would take longer now, so the choice does not count.
        var faster = Self.settings
        faster.spreadingFactor = 7
        await air.own.engine.setRadioChoice(faster, for: ids[0])
        await air.pass(5)
        #expect(await core.outbound[ids[0]]?.reportedAttempt == .waitingForServer)
        await air.own.engine.setRadioChoice(Self.settings, for: ids[0])
        await air.pass(60)
        #expect(Self.isDelivered(ids[0], air.own.events))
        await air.finish()
    }

    /// A text that is stopped on its way ends on both sides, and a short one still goes.
    @Test func stopsATransfer() async throws {
        let air = await Air()
        let id = UUID()
        await air.send(id, Self.text(4000))
        await air.pass(9)
        await air.own.engine.stopSending(id: id)
        await air.pass(10)
        #expect(await air.own.engine.core.radio?.link?.message == nil)
        let short = UUID()
        await air.send(short, "Short")
        await air.pass(15)
        #expect(Self.isDelivered(short, air.own.events))
        #expect(!air.other.events.received.contains { $0.content.count == 4000 })
        await air.finish()
    }

    /// The clock of a link stands still while its packets wait, and counts what lies between.
    @Test func clockStandsStill() {
        var clock = RadioLinkClock()
        let start = Date(timeIntervalSince1970: 1000)
        let (first, second) = (UUID(), UUID())
        /// The time of the link `seconds` after the start, counted from the start.
        func time(_ seconds: TimeInterval) -> TimeInterval { clock.time(at: start + seconds).timeIntervalSince(start) }
        /// Lets a packet leave `seconds` after the start.
        func leave(_ packet: UUID, _ seconds: TimeInterval) -> Bool { clock.leave(packet, taken: start + seconds - 2, at: start + seconds) }
        #expect(time(0) == 0)
        clock.wait(for: first, at: start + 5)
        clock.wait(for: second, at: start + 6)
        #expect(time(300) == 5)
        #expect(leave(first, 301))
        #expect(time(310) == 5)
        #expect(leave(second, 312))
        #expect(time(311) == 5)
        #expect(clock.isStopped)
        #expect(time(320) == 13)
        #expect(!clock.isStopped)
        #expect(!leave(second, 321))
        // The packet that measures the round trip: only its wait does not count.
        clock.wait(for: first, measures: true, at: start + 330)
        #expect(time(340) == 23)
        #expect(leave(first, 352))
        #expect(time(355) == 28)
    }
}
