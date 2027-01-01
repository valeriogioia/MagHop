// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

/// When a link is sent again, and what the engine and the service hear.
@MainActor
@Suite("Links for instant notifications")
struct InstantNotificationLinkTests {
    private typealias Device = InstantNotificationsTests.Device
    private let address = Fixture.destination(1)
    private let completed = InstantNotificationRecord(isEnabled: true, isNoticeCompleted: true)

    /// An engine that only notes what it was told.
    final class Engine: NotifierRequesting, @unchecked Sendable {
        /// Answers nothing.
        func ask(_ request: NotifierRequest, of service: NotifierDestination, within limit: TimeInterval) async throws -> NotifierAnswer {
            throw NotifierError.noAnswer
        }

        /// Notes nothing: the stand-in for the service does.
        func announceSilentMessages(to service: NotifierDestination?) async {}
    }

    @Test("A confirmed link is sent again after seven days, with the same code, and not before")
    func repeats() async throws {
        let device = try Device(permission: .allowed, record: completed)
        await device.open(address)
        let link = await device.service.links[address]
        for (days, count) in [(6.9, 1), (0.2, 2), (6.0, 2)] {
            device.clock.advance(by: days * 24 * 3600)
            device.restart()
            await device.open(address)
            #expect(await device.service.requests.count == count)
            #expect(device.state.registration == .active)
        }
        #expect(await device.service.links[address] == link)
    }

    @Test("A repeat that fails leaves an old confirmation as it is")
    func failedRepeat() async throws {
        let device = try Device(permission: .allowed, record: completed)
        await device.open(address)
        await device.service.setOnline(false)
        device.clock.advance(by: 8 * 24 * 3600)
        await device.state.refresh()
        await device.settle()
        #expect(await device.service.requests.count == 2)
        #expect(device.state.registration == .active && device.state.note(hasMagHopServer: true) == .summary)
    }

    @Test("Another token, or the same one in the other environment, links again at once with the same code", arguments: [true, false])
    func newToken(isToken: Bool) async throws {
        let device = try Device(permission: .allowed, record: completed)
        await device.open(address)
        let link = await device.service.links[address]
        let new = NotificationDevice(
            token: isToken ? Data(repeating: 9, count: 64) : Device.token.token, environment: isToken ? .sandbox : .production
        )
        await device.service.setOnline(false)
        device.state.useDevice(new)
        await device.settle()
        // The server still alerts the old token: this device is not linked now.
        #expect(device.state.registration == .waiting && device.state.note(hasMagHopServer: true) == .pending)
        await device.service.setOnline(true)
        device.state.connectionReturned()
        await device.settle()
        #expect(await device.service.links[address] == link)
        #expect(await device.service.devices[address] == new)
        #expect(device.state.registration == .active)
        // The token itself is not in the file.
        let saved = try Data(contentsOf: device.storage.file)
        #expect(saved.range(of: Data(new.token.base64EncodedString().utf8)) == nil)
    }

    @Test("Without a token nothing is sent; one that iOS refuses shows that the switch does not work yet")
    func noToken() async throws {
        let root = try TemporaryDirectory()
        let service = DemoInstantNotificationService()
        try InstantNotificationStorage(directory: root.url).save(completed)
        let state = InstantNotifications(
            service: service, storage: InstantNotificationStorage(directory: root.url),
            permission: NotificationPermissionAccess(current: { .allowed }, ask: {}),
            sleep: { _ in try await Task.sleep(for: .seconds(3600)) }
        )
        var asked = 0
        state.requestDevice { asked += 1 }
        #expect(asked == 0)
        state.useIdentity(address)
        await state.refresh()
        await state.refresh()
        await state.settled()
        #expect(asked == 1, "once in a run")
        #expect(await service.requests.isEmpty)
        #expect(state.note(hasMagHopServer: true) == .summary)
        state.deviceUnavailable()
        #expect(state.note(hasMagHopServer: true) == .pending)
        #expect(asked == 1)
        state.connectionReturned()
        #expect(asked == 2, "again after a failure")
        state.useDevice(Device.token)
        await state.settled()
        #expect(state.registration == .active && state.note(hasMagHopServer: true) == .summary)
    }

    @Test("iOS is asked for a token only once a link is wanted")
    func asksForTokenLate() async throws {
        let device = try Device(permission: .allowed)
        var asked = 0
        device.state.requestDevice { asked += 1 }
        await device.open(address)
        #expect(asked == 0, "before Continue")
        await device.state.completeNotice(isEnabled: false)
        #expect(asked == 0, "with the switch off")
        device.state.setEnabled(true)
        #expect(asked == 1)
    }

