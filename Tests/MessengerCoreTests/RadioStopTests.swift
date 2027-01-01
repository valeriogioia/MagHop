// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
@testable import RNSKit
import Testing

/// Nothing leaves by radio once the engine has stopped or the identity is gone, and one connection to the
/// radio ends before the next one starts.
@Suite("The end of a radio", .serialized)
struct RadioStopTests {
    private typealias Harness = EngineRadioTests.Harness

    /// A path request for somebody else's or our destination, as a node asks it.
    private static func pathRequest(for destination: Data) async throws -> Data {
        let tag = Data((0 ..< 16).map { _ in UInt8.random(in: .min ... .max) })
        let stamp = try await PathRequest.generateStamp(destinationHash: destination, tag: tag).stamp
        return try #require(PathRequest.packet(destinationHash: destination, transportID: Data(repeating: 9, count: 16), tag: tag, stamp: stamp))
    }

    /// A harness whose radio has no airtime, with one packet of each kind waiting for it.
    private static func startWaiting(_ id: UUID) async throws -> Harness {
        let harness = try await Harness.start(isNew: true)
        harness.line.state.withLock { $0.error = .airtimeLimit }
        harness.hear(try PeerFactory.announce(emitted: harness.clock.now()))
        #expect(await eventually { !harness.events.peers.isEmpty })
        await harness.send(id)
        // Somebody unknown, who is looked for.
        let time = harness.clock.now()
        await harness.engine.send(
            id: UUID(), to: Data(repeating: 5, count: 16), content: "Hello", sentAt: time, retryUntil: time.addingTimeInterval(7200)
        )
        harness.hear(try PeerFactory.message("By radio", timestamp: time.timeIntervalSince1970).packet)
        harness.hear(try await pathRequest(for: await harness.engine.core.ownDestination))
        await harness.pass(5)
        let radio = try #require(await harness.engine.core.radio)
        #expect(radio.copies.count == 1 && radio.waitingConfirmations.count == 1)
        #expect(Set(radio.announcements.values.map(\.isAnswer)) == [true, false])
        #expect(!radio.searches.isEmpty)
        #expect(harness.line.sent.isEmpty)
        return harness
    }

    /// Gives the radio airtime again and every chance to send.
    private static func offerAirtime(_ harness: Harness, isStopped: Bool = false) async {
        harness.line.state.withLock { $0.error = nil }
        for _ in 0 ..< 20 {
            await harness.engine.core.radio?.port.pump()
            await harness.engine.core.tickRadio(at: harness.clock.now())
            await harness.pass(1, isStopped: isStopped)
        }
    }

    /// The packets that wait really would leave: without a stop they do.
    @Test func sendsWhatWaited() async throws {
        let harness = try await Self.startWaiting(UUID())
        await Self.offerAirtime(harness)
        #expect(harness.texts >= 1 && harness.sent(.proof).count == 1)
        #expect(harness.sent(.announce).count == 2 && harness.searches >= 1)
        await harness.finish()
    }

    /// A text, a confirmation, an announce, an answer and a path request wait for airtime when the engine
    /// stops: none of them leaves, nor anything that comes in or is asked for later.
    @Test func sendsNothingAfterAStop() async throws {
        let id = UUID()
        let harness = try await Self.startWaiting(id)
        let core = harness.engine.core
        await harness.engine.stop()
        await Self.offerAirtime(harness, isStopped: true)
        #expect(harness.line.sent.isEmpty)
        // Heard and asked for afterwards.
        harness.hear(try PeerFactory.announce(emitted: harness.clock.now()))
        harness.hear(try PeerFactory.message("Later", timestamp: harness.clock.now().timeIntervalSince1970).packet)
        harness.hear(try await Self.pathRequest(for: await core.ownDestination))
        await harness.engine.announce()
        await harness.send(UUID(), "Later")
        await harness.engine.setRadioChoice(EngineRadioTests.settings, for: id)
        harness.line.say(.session(.ready(EngineRadioTests.settings)))
        await Self.offerAirtime(harness, isStopped: true)
        #expect(harness.line.sent.isEmpty)
        #expect(await core.isRadioReady)

        // The next start goes on: the announce is still due, and the text goes once.
        await core.start(servers: [], displayName: "Radio", knownPeers: [])
        await harness.engine.resume(
            id: id, to: PeerFactory.destination, content: "Hello", sentAt: harness.start, retryUntil: harness.start.addingTimeInterval(7200),
            lastAttemptAt: nil
        )
        await harness.pass(20)
        #expect(await eventually { harness.sent(.announce).count == 1 })
        #expect(harness.sent(.proof).isEmpty)
        #expect(harness.texts >= 1)
        await harness.finish()
    }

