// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import RNSKit
import Testing

/// The next hop of the route samples, `a3f9…12c0`.
private let hilltop = Data(hex: "a3f9e27b5d4c8a01f6b3d2e9c47a12c0")!
/// A server of the route samples.
private let server = ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "192.0.2.10", port: 4242))
/// Before every lookup of the tests: a cached path learned then is never fresh.
private let learned = Date(timeIntervalSince1970: 1_700_000_000)

/// A known path of the samples.
private func path(_ hops: Int?, server: ServerEndpoint? = server, nextHop: Data? = hilltop, name: String? = nil, merged: Bool = false) -> KnownDeliveryPath {
    KnownDeliveryPath(
        hops: hops, server: server, nextHop: nextHop, nextHopName: name, serverIsNextHop: merged,
        timestamp: learned, expires: learned.addingTimeInterval(PathTable.defaultPathTimeout)
    )
}

/// The route of a sample path, to Maya Chen through Demo Server.
private func route(_ path: KnownDeliveryPath) -> DeliveryPathRoute {
    DeliveryPathRoute(path: path, contactName: "Maya Chen", serverName: path.server == nil ? nil : "Demo Server")
}

@Suite("Delivery path route")
struct DeliveryPathRouteTests {
    @Test("Three hops: server, named next hop, one counted hop, the contact; read as one sentence")
    func threeHops() {
        let route = route(path(3, name: "Hilltop"))
        #expect(route.countText == "3 hops")
        #expect(route.steps.map(\.kind) == [.device, .server, .transport, .gap, .contact])
        #expect(route.steps[1].role == "Your server")
        #expect(route.steps[2].title == "Hilltop")
        #expect(route.steps[2].detail == "a3f9…12c0")
        #expect(route.steps[2].role == "Next hop")
        #expect(route.steps[3].title == "+1 more hop")
        #expect(route.steps[3].role == "Unknown")
        #expect(route.note == DeliveryPathRoute.gapNote)
        #expect(route.sentence == "3 hops. You via your server Demo Server, then next hop Hilltop, a 3 f 9, ending in 1 2 c 0, "
            + "then 1 more hop without node details, then Maya Chen.")
    }

    @Test("Zero hops on a local network: the two endpoints, no server")
    func local() {
        let route = route(path(0, server: nil, nextHop: nil))
        #expect(route.countText == "0 hops")
        #expect(route.steps.map(\.kind) == [.device, .contact])
        #expect(route.steps[0].role == "Local network")
        #expect(route.note == "This device can reach the contact on the local network.")
        #expect(route.sentence == "0 hops. You over the local network, then Maya Chen.")
    }

    @Test("One hop: the contact is the next hop; the server adds no hop and no transport is drawn")
    func oneHop() {
        let route = route(path(1, nextHop: nil))
        #expect(route.countText == "1 hop")
        #expect(route.steps.map(\.kind) == [.device, .server, .contact])
        #expect(route.note == "The contact is the next hop. The server is your connection to the network.")
    }

    @Test("Two hops through an unnamed node: its short hash alone, and no gap")
    func twoHops() {
        let route = route(path(2))
        #expect(route.steps.map(\.kind) == [.device, .server, .transport, .contact])
        #expect(route.steps[2].title == "a3f9…12c0")
        #expect(route.steps[2].titleIsHash)
        #expect(route.steps[2].detail == nil)
        #expect(route.note == "The count includes the contact.")
    }

    @Test("Seven hops through a server proved to be the next hop: combined labels and +5 more hops")
    func manyMerged() {
        let route = route(path(7, merged: true))
        #expect(route.steps.map(\.kind) == [.device, .server, .gap, .contact])
        #expect(route.steps[1].role == "Server · Next hop")
        #expect(route.steps[1].detail == "a3f9…12c0")
        #expect(route.steps[2].title == "+5 more hops")
    }

    @Test("Without a proof the server and the next hop stay apart, even with the same name")
    func notMergedWithoutProof() {
        let route = route(path(7, name: "Demo Server"))
        #expect(route.steps.map(\.kind) == [.device, .server, .transport, .gap, .contact])
    }

    @Test("Partial data: no count, or no next hop, shows only the known endpoints")
    func partial() {
        let unknown = route(path(nil))
        #expect(unknown.countText == "Hop count unavailable")
        #expect(unknown.steps.map(\.kind) == [.device, .server, .contact])
        #expect(unknown.note == "The network did not provide a hop count.")
        let anonymous = route(path(5, nextHop: nil))
        #expect(anonymous.countText == "5 hops")
        #expect(anonymous.steps.map(\.kind) == [.device, .server, .contact])
    }
}