    @Test("Too many requests: links wait as long as the server says, a removal does not")
    func waitsForTheServer() async throws {
        let device = try Device(permission: .allowed, record: completed)
        await device.service.refuse(with: .tryLater(seconds: 300))
        await device.open(address)
        #expect(await device.service.requests == [.link(address)])
        #expect(device.state.note(hasMagHopServer: true) == .pending)
        await device.service.refuse(with: nil)
        device.clock.advance(by: 299)
        device.state.connectionReturned()
        await device.settle()
        #expect(await device.service.requests.count == 1)
        device.clock.advance(by: 2)
        device.state.connectionReturned()
        await device.settle()
        #expect(device.state.registration == .active)

        await device.service.refuse(with: .tryLater(seconds: 300))
        device.state.useDevice(NotificationDevice(token: Data(repeating: 1, count: 32), environment: .production))
        await device.settle()
        await device.service.refuse(with: nil)
        device.state.setEnabled(false)
        await device.settle()
        #expect(await device.service.requests == [.link(address), .link(address), .link(address), .remove(address)])
    }

    @Test("The engine names messages without an alert only while the switch is on and the notice behind")
    func silentMessages() async throws {
        let device = try Device(permission: .allowed)
        let engine = Engine()
        device.state.useIdentity(address, engine: engine)
        await device.state.refresh()
        await device.settle()
        #expect(await device.service.silentChanges.isEmpty, "before Continue")
        await device.state.completeNotice(isEnabled: true)
        await device.settle()
        #expect(await device.service.silentChanges == [true])
        device.state.setEnabled(false)
        await device.settle()
        #expect(await device.service.silentChanges == [true, false])
        device.state.setEnabled(true)
        await device.permission.set(.denied)
        await device.state.refresh()
        await device.settle()
        #expect(await device.service.silentChanges.last == false)
        await device.permission.set(.allowed)
        await device.state.refresh()
        await device.settle()
        device.state.useNoIdentity()
        await device.settle()
        #expect(await device.service.silentChanges.suffix(2) == [true, false])
    }

    @Test("A file from before the repeats is read, and its links are sent again")
    func earlierFile() async throws {
        let link = InstantNotificationLink(address: address)
        let saved = """
        {"isEnabled":true,"isNoticeCompleted":true,"entries":[{"isConfirmed":true,"link":\
        \(String(decoding: try JSONEncoder().encode(link), as: UTF8.self))}]}
        """
        let device = try Device(permission: .allowed, record: completed)
        try Data(saved.utf8).write(to: device.storage.file)
        #expect(try device.storage.load().entries.map(\.link) == [link])
        device.restart()
        await device.open(address)
        #expect(await device.service.links[address] == link)
    }

    @Test("Another token that comes while no server is connected: the switch does not say that it works")
    func newTokenOffline() async throws {
        let device = try Device(permission: .allowed, record: completed)
        await device.open(address)
        device.state.connectionLost()
        #expect(device.state.registration == .active, "the link of this token stays good offline")
        device.state.useDevice(NotificationDevice(token: Data(repeating: 9, count: 32), environment: .sandbox))
        await device.settle()
        #expect(device.state.registration == .waiting && device.state.note(hasMagHopServer: true) == .pending)
        device.state.connectionReturned()
        await device.settle()
        #expect(device.state.registration == .active)
    }

    @Test("Turned off with no server connected: the note says at once that the link is still to be removed")
    func offWithoutConnection() async throws {
        let device = try Device(permission: .allowed, record: completed)
        await device.open(address)
        device.state.connectionLost()
        await device.service.hold()
        device.state.setEnabled(false)
        #expect(device.state.note(hasMagHopServer: true) == .removing)
        device.state.connectionReturned()
        await device.service.release()
        await device.settle()
        #expect(device.state.note(hasMagHopServer: true) == .off)
    }

    @Test("Too many removals: the link of the new identity does not wait for them")
    func pausedRemovalLetsLinksPass() async throws {
        let device = try Device(permission: .allowed, record: completed)
        await device.open(address)
        await device.service.refuse(with: .tryLater(seconds: 3600))
        device.state.connectionLost()
        let other = Fixture.destination(2)
        await device.open(other)
        #expect(await device.service.requests == [.link(address), .remove(address)])
        await device.service.refuse(with: nil)
        device.state.connectionReturned()
        await device.settle()
        #expect(device.state.registration == .active)
        #expect(await device.service.requests == [.link(address), .remove(address), .link(other)])
        device.clock.advance(by: 3601)
        device.state.connectionReturned()
        await device.settle()
        #expect(await device.service.links.keys.map { $0 } == [other])
    }