    /// A radio that connects while the engine is stopped waits for the start.
    @Test func waitsForTheStart() async throws {
        let harness = try await Harness.start(isNew: true)
        await harness.engine.stop()
        let sent = harness.line.sent.count
        let next = try await harness.reconnect()
        await harness.engine.announce()
        await harness.pass(15, isStopped: true)
        #expect(next.sent.isEmpty && harness.line.sent.count == sent)
        await harness.engine.core.start(servers: [], displayName: "Radio", knownPeers: [])
        await harness.pass(15)
        #expect(await eventually { next.sent.count == 1 })
        await harness.finish()
    }

    /// The radio is turned off with packets waiting: none leaves while the connection closes.
    @Test func sendsNothingWhileClosing() async throws {
        let harness = try await Self.startWaiting(UUID())
        let port = try #require(await harness.engine.core.radio?.port)
        harness.line.state.withLock { $0.closesLate = true }
        await harness.engine.core.stopRadio()
        harness.line.state.withLock { $0.error = nil }
        #expect(!port.add(Data(count: 30), for: .text))
        for _ in 0 ..< 5 {
            port.pump()
            await harness.pass(1)
        }
        #expect(harness.line.sent.isEmpty)
        harness.line.say(.closed(nil))
        await harness.finish()
    }

    /// Both ends of a link stop in the middle of a transfer: neither says another word, not even goodbye.
    @Test(arguments: [true, false]) func endsLinksWithoutAWord(isOurs: Bool) async throws {
        let air = await EngineRadioLinkTests.Air()
        await air.send(UUID(), EngineRadioLinkTests.text(4000))
        await air.pass(9)
        let end = isOurs ? air.own : air.other
        let ours = await end.engine.core.radio?.link
        let theirs = await end.engine.core.responders[EngineCore.radioInterface]?.sessions
        #expect(isOurs ? ours != nil : theirs?.isEmpty == false)
        await end.engine.stop()
        let sent = end.line.sent.count
        await air.pass(40)
        #expect(end.line.sent.count == sent)
        #expect(await end.engine.core.radio?.link == nil)
        await air.finish()
    }