@Suite("Delivery path facts")
struct DeliveryPathTextTests {
    @Test("Expiry, link and timestamp texts")
    func texts() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(DeliveryPathText.expiry(now.addingTimeInterval(PathTable.defaultPathTimeout - 240), now: now) == "In 6 days")
        #expect(DeliveryPathText.expiry(now.addingTimeInterval(86_400), now: now) == "In 1 day")
        #expect(DeliveryPathText.expiry(now.addingTimeInterval(5 * 3600 + 10), now: now) == "In 5 h")
        #expect(DeliveryPathText.expiry(now.addingTimeInterval(12 * 60), now: now) == "In 12 min")
        #expect(DeliveryPathText.expiry(now.addingTimeInterval(-1), now: now) == "Expired")
        #expect(DeliveryPathText.directLink(isOpen: true, roundTrip: 0.2404) == "Open · 240 ms round trip")
        #expect(DeliveryPathText.directLink(isOpen: true, roundTrip: nil) == "Open")
        #expect(DeliveryPathText.directLink(isOpen: false, roundTrip: 0.24) == "Closed")
        #expect(DeliveryPathText.timestampLabel(.learned) == "Learned")
        #expect(DeliveryPathText.timestampLabel(.confirmed) == "Last confirmed")
        #expect(DeliveryPathText.timestampLabel(.updated) == "Last updated")
    }
}

@Suite("Recent deliveries")
struct RecentDeliveryTests {
    private let peer = Fixture.destination(0x11)
    private let relay = Fixture.destination(0x77)
    private let base = Date(timeIntervalSince1970: 1_800_000_000)

    /// An outbound message sent `minutes` after `base`.
    private func outbound(_ minutes: Double, _ delivery: DeliveryState, route: DeliveryRoute?) -> StoredMessage {
        var message = StoredMessage(peer: peer, direction: .outbound, text: "secret", date: base.addingTimeInterval(minutes * 60), delivery: delivery)
        message.route = route
        return message
    }

    @Test("Recorded methods, newest first, at most three; in-progress and failed messages are left out")
    func list() {
        var stored = outbound(1, .storedForDelivery(at: base.addingTimeInterval(90)), route: .propagated)
        stored.storedOnRelay = relay
        stored.storedOnRelayAt = base.addingTimeInterval(90)
        let messages = [
            stored,
            outbound(2, .sent(at: base.addingTimeInterval(120)), route: .direct),
            outbound(3, .delivered(at: base.addingTimeInterval(200)), route: .opportunistic),
            outbound(4, .failed(reason: "No path"), route: .opportunistic),
            outbound(5, .waitingForPath, route: nil),
            StoredMessage(peer: peer, direction: .inbound, text: "hi", date: base.addingTimeInterval(400)),
        ]
        let rows = RecentDelivery.list(from: messages)
        #expect(rows.map(\.method) == [.direct, .directLink, .storedOnRelay(relay)])
        #expect(rows.map(\.title) == ["Direct", "Direct link", "Stored on relay"])
        #expect(rows[2].date == base.addingTimeInterval(90))
        #expect(RecentDelivery.list(from: messages, limit: 1).count == 1)
    }

    @Test("A message without a recorded route reads Not recorded")
    func notRecorded() {
        let rows = RecentDelivery.list(from: [outbound(1, .sent(at: base), route: nil)])
        #expect(rows.map(\.method) == [.notRecorded])
        #expect(rows.first?.title == "Not recorded")
    }
}

@MainActor
@Suite("Find a new path")
struct DeliveryPathFinderTests {
    private let alice = Fixture.destination(0xA1)