    @Test("A link that fails is tried again after its own wait, also while removals have to wait longer")
    func pausedRemovalKeepsRetries() async throws {
        let root = try TemporaryDirectory()
        let service = DemoInstantNotificationService()
        var record = completed
        record.entries = [.init(link: InstantNotificationLink(address: Fixture.destination(2)), isConfirmed: true)]
        try InstantNotificationStorage(directory: root.url).save(record)
        let delays = InstantNotificationsTests.Delays()
        let state = InstantNotifications(
            service: service, storage: InstantNotificationStorage(directory: root.url),
            permission: NotificationPermissionAccess(current: { .allowed }, ask: {}),
            sleep: { delay in
                _ = await delays.note(delay)
                try await Task.sleep(for: .seconds(3600))
            }
        )
        state.useDevice(Device.token)
        state.connectionLost()
        await service.refuse(with: .tryLater(seconds: 3000))
        state.useIdentity(address)
        await state.refresh()
        await state.settled()
        await service.refuse(with: .refused)
        state.connectionReturned()
        await state.settled()
        #expect(await service.requests.last == .link(address))
        for _ in 0 ..< 200 where await delays.values.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
        let values = await delays.values
        #expect(values.count == 2 && values[0] > 2990 && values[1] == 60)
    }

    @Test("iOS refuses a token while a removal is under way: it is asked again by itself")
    func noTokenDuringRemoval() async throws {
        let root = try TemporaryDirectory()
        let service = DemoInstantNotificationService()
        var record = completed
        record.entries = [.init(link: InstantNotificationLink(address: Fixture.destination(2)), isConfirmed: true)]
        try InstantNotificationStorage(directory: root.url).save(record)
        let state = InstantNotifications(
            service: service, storage: InstantNotificationStorage(directory: root.url),
            permission: NotificationPermissionAccess(current: { .allowed }, ask: {}), sleep: { _ in }
        )
        await service.hold()
        var asked = 0
        state.requestDevice { [weak state] in
            asked += 1
            if asked > 1 { state?.useDevice(Device.token) }
        }
        state.useIdentity(address)
        await state.refresh()
        #expect(asked == 1)
        state.deviceUnavailable()
        await service.release()
        for _ in 0 ..< 200 where state.registration != .active { try await Task.sleep(for: .milliseconds(10)) }
        #expect(asked == 2 && state.registration == .active)
    }

    @Test("Descriptions and dumps do not show the token")
    func descriptions() {
        var text = "\(Device.token) \([Device.token])"
        dump(Device.token, to: &text)
        #expect(!text.contains("22") && !text.contains("sandbox"))
    }
}

/// The real service against one on a fake node.
@MainActor
@Suite("The service of instant notifications over Reticulum", .serialized)
struct NotifierLinkServiceTests {
    private let address = TestKeys.engine.destinationHash(for: .lxmfDelivery)

    /// The service, whose short connections go to `port`.
    private func makeService(port: UInt16) -> NotifierLinkService {
        NotifierLinkService(service: NotifierKeys.service, server: NodeEndpoint(host: "127.0.0.1", port: port)) { identity, configuration in
            var test = testConfiguration()
            test.sendsRequestsOnly = configuration.sendsRequestsOnly
            return LXMFMessengerEngine(identity: identity, configuration: test)
        }
    }

    @Test("From Continue to Delete identity: one link by its owner, and a removal on a short connection by nobody")
    func wholeWay() async throws {
        let node = try FakeNode()
        let port = try await node.start()
        let agent = NotifierAgent(node: node)
        let engine = LXMFMessengerEngine(identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: testConfiguration())
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Alerts", knownPeers: [])
        await expectEventually { node.connections == 1 }

        let root = try TemporaryDirectory()
        let state = InstantNotifications(
            service: makeService(port: port), storage: InstantNotificationStorage(directory: root.url),
            permission: NotificationPermissionAccess(current: { .allowed }, ask: {})
        )
        state.useDevice(InstantNotificationsTests.Device.token)
        state.useIdentity(address, engine: engine)
        await state.refresh()
        node.send(try NotifierKeys.announce())
        try await Task.sleep(for: .milliseconds(300))
        #expect(agent.linkRequests == 0 && !asksForPath(node), "nothing before Continue")

        await state.completeNotice(isEnabled: true)
        await expectEventually { asksForPath(node) || agent.linkRequests == 1 }
        node.send(try NotifierKeys.announce())
        await expectEventually { state.registration == .active }
        #expect(agent.requests.map(\.path) == ["/v1/link"])
        #expect(agent.requests.first?.identity == TestKeys.engine.publicKey)
        #expect(await engine.core.silentMessages.service == NotifierKeys.service)

        await engine.stop()
        let announces = node.parsed(.announce).count
        node.forgetPackets()
        try await Task.sleep(for: .milliseconds(100))
        state.useNoIdentity()
        await expectEventually { asksForPath(node) }
        node.send(try NotifierKeys.announce())
        await expectEventually { !state.isIdentityLinked && agent.requests.count == 2 }
        await state.settled()
        let removal = try #require(agent.requests.last)
        #expect(removal.path == "/v1/remove" && removal.identity == nil)
        #expect(removal.value.arrayValue?.first?.binaryValue == address)
        #expect(removal.value.arrayValue?.last == agent.requests.first?.value.arrayValue?[2], "the code of the link")
        #expect(node.connections == 2 && node.parsed(.announce).isEmpty && announces > 0)
        #expect(try InstantNotificationStorage(directory: root.url).load().entries.isEmpty)
        node.stop()
    }

