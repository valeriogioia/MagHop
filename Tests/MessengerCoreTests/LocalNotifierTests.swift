// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

/// The app's engine against the real service with a stand-in for Apple, as `tools/local` of
/// maghop-notifier runs it on this Mac. Runs when `MAGHOP_LOCAL_NOTIFIER` names its output, which
/// tells what the service did. The engine takes only announces with the work of the public network,
/// so the service, the relay and their server must not be set to less (`destination_cost`):
///
///     tools/local > notifier.log &
///     MAGHOP_LOCAL_NOTIFIER=notifier.log swift test --filter LocalNotifierTests
@Suite(
    "Instant notifications against the local service", .serialized,
    .enabled(if: ProcessInfo.processInfo.environment["MAGHOP_LOCAL_NOTIFIER"] != nil)
)
struct LocalNotifierTests {
    private static let server = NodeEndpoint(host: "127.0.0.1", port: 4343)

    /// The service of `tools/local`: its private key is public.
    private func service() throws -> NotifierDestination {
        let key = try #require(Data(hex: """
        07a37cbc142093c8b755dc1b10e86cb426374ad16aa853ed0bdfc0b2b86d1c7c\
        e7f162a10bec559afea195e4dce84b69568d5d2cb0963eb446c0685e2b17f2f0
        """))
        return try #require(NotifierDestination(publicKey: key))
    }

    /// What the service printed so far.
    private func output() -> String {
        let file = ProcessInfo.processInfo.environment["MAGHOP_LOCAL_NOTIFIER"] ?? ""
        return (try? String(contentsOfFile: file, encoding: .utf8)) ?? ""
    }

    /// What it printed after its first `count` characters.
    private func news(since count: Int) -> String {
        String(output().dropFirst(count))
    }

    /// Starts an engine on the local server.
    private func start(_ identity: Identity, name: String) async -> (engine: LXMFMessengerEngine, events: EventLog) {
        var configuration = EngineConfiguration()
        configuration.announceDelay = 0.5
        configuration.relayDelay = 1
        configuration.silenceTimeout = 0
        let logHandler: (@Sendable (String) -> Void)?
        if ProcessInfo.processInfo.environment["ENGINE_TEST_LOG"] != nil {
            logHandler = { line in print("LOG \(line)") }
        } else {
            logHandler = nil
        }
        let engine = LXMFMessengerEngine(
            identity: identity, configuration: configuration, logHandler: logHandler
        )
        let events = EventLog(engine.events())
        await engine.start(endpoint: Self.server, displayName: name, knownPeers: [])
        return (engine, events)
    }

    @Test("Link, repeat, a silent receipt, a text that rings, and a removal without the identity", .timeLimit(.minutes(20)))
    func wholeWay() async throws {
        let notifier = NotifierLinkService(service: try service(), server: Self.server) { identity, configuration in
            LXMFMessengerEngine(identity: identity, configuration: configuration)
        }
        // A new recipient each time: the server blocks an address that announces itself too often.
        let owner = Identity()
        let address = owner.destinationHash(for: .lxmfDelivery)
        let link = InstantNotificationLink(address: address)
        let device = NotificationDevice(token: Data((0 ..< 32).map { _ in UInt8.random(in: 0 ... 255) }), environment: .sandbox)

        // The recipient links its device twice, then leaves.
        let recipient = await start(owner, name: "Recipient")
        #expect(await eventually { recipient.events.connectedCount == 1 })
        try await notifier.link(link, to: device, through: recipient.engine)
        try await notifier.link(link, to: device, through: recipient.engine)

        let sender = await start(Identity(), name: "Sender")
        #expect(await eventually { sender.events.connectedCount == 1 })
        await notifier.setSilentMessages(true, through: sender.engine)
        await recipient.engine.announce()
        // The relay is new at each start of the service, and announces itself only then.
        let relay = try #require(output().firstMatch(of: /relay +([0-9a-f]{32})/).flatMap { Data(hex: String($0.1)) })
        await sender.engine.requestPath(for: relay)
        try #require(await eventually(timeout: 300) {
            sender.events.peers.contains { $0.destination == address } && !sender.events.relaysHeard.isEmpty
        })
        await recipient.engine.stop()

        // A receipt gets no alert, a text does. The service looks at the relay every few seconds.
        let alert = "ALERT to the device \(device.token.prefix(4).hex)"
        let beforeReceipt = output().count
        await sender.engine.core.sendDeliveryReceipt(
            id: UUID(), to: address, messageHashes: [Data(repeating: 7, count: 32)], issuedAt: Date(), retryUntil: Date().addingTimeInterval(3600)
        )
        #expect(await eventually { news(since: beforeReceipt).contains("messages on the relay") })
        #expect(news(since: beforeReceipt).contains("messages named as silent"))
        try await Task.sleep(for: .seconds(15))
        #expect(!news(since: beforeReceipt).contains(alert))
        let beforeText = output().count
        await sender.engine.send(id: UUID(), to: address, content: "Something to read")
        #expect(await eventually(timeout: 120) { news(since: beforeText).contains(alert) })
        #expect(!news(since: beforeText).contains("messages named as silent"))
        await sender.engine.stop()

        // Nobody is left to ask for the removal: a short connection does it. Twice is done as well.
        let beforeRemoval = output().count
        try await notifier.removeLink(link, through: nil)
        #expect(await eventually { news(since: beforeRemoval).contains("devices linked") })
        try await notifier.removeLink(link, through: nil)
    }
}