    /// A launched model on a recording mock, with the real clock (the finder compares the
    /// engine's eligible time with it).
    private func makeModel() async throws -> (MessengerModel, MockMessengerEngine, TemporaryDirectory) {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        var settings = store.settings
        settings.displayName = "Tester"
        settings.endpoint = NodeEndpoint(host: "192.0.2.10", port: 4242)
        store.updateSettings(settings)
        let engine = MockMessengerEngine(ownDestination: Fixture.destination(0x99))
        let model = MessengerModel(engine: engine, store: store)
        await model.launch()
        return (model, engine, directory)
    }

    /// The lookups the engine received.
    private func lookups(_ engine: MockMessengerEngine) -> Int {
        engine.calls.filter { if case .lookUpPath = $0 { true } else { false } }.count
    }

    @Test("A fresh path answers the lookup; taps meanwhile are coalesced into one request")
    func found() async throws {
        let (model, engine, _) = try await makeModel()
        engine.setPathReport(DeliveryPathReport(path: .noPath), for: alice)
        engine.setPathLookup(.answer(path(2), after: 0.2), for: alice)
        let finder = DeliveryPathFinder(messenger: model, answerTimeout: 5, pollInterval: 0.05)
        async let first: Void = finder.findPath(to: alice)
        async let second: Void = finder.findPath(to: alice)
        _ = await (first, second)
        #expect(lookups(engine) == 1)
        #expect(finder.lookup(for: alice)?.outcome == .found)
        #expect(finder.lookup(for: alice)?.isLooking == false)
        #expect(model.announcement?.text == "Path found. 2 hops.")
        // Not again before the engine allows it.
        #expect(!finder.canLookUp(alice, at: Date()))
        await finder.findPath(to: alice)
        #expect(lookups(engine) == 1)
        #expect(finder.canLookUp(alice, at: Date().addingTimeInterval(46)))
    }

    @Test("A cached path that is not renewed does not answer; the timeout keeps it valid")
    func retained() async throws {
        let (model, engine, _) = try await makeModel()
        engine.setPathReport(DeliveryPathReport(path: .known(path(3))), for: alice)
        engine.setPathLookup(.silent, for: alice)
        let finder = DeliveryPathFinder(messenger: model, answerTimeout: 0.3, pollInterval: 0.05)
        await finder.findPath(to: alice)
        #expect(finder.lookup(for: alice)?.outcome == .noAnswer)
        #expect(model.announcement?.text == "No answer. Your current path is still valid.")
        #expect(await model.deliveryPathReport(to: alice).path == .known(path(3)))
    }

    @Test("No answer without a path, and nothing at all when not connected")
    func noAnswerAndOffline() async throws {
        let (model, engine, _) = try await makeModel()
        engine.setPathLookup(.silent, for: alice)
        let finder = DeliveryPathFinder(messenger: model, answerTimeout: 0.2, pollInterval: 0.05)
        await finder.findPath(to: alice)
        #expect(finder.lookup(for: alice)?.outcome == .noAnswer)
        #expect(model.announcement?.text == "No answer. Try again later.")

        let bob = Fixture.destination(0xB0)
        engine.setPathLookup(.start(.notConnected), for: bob)
        await finder.findPath(to: bob)
        #expect(finder.lookup(for: bob) == nil)
        #expect(finder.canLookUp(bob, at: Date()))
    }

    @Test("A contact blocked during the lookup is dropped and the late result ignored; blocked contacts send nothing")
    func blocked() async throws {
        let (model, engine, _) = try await makeModel()
        engine.setPathReport(DeliveryPathReport(path: .noPath), for: alice)
        engine.setPathLookup(.answer(path(2), after: 0.3), for: alice)
        let finder = DeliveryPathFinder(messenger: model, answerTimeout: 2, pollInterval: 0.05)
        let lookup = Task { await finder.findPath(to: alice) }
        await expectEventually { finder.lookups[alice]?.isLooking == true && lookups(engine) == 1 }
        _ = await model.block(alice)
        await lookup.value
        #expect(finder.lookups[alice] == nil)
        #expect(finder.lookup(for: alice) == nil)
        await finder.findPath(to: alice)
        #expect(lookups(engine) == 1)
    }
}
