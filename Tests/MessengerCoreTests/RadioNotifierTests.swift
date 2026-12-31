// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
@testable import RNSKit
import Testing

/// Instant notifications beside our own radio: the notification service is reached through a server only,
/// and what it should hear waits for one.
@Suite("Instant notifications beside a radio", .serialized)
struct RadioNotifierTests {
    private typealias Harness = EngineRadioTests.Harness

    private static let address = TestKeys.engine.destinationHash(for: .lxmfDelivery)
    private static let code = Data(repeating: 0x33, count: 32)
    private static let removal = NotifierRequest.remove(address: address, removalCode: code)
    private static let link = NotifierRequest.link(
        address: address, token: Data(repeating: 0x22, count: 32), removalCode: code, environment: .sandbox
    )
    private static let silent = NotifierRequest.silent([Data(repeating: 4, count: 32)])

    /// Whether the radio took anything that has to do with the service: a request for a link, a packet to
    /// it, or a search for it.
    private static func concernsService(_ sent: [Data]) -> Bool {
        sent.compactMap { try? Packet(raw: $0) }.contains { packet in
            packet.packetType == .linkRequest || packet.destinationHash == NotifierKeys.service.hash
                || PathRequest(data: packet.data)?.destinationHash == NotifierKeys.service.hash
        }
    }

    /// Whether the app asked a node for the path of the service.
    private static func asksForPath(_ node: FakeNode) -> Bool {
        node.parsed(.data).contains {
            $0.packet.destinationHash == PathRequest.controlDestinationHash
                && PathRequest(data: $0.packet.data)?.destinationHash == NotifierKeys.service.hash
        }
    }

    /// With a radio alone no request leaves, although the radio works and hears the service. The removal
    /// goes once a server is there.
    @Test func waitsForAServer() async throws {
        let harness = try await Harness.start()
        harness.hear(try NotifierKeys.announce())
        harness.hear(try PeerFactory.announce(emitted: harness.clock.now()))
        #expect(await eventually { !harness.events.peers.isEmpty })
        await harness.send(UUID())
        let requests = [Self.link, Self.removal, Self.silent].map { request in
            Task { try await harness.engine.ask(request, of: NotifierKeys.service, within: 2) }
        }
        await harness.pass(20)
        for request in requests {
            await #expect(throws: NotifierError.noAnswer) { try await request.value }
        }
        #expect(harness.texts >= 1, "the radio works")
        #expect(!Self.concernsService(harness.line.sent))

        let node = try FakeNode()
        let port = try await node.start()
        let service = NotifierAgent(node: node)
        await harness.engine.updateServers([ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: port))])
        #expect(await eventually { harness.events.connectedCount >= 1 && node.connections >= 1 })
        let answer = Task { try await harness.engine.ask(Self.removal, of: NotifierKeys.service, within: 20) }
        #expect(await eventually { Self.asksForPath(node) })
        #expect(service.linkRequests == 0, "what the radio heard is no way to the service")
        node.send(try NotifierKeys.announce())
        #expect(try await answer.value == .done)
        #expect(service.requests.map(\.path) == ["/v1/remove"] && service.requests.first?.identity == nil)
        await harness.pass(5)
        #expect(!Self.concernsService(harness.line.sent))
        await harness.finish()
        node.stop()
    }

    /// Beside a connected server the radio opens no way to the service either.
    @Test func takesNoWayFromTheRadio() async throws {
        let harness = try await Harness.start(server: true)
        let node = try #require(harness.node)
        let service = NotifierAgent(node: node)
        let answer = Task { try await harness.engine.ask(Self.link, of: NotifierKeys.service, within: 20) }
        #expect(await eventually { Self.asksForPath(node) })
        harness.hear(try NotifierKeys.announce())
        await harness.pass(5)
        #expect(service.linkRequests == 0)
        node.send(try NotifierKeys.announce())
        #expect(try await answer.value == .done)
        await harness.pass(5)
        #expect(!Self.concernsService(harness.line.sent))
        await harness.finish()
    }

    /// The identity is deleted while only a radio is connected: the link is removed through our server by
    /// a connection of its own, and the radio carries nothing more.
    @Test @MainActor func removesTheLinkOfADeletedIdentity() async throws {
        let folder = try TemporaryDirectory()
        let clock = ManualClock(start: Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down)))
        let node = try FakeNode()
        let port = try await node.start()
        let agent = NotifierAgent(node: node)
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: testConfiguration(), now: clock.now
        )
        let store = try MessengerStore(directory: folder.url.appendingPathComponent("data"))
        var settings = AppSettings(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Me")
        settings.connectionEnabled = false
        store.updateSettings(settings)
        let line = FakeLine(clock: clock)
        let radio = RadioModel(engine: engine, directory: folder.url.appendingPathComponent("radio"), store: RadioStore()) { _ in line }
        let model = MessengerModel(engine: engine, store: store)
        model.radio = radio
        let secrets = InMemoryKeychain()
        try secrets.writeSecret(TestKeys.engine.privateKey, account: "radio-notifier")
        model.enableIdentityDeletion(IdentityRemoval(
            identity: IdentityStore(secrets: secrets, account: "radio-notifier"), directory: folder.url.appendingPathComponent("data")
        ))
        let storage = InstantNotificationStorage(directory: folder.url)
        let saved = InstantNotificationLink(address: Self.address)
        try storage.save(InstantNotificationRecord(
            isEnabled: true, isNoticeCompleted: true, entries: [.init(link: saved, isConfirmed: true)]
        ))
        let service = NotifierLinkService(
            service: NotifierKeys.service, server: NodeEndpoint(host: "127.0.0.1", port: port)
        ) { identity, wanted in
            var configuration = testConfiguration()
            configuration.sendsRequestsOnly = wanted.sendsRequestsOnly
            return LXMFMessengerEngine(identity: identity, configuration: configuration)
        }
        let instant = InstantNotifications(
            service: service, storage: storage, permission: NotificationPermissionAccess(current: { .allowed }, ask: {}),
            sleep: { _ in try await Task.sleep(for: .seconds(3600)) }
        )
        model.enableInstantNotifications(instant)
        await model.launch()
        radio.use(RadioConfiguration(way: .wifi(host: "radio.local", port: 7633), settings: EngineRadioTests.settings))
        #expect(await eventually { line.state.withLock { $0.continuation != nil } })
        line.say(.session(.ready(EngineRadioTests.settings)))
        #expect(await eventuallyAsync { await engine.core.running })
        #expect(await eventuallyAsync { await engine.core.isRadioReady })
        #expect(instant.isIdentityLinked && node.connections == 0)

        #expect(await model.deleteIdentity())
        let sent = line.sent
        #expect(await eventually { Self.asksForPath(node) })
        node.send(try NotifierKeys.announce())
        await instant.settled()
        #expect(agent.requests.map(\.path) == ["/v1/remove"] && agent.requests.first?.identity == nil)
        #expect(agent.requests.first?.value == NotifierRequest.remove(address: Self.address, removalCode: saved.removalCode).value)
        #expect(try storage.load().entries.isEmpty)
        #expect(node.parsed(.announce).isEmpty, "the connection for the removal shows nobody")
        #expect(line.sent == sent && !Self.concernsService(sent))
        await engine.core.stopRadio()
        node.stop()
    }
}