    /// Deleting the identity leaves nothing that may still go.
    @Test @MainActor func sendsNothingOfADeletedIdentity() async throws {
        let folder = try TemporaryDirectory()
        let clock = ManualClock(start: Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down)))
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: testConfiguration(), now: clock.now
        )
        let store = try MessengerStore(directory: folder.url.appendingPathComponent("data"))
        var settings = AppSettings(endpoint: NodeEndpoint(host: "127.0.0.1", port: 4242), displayName: "Me")
        settings.connectionEnabled = false
        store.updateSettings(settings)
        let line = FakeLine(clock: clock)
        let kept = RadioStore(record: .init(
            owner: engine.ownDestination, answeredAt: clock.now(), latestEmission: clock.now(), copies: [UUID(): .init(count: 3, at: clock.now())]
        ))
        kept.update { $0.budget.record(.text, airtime: 1, at: clock.now()) }
        let radio = RadioModel(engine: engine, directory: folder.url.appendingPathComponent("radio"), store: kept) { _ in line }
        let model = MessengerModel(engine: engine, store: store)
        model.radio = radio
        model.radioStore = kept
        let secrets = InMemoryKeychain()
        try secrets.writeSecret(TestKeys.engine.privateKey, account: "radio-stop")
        model.enableIdentityDeletion(IdentityRemoval(
            identity: IdentityStore(secrets: secrets, account: "radio-stop"), directory: folder.url.appendingPathComponent("data")
        ))
        await model.launch()
        radio.use(RadioConfiguration(way: .wifi(host: "radio.local", port: 7633), settings: EngineRadioTests.settings))
        #expect(await eventually { line.state.withLock { $0.continuation != nil } })
        #expect(await eventuallyAsync { await engine.core.running })
        line.state.withLock { $0.error = .airtimeLimit }
        line.say(.session(.ready(EngineRadioTests.settings)))
        line.say(.session(.packet(try PeerFactory.announce(emitted: clock.now()), .init(rssi: -90, snr: 6))))
        #expect(await eventuallyAsync { await engine.core.radio?.announcements.isEmpty == false })
        #expect(await model.send("Hello", to: PeerFactory.destination))
        #expect(await eventuallyAsync { await !engine.core.outbound.isEmpty })

        #expect(await model.deleteIdentity())
        line.state.withLock { $0.error = nil }
        for _ in 0 ..< 30 {
            await engine.core.radio?.port.pump()
            await clock.step(isStopped: true)
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(line.sent.isEmpty)
        #expect(await eventuallyAsync { await engine.core.radio == nil })
        // What the radio keeps knows nothing of the identity any more, only of the air.
        let record = kept.record
        #expect(record.owner == nil && record.announcedAt == nil && record.answeredAt == nil && record.latestEmission == nil)
        #expect(record.copies == nil && record.budget.used(at: clock.now()) == 1)
        // The radio itself belongs to the device: the next identity finds it with its settings.
        let saved = RadioModel(engine: engine, directory: folder.url.appendingPathComponent("radio"), store: kept) { _ in line }
        #expect(saved.configuration == radio.configuration && saved.configuration != nil && saved.isInUse && saved.isConfirmed)

        // The model of the old identity may still try to connect. It gets nothing, and the next identity
        // keeps the radio, and announces itself at once.
        let next = LXMFMessengerEngine(
            identity: TestKeys.peer, announceStamp: TestKeys.peerStamp, configuration: testConfiguration(), now: clock.now
        )
        await next.core.start(servers: [], displayName: "Next", knownPeers: [])
        let nextLine = FakeLine(clock: clock)
        _ = await next.core.useRadio(nextLine, store: kept)
        nextLine.say(.session(.ready(EngineRadioTests.settings)))
        #expect(await eventuallyAsync { await next.core.isRadioReady })
        let lateLine = FakeLine(clock: clock)
        var statuses: [RadioStatus] = []
        for await status in await engine.core.useRadio(lateLine, store: kept) { statuses.append(status) }
        #expect(statuses == [.off(nil)] && lateLine.state.withLock { $0.continuation == nil })
        #expect(!nextLine.state.withLock { $0.isStopped })
        for _ in 0 ..< 15 {
            await clock.step()
            try await Task.sleep(for: .milliseconds(30))
        }
        #expect(await eventually { nextLine.sent.compactMap { try? Packet(raw: $0) }.contains { $0.packetType == .announce } })
        #expect(kept.record.owner == next.ownDestination)
        await next.core.stopRadio()
        await next.stop()
    }

    /// What the radio kept for one address does not hold for another one, also when nobody cleared it.
    @Test func forgetsAnotherAddress() {
        let time = Date(timeIntervalSince1970: 1000)
        let store = RadioStore(record: .init(announcedAt: time, latestEmission: time, copies: [UUID(): .init(count: 1, at: time)]))
        store.update { $0.budget.record(.text, airtime: 1, at: time) }
        let (first, second) = (Data(repeating: 1, count: 16), Data(repeating: 2, count: 16))
        // A file from before the owner was written is that of the present address.
        store.serve(first)
        #expect(store.record.announcedAt == time && store.record.owner == first)
        store.serve(second)
        #expect(store.record.announcedAt == nil && store.record.latestEmission == nil && store.record.copies == nil)
        #expect(store.record.owner == second && store.record.budget.used(at: time) == 1)
    }

    // MARK: - One connection at a time

    /// The next connection starts only when the earlier one has ended, also one of another engine.
    @Test(arguments: [false, true]) func closesBeforeItConnects(isOtherEngine: Bool) async throws {
        let harness = try await Harness.start()
        let store = try #require(await harness.engine.core.radio?.port.store)
        harness.line.state.withLock { $0.closesLate = true }
        let other = LXMFMessengerEngine(
            identity: TestKeys.peer, announceStamp: TestKeys.peerStamp, configuration: testConfiguration(), now: harness.clock.now
        )
        let core = isOtherEngine ? other.core : harness.engine.core
        let next = FakeLine(clock: harness.clock)
        let use = Task { await core.useRadio(next, store: store) }
        #expect(await eventually { harness.line.state.withLock { $0.isStopped } })
        try await Task.sleep(for: .milliseconds(300))
        #expect(next.state.withLock { $0.continuation == nil })
        harness.line.say(.closed(nil))
        _ = await use.value
        #expect(next.state.withLock { $0.continuation != nil })
        next.say(.session(.ready(EngineRadioTests.settings)))
        #expect(await eventuallyAsync { await core.isRadioReady })
        await other.core.stopRadio()
        await harness.finish()
    }

    /// While the earlier connection does not end no other one starts, and the app may try again. One that is
    /// not wanted any more does not start either.
    @Test(arguments: [true, false]) func givesUpWhenItDoesNotEnd(isWanted: Bool) async throws {
        let harness = try await Harness.start()
        let core = harness.engine.core
        let store = try #require(await core.radio?.port.store)
        harness.line.state.withLock { $0.closesLate = true }
        let next = FakeLine(clock: harness.clock)
        let use = Task { await core.useRadio(next, store: store) }
        #expect(await eventually { harness.line.state.withLock { $0.isStopped } })
        if !isWanted {
            await core.stopRadio()
            harness.line.say(.closed(nil))
        }
        var statuses: [RadioStatus] = []
        for await status in await use.value { statuses.append(status) }
        #expect(statuses == [.off(isWanted ? .transport(.lost(nil)) : nil)])
        #expect(next.state.withLock { $0.continuation == nil })
        // Once it has ended the next attempt works.
        harness.line.say(.closed(nil))
        let last = FakeLine(clock: harness.clock)
        _ = await core.useRadio(last, store: store)
        #expect(last.state.withLock { $0.continuation != nil })
        await harness.finish()
    }
}