    @Test("A link without an engine waits; a server that is away keeps the removal")
    func failures() async throws {
        let service = makeService(port: 1)
        let link = InstantNotificationLink(address: address)
        await #expect(throws: InstantNotificationError.notReady) {
            try await service.link(link, to: InstantNotificationsTests.Device.token, through: nil)
        }
        let removal = Task { try await service.removeLink(link, through: nil) }
        try await Task.sleep(for: .milliseconds(300))
        removal.cancel()
        await #expect(throws: NotifierError.notSent) { try await removal.value }
    }

    @Test("A custom server that leads nowhere near the service: the address never leaves, and nothing is left to remove")
    func neverReached() async throws {
        let node = try FakeNode()
        let port = try await node.start()
        let agent = NotifierAgent(node: node)
        let engine = LXMFMessengerEngine(identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: testConfiguration())
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Alerts", knownPeers: [])
        await expectEventually { node.connections == 1 }
        let root = try TemporaryDirectory()
        let storage = InstantNotificationStorage(directory: root.url)
        try storage.save(InstantNotificationRecord(isEnabled: true, isNoticeCompleted: true))
        let state = InstantNotifications(
            service: makeService(port: port), storage: storage,
            permission: NotificationPermissionAccess(current: { .allowed }, ask: {}),
            sleep: { _ in try await Task.sleep(for: .seconds(3600)) }
        )
        state.useDevice(InstantNotificationsTests.Device.token)
        state.useIdentity(address, engine: engine)
        await state.refresh()
        await expectEventually { asksForPath(node) }

        state.setEnabled(false)
        await state.settled()
        #expect(!state.isIdentityLinked && state.note(hasMagHopServer: false) == .off)
        #expect(try storage.load().entries.isEmpty)
        await engine.stop()
        state.useNoIdentity()
        await state.settled()
        #expect(node.connections == 1 && agent.linkRequests == 0, "no connection for a removal of nothing")
        node.stop()
    }

    @Test("What the service answers", arguments: [
        (Int64(0), InstantNotificationError?.none), (3, .tryLater(seconds: 60)), (1, .refused), (2, .refused), (4, .refused), (9, .refused),
    ])
    func answers(status: Int64, error: InstantNotificationError?) async throws {
        let engine = AnsweringEngine(answer: NotifierAnswer(.array([.int(status), .int(status == 3 ? 60 : 0)]))!)
        let service = makeService(port: 1)
        let link = InstantNotificationLink(address: address)
        var thrown: InstantNotificationError?
        do {
            try await service.link(link, to: InstantNotificationsTests.Device.token, through: engine)
        } catch {
            thrown = error as? InstantNotificationError
        }
        #expect(thrown == error)
    }

    /// An engine whose service always answers the same.
    private final class AnsweringEngine: NotifierRequesting {
        let answer: NotifierAnswer

        /// Creates the engine.
        init(answer: NotifierAnswer) { self.answer = answer }

        /// Returns the answer.
        func ask(_ request: NotifierRequest, of service: NotifierDestination, within limit: TimeInterval) async throws -> NotifierAnswer { answer }

        /// Does nothing.
        func announceSilentMessages(to service: NotifierDestination?) async {}
    }

    /// Whether a packet asks for the path of the service.
    private func asksForPath(_ node: FakeNode) -> Bool {
        node.parsed(.data).contains {
            $0.packet.destinationHash == PathRequest.controlDestinationHash
                && PathRequest(data: $0.packet.data)?.destinationHash == NotifierKeys.service.hash
        }
    }
}
