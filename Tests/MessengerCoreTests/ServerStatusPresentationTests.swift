// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import Testing

@MainActor
@Suite("Server status presentation")
struct ServerStatusPresentationTests {
    typealias Harness = StoreModelTests.Harness

    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("The retry countdown rounds up and says when the attempt is due")
    func retryCountdown() {
        #expect(ConnectionPhase.retryCountdown(retryAt: now.addingTimeInterval(7.2), now: now) == "Retrying in 8 s")
        #expect(ConnectionPhase.retryCountdown(retryAt: now.addingTimeInterval(59), now: now) == "Retrying in 59 s")
        #expect(ConnectionPhase.retryCountdown(retryAt: now.addingTimeInterval(60), now: now) == "Retrying in 1 min")
        #expect(ConnectionPhase.retryCountdown(retryAt: now.addingTimeInterval(61), now: now) == "Retrying in 2 min")
        #expect(ConnectionPhase.retryCountdown(retryAt: now.addingTimeInterval(600), now: now) == "Retrying in 10 min")
        #expect(ConnectionPhase.retryCountdown(retryAt: now, now: now) == "Retrying now…")
        #expect(ConnectionPhase.retryCountdown(retryAt: now.addingTimeInterval(-3), now: now) == "Retrying now…")
        #expect(ConnectionPhase.retryCountdown(retryAt: nil, now: now) == "Retrying now…")
        #expect(
            ConnectionPhase.retryText(reason: "No data from the node", retryAt: now.addingTimeInterval(8), now: now)
                == "The server stopped responding. Retrying in 8 s."
        )
        #expect(
            ConnectionPhase.retryText(reason: "No data from the node", retryAt: nil, now: now)
                == "The server stopped responding. Retrying now…"
        )
    }

    @Test("A row shows peers when connected and the retry schedule while waiting")
    func rowDetail() {
        #expect(ServerStatus.connection(.connected).rowDetail(activePeerCount: 1, now: now) == "1 active peer")
        #expect(ServerStatus.connection(.connected).rowDetail(activePeerCount: 0, now: now) == "0 active peers")
        #expect(ServerStatus.connection(.connected).rowDetail(activePeerCount: 5, now: now) == "5 active peers")
        #expect(ServerStatus.connection(.connecting).rowDetail(activePeerCount: 3, now: now) == nil)
        #expect(ServerStatus.disconnected.rowDetail(activePeerCount: 3, now: now) == nil)
        #expect(ServerStatus.connection(.localNetworkDenied).rowDetail(activePeerCount: 0, now: now) == nil)

        let lost = ServerStatus.connection(.lost(retryAt: now.addingTimeInterval(12), reason: "Connection reset"))
        #expect(lost.rowDetail(activePeerCount: 4, now: now) == "Retrying in 12 s")
        let unreachable = ServerStatus.connection(.unreachable(retryAt: nil, reason: "Operation timed out"))
        #expect(unreachable.retryDetail(now: now) == "Retrying now…")
        let refused = ServerStatus.connection(
            .lost(retryAt: now.addingTimeInterval(300), reason: ConnectionStatus.refusedReason + " (3 times in a row)")
        )
        #expect(refused.retryDetail(now: now) == "Waiting to retry")
    }

    @Test("A notice names its server only when asked to")
    func noticeText() {
        let server = ServerEntry(name: "North Ridge", host: "rns.example.org")
        let lost = ConnectionPhase.lost(retryAt: now.addingTimeInterval(8), reason: "No data from the node")
        #expect(
            ServerNotice.notice(for: lost, server: server, namesServer: false, now: now)
                == ServerNotice(id: server.id, kind: .retry, text: "The server stopped responding. Retrying in 8 s.")
        )
        #expect(
            ServerNotice.notice(for: lost, server: server, namesServer: true, now: now)?.text
                == "North Ridge: The server stopped responding. Retrying in 8 s."
        )
        #expect(
            ServerNotice.notice(for: .localNetworkDenied, server: server, namesServer: true, now: now)
                == ServerNotice(id: server.id, kind: .localNetworkDenied, text: "North Ridge: " + ConnectionPhase.localNetworkNotice)
        )
        #expect(ServerNotice.notice(for: .unreachable(retryAt: nil, reason: "x"), server: server, namesServer: false, now: now)?.kind == .unreachable)
        #expect(ServerNotice.notice(for: .connected, server: server, namesServer: true, now: now) == nil)
        #expect(ServerNotice.notice(for: .connecting, server: server, namesServer: true, now: now) == nil)
        #expect(ServerNotice.notice(for: .off, server: server, namesServer: true, now: now) == nil)
    }

    @Test("With several servers, each problem server gets its own named notice in the saved order")
    func notices() async throws {
        let harness = try Harness()
        await harness.model.launch()
        let servers = ServersModel(model: harness.model)
        let primary = try #require(servers.servers.first)
        harness.model.handle(.serverStatus(id: primary.id, .waitingToReconnect(retryAt: now.addingTimeInterval(5), reason: "Operation timed out")))
        #expect(!servers.namesServers)
        #expect(servers.notices(now: now) == [
            ServerNotice(id: primary.id, kind: .unreachable, text: ConnectionPhase.unreachableNotice)
        ])

        // The harness server is already in the list, so the third server needs another address:
        // the list rejects a duplicate, and indexing past it would crash the test run.
        #expect(await servers.add(ServerDraft(name: "North Ridge", host: "rns.example.org")).isSaved)
        #expect(await servers.add(ServerDraft(name: "", host: "192.168.1.40")).isSaved)
        try #require(servers.servers.count == 3)
        let second = servers.servers[1]
        let third = servers.servers[2]
        #expect(servers.namesServers)

        harness.model.handle(.serverStatus(id: second.id, .connected))
        harness.model.handle(.serverStatus(id: third.id, .waitingToReconnect(retryAt: now, reason: "PolicyDenied (-65570)")))
        harness.model.handle(.connection(.connected))
        #expect(servers.notices(now: now) == [
            ServerNotice(id: primary.id, kind: .unreachable, text: "\(primary.label): " + ConnectionPhase.unreachableNotice),
            ServerNotice(id: third.id, kind: .localNetworkDenied, text: "192.168.1.40: " + ConnectionPhase.localNetworkNotice)
        ])

        // A server that is turned off has no notice.
        await servers.disconnect(primary.id)
        #expect(servers.notices(now: now).map(\.id) == [third.id])

        await harness.model.disconnect()
        #expect(servers.notices(now: now).isEmpty)
    }
}
