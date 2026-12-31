// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import Testing

@MainActor
@Suite("The first setup without a connection")
struct ConnectionIssueTests {
    typealias Harness = StoreModelTests.Harness

    /// The fixed time of the harness model.
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private nonisolated static let timeout = "Connection timed out after 10 seconds"
    private nonisolated static let denial = "Host unreachable: local network access is off"

    /// Reports that a server waits to try again.
    private func fail(_ model: MessengerModel, _ id: UUID, reason: String, after seconds: TimeInterval = 600) {
        let status = ConnectionStatus.waitingToReconnect(retryAt: now.addingTimeInterval(seconds), reason: reason)
        model.handle(.serverStatus(id: id, status))
        model.handle(.connection(status))
    }

    @Test("The only server has an issue with its texts, until it connects")
    func onlyServer() async throws {
        let harness = try Harness()
        await harness.model.launch()
        let model = harness.model, server = model.settings.servers.primary
        #expect(model.connectionIssue == nil)
        fail(model, server.id, reason: Self.timeout)
        let issue = try #require(model.connectionIssue)
        #expect(issue.kind == .unreachable && issue.server == server && !issue.isTrying)
        #expect(issue.title == "Server unreachable")
        #expect(issue.message == ConnectionPhase.unreachableNotice)
        #expect(issue.retryDetail(now: now) == "Retrying in 10 min")
        #expect(model.connectionPhase.summary == .disconnected, "Chats says Disconnected")

        model.handle(.connection(.connecting))
        #expect(model.connectionIssue?.isTrying == true)
        #expect(model.connectionIssue?.retryDetail(now: now) == "Retrying now…")

        fail(model, server.id, reason: Self.denial)
        let denied = try #require(model.connectionIssue)
        #expect(denied.kind == .localNetworkDenied && denied.title == "Local access off")
        #expect(denied.retryDetail(now: now) == nil)

        model.handle(.serverStatus(id: server.id, .connected))
        model.handle(.connection(.connected))
        #expect(model.connectionIssue == nil)
        fail(model, server.id, reason: Self.timeout)
        #expect(model.connectionIssue == nil, "a connection that was lost is no server that never answered")
    }

    @Test("A pause is no issue, and neither is one of several servers")
    func noIssue() async throws {
        let harness = try Harness()
        await harness.model.launch()
        let model = harness.model, first = model.settings.servers.primary
        fail(model, first.id, reason: ConnectionStatus.pausedReason)
        #expect(model.connectionIssue == nil)
        let servers = ServersModel(model: model)
        _ = await servers.add(ServerDraft(name: "Second", host: "10.0.0.5"))
        fail(model, first.id, reason: Self.timeout)
        #expect(model.connectionPhase.isProblem && model.connectionIssue == nil)
    }

    @Test("Edit server changes the server that failed, not always the first one")
    func repairsTheFailedServer() async throws {
        let harness = try Harness()
        await harness.model.launch()
        let model = harness.model, servers = ServersModel(model: harness.model)
        _ = await servers.add(ServerDraft(name: "Local", host: "10.0.0.5"))
        let first = servers.servers[0], second = servers.servers[1]
        #expect(model.serverToRepair == first)
        model.handle(.serverStatus(id: second.id, .waitingToReconnect(retryAt: now, reason: Self.denial)))
        #expect(model.serverToRepair == second)
    }

    @Test("Coming back gives a refused server one attempt, also when its retry is overdue")
    func oneAttemptOnReturn() async throws {
        let harness = try Harness()
        await harness.model.launch()
        let id = harness.model.settings.servers.primary.id
        fail(harness.model, id, reason: Self.denial, after: -5)
        await harness.model.sceneDidBecomeActive()
        #expect(harness.starts.count == 2)
        await harness.model.sceneDidBecomeActive()
        #expect(harness.starts.count == 2, "the attempt still runs")
    }

    @Test("A refusal keeps the normal waits for a while, then waits for the user")
    func denialWait() {
        var wait = LocalNetworkDenialWait()
        for attempt in 1...LocalNetworkDenialWait.scheduledAttempts {
            #expect(wait.delay(after: Self.denial, scheduled: 5) == 5, "refusal \(attempt)")
        }
        #expect(!wait.isHolding)
        #expect(wait.delay(after: Self.denial, scheduled: 5) == LocalNetworkDenialWait.hold)
        #expect(wait.delay(after: Self.denial, scheduled: 1) == LocalNetworkDenialWait.hold, "one attempt, then it waits again")
        #expect(wait.isHolding)
        #expect(wait.delay(after: Self.timeout, scheduled: 5) == 5)
        #expect(!wait.isHolding && wait.count == 0)
        for _ in 0..<40 { #expect(wait.delay(after: Self.timeout, scheduled: 60) == 60) }
    }

    @Test("Edit server opens with the saved values and keeps a correction")
    func editing() async throws {
        let harness = try Harness(displayName: nil)
        await harness.model.launch()
        let setup = FirstServerSetup(model: harness.model, name: "Tester")
        #expect(await setup.connect())
        setup.prepareToEdit()
        #expect(setup.choice == .custom)
        #expect(setup.draft == ServerDraft(name: "Prometheus One", host: "1.maghop.app", port: "4242"))
        setup.draft = ServerDraft(name: "Home", host: "192.0.2.10", port: "4965")
        setup.prepareToEdit()
        #expect(setup.draft == ServerDraft(name: "Home", host: "192.0.2.10", port: "4965"))
    }

    @Test("Once a server is saved, a relaunch goes to the chats with the same name and server")
    func relaunch() async throws {
        let harness = try Harness(displayName: nil)
        await harness.model.launch()
        let setup = FirstServerSetup(model: harness.model, name: "Tester")
        setup.choice = .custom
        setup.draft = ServerDraft(name: "Home", host: "192.0.2.10")
        #expect(await setup.connect())
        fail(harness.model, harness.model.settings.servers.primary.id, reason: Self.timeout)
        let store = try MessengerStore(directory: harness.directory.url)
        let relaunched = MessengerModel(engine: harness.engine, store: store)
        #expect(!relaunched.needsSetup)
        #expect(relaunched.settings.displayName == "Tester")
        #expect(relaunched.settings.servers == harness.model.settings.servers)
        #expect(relaunched.settings.connectionEnabled)
    }

    @Test("Prometheus One takes the place of the failed server and leaves the others alone")
    func chooseAnother() async throws {
        let harness = try Harness()
        await harness.model.launch()
        let servers = ServersModel(model: harness.model)
        _ = await servers.add(ServerDraft(name: "Second", host: "10.0.0.5"))
        let failed = servers.servers[0], second = servers.servers[1]
        #expect(await servers.useDefaultServer(insteadOf: failed.id).isSaved)
        #expect(servers.servers.count == 2 && servers.servers[1] == second)
        #expect(servers.servers[0].id == failed.id)
        #expect(servers.servers[0].name == DefaultServer.name && servers.servers[0].address == DefaultServer.address)
        // Already in the list, and off: it is turned on, and the failed server stays.
        await servers.disconnect(failed.id)
        #expect(await servers.useDefaultServer(insteadOf: second.id).isSaved)
        #expect(servers.servers.count == 2 && servers.servers[1] == second)
        #expect(servers.isActive(failed.id))
    }
}
