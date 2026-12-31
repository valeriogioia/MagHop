// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import Testing

/// A Gregorian calendar in a time zone with daylight-saving time.
private func romeCalendar(_ zone: String = "Europe/Rome") -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: zone)!
    return calendar
}

private let english = Locale(identifier: "en_US")

/// A local date in `calendar`.
private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0, in calendar: Calendar = romeCalendar()) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
}

@Suite("Contact last-heard tiers")
struct ContactActivityTierTests {
    private let now = date(2026, 12, 11, 9, 41)

    /// The subtitle for an observation `elapsed` seconds before `now`.
    private func text(elapsed: TimeInterval?, open: Bool = false) -> String {
        let heard = elapsed.map { now.addingTimeInterval(-$0) }
        return ContactActivity(isLinkOpen: open, lastHeard: heard, now: now).text(now: now, calendar: romeCalendar(), locale: english)
    }

    @Test("Each tier starts exactly at its boundary")
    func boundaries() {
        #expect(text(elapsed: 0) == "Active")
        #expect(text(elapsed: 2 * 3600 - 1) == "Active")
        #expect(text(elapsed: 2 * 3600) == "Heard recently")
        #expect(text(elapsed: 24 * 3600 - 1) == "Heard recently")
        #expect(text(elapsed: 24 * 3600) == "Last heard 1 day ago")
        #expect(text(elapsed: 48 * 3600 - 1) == "Last heard 1 day ago")
        #expect(text(elapsed: 3 * 24 * 3600) == "Last heard 3 days ago")
        #expect(text(elapsed: 7 * 24 * 3600 - 1) == "Last heard 6 days ago")
        #expect(text(elapsed: 7 * 24 * 3600) == "Last heard Dec 4")
        #expect(text(elapsed: nil) == "Not heard yet")
    }

    @Test("An open link reads Connected whatever the history; a future observation reads Active")
    func connectedAndFuture() {
        #expect(text(elapsed: nil, open: true) == "Connected")
        #expect(text(elapsed: 30 * 24 * 3600, open: true) == "Connected")
        #expect(text(elapsed: -600) == "Active")
        let activity = ContactActivity(isLinkOpen: true, lastHeard: nil, now: now)
        #expect(activity.accessibilityText(now: now) == "direct link open")
        #expect(ContactActivity(isLinkOpen: false, lastHeard: nil, now: now).accessibilityText(now: now) == "Not heard yet")
    }

    @Test("The date tier adds the year for an earlier calendar year")
    func dateTierYear() {
        let heard = date(2025, 12, 30, 22, 0)
        let januaryNow = date(2026, 1, 8, 9, 0)
        let activity = ContactActivity(isLinkOpen: false, lastHeard: heard, now: januaryNow)
        #expect(activity == .onDate(heard))
        #expect(activity.text(now: januaryNow, calendar: romeCalendar(), locale: english) == "Last heard Dec 30, 2025")
        let sameYear = ContactActivity(isLinkOpen: false, lastHeard: date(2026, 11, 29, 9, 0), now: now)
        #expect(sameYear.text(now: now, calendar: romeCalendar(), locale: english) == "Last heard Nov 29")
    }

    @Test("Tiers use elapsed time across midnight and daylight-saving changes")
    func elapsedAcrossDST() {
        // Europe/Rome leaves summer time on 25 Oct 2026 at 03:00: that local day has 25 hours.
        let heard = date(2026, 10, 24, 23, 30)
        // 23 elapsed hours later, the wall clock reads 23:30 minus one hour on the next day.
        let later = heard.addingTimeInterval(23 * 3600)
        #expect(ContactActivity(isLinkOpen: false, lastHeard: heard, now: later) == .heardRecently)
        // Exactly 24 elapsed hours, although the wall clock shows 22:30 of the next day.
        let dayLater = heard.addingTimeInterval(24 * 3600)
        #expect(romeCalendar().component(.hour, from: dayLater) == 22)
        #expect(ContactActivity(isLinkOpen: false, lastHeard: heard, now: dayLater) == .daysAgo(1))
        // Into summer time (29 Mar 2026 has 23 hours): still whole elapsed days.
        let spring = date(2026, 3, 28, 12, 0)
        #expect(ContactActivity(isLinkOpen: false, lastHeard: spring, now: spring.addingTimeInterval(48 * 3600 - 60)) == .daysAgo(1))
        // Shortly after local midnight, a message from late yesterday is still recent.
        let lateEvening = date(2026, 12, 10, 23, 50)
        #expect(ContactActivity(isLinkOpen: false, lastHeard: lateEvening, now: date(2026, 12, 11, 0, 10)) == .active)
        #expect(ContactActivity(isLinkOpen: false, lastHeard: lateEvening, now: date(2026, 12, 11, 2, 0)) == .heardRecently)
    }

    @Test("The next boundary is the next tier change, and none in the date tier")
    func nextBoundary() {
        let heard = now.addingTimeInterval(-600)
        #expect(ContactActivity.nextBoundary(lastHeard: heard, now: now) == heard.addingTimeInterval(2 * 3600))
        let recent = now.addingTimeInterval(-5 * 3600)
        #expect(ContactActivity.nextBoundary(lastHeard: recent, now: now) == recent.addingTimeInterval(24 * 3600))
        let days = now.addingTimeInterval(-(3 * 24 + 1) * 3600)
        #expect(ContactActivity.nextBoundary(lastHeard: days, now: now) == days.addingTimeInterval(4 * 24 * 3600))
        let sixDays = now.addingTimeInterval(-6 * 24 * 3600)
        #expect(ContactActivity.nextBoundary(lastHeard: sixDays, now: now) == sixDays.addingTimeInterval(7 * 24 * 3600))
        #expect(ContactActivity.nextBoundary(lastHeard: now.addingTimeInterval(-8 * 24 * 3600), now: now) == nil)
        #expect(ContactActivity.nextBoundary(lastHeard: nil, now: now) == nil)
        // At the boundary itself, the following one is next.
        let atTwoHours = now.addingTimeInterval(-2 * 3600)
        #expect(ContactActivity.nextBoundary(lastHeard: atTwoHours, now: now) == atTwoHours.addingTimeInterval(24 * 3600))
    }
}

@Suite("Contact evidence, paths and routes")
struct ContactEvidenceTests {
    private let peer = Fixture.destination(7)
    private let base = Date(timeIntervalSince1970: 1_800_000_000)

    /// A received message.
    private func inbound(
        received: Date?, sent: Date? = nil, signature: SignatureState? = .valid, route: DeliveryRoute? = .opportunistic
    ) -> StoredMessage {
        StoredMessage(
            peer: peer, direction: .inbound, text: "Hi", date: sent ?? received ?? base, senderDate: sent,
            signature: signature, messageHash: Fixture.hash(1), receivedAt: received, route: route
        )
    }

    @Test("Only validly signed received messages count, relayed ones at their send time")
    func inboundEvidence() {
        let direct = inbound(received: base)
        #expect(ContactEvidence.lastInbound(in: [direct]) == base)
        #expect(ContactEvidence.lastInbound(in: [inbound(received: base.addingTimeInterval(60), signature: .invalid)]) == nil)
        #expect(ContactEvidence.lastInbound(in: [inbound(received: base, signature: .unknownSender)]) == nil)
        let outgoing = StoredMessage(peer: peer, direction: .outbound, text: "Out", date: base.addingTimeInterval(500), delivery: .delivered(at: base))
        #expect(ContactEvidence.lastInbound(in: [direct, outgoing]) == base)
        // A relay download hours later does not make the sender active at download time.
        let relayed = inbound(received: base.addingTimeInterval(7200), sent: base.addingTimeInterval(60), route: .propagated)
        #expect(ContactEvidence.lastInbound(in: [direct, relayed]) == base.addingTimeInterval(60))
        // The newest eligible observation wins, whatever the order.
        let newer = inbound(received: base.addingTimeInterval(900))
        #expect(ContactEvidence.lastInbound(in: [newer, direct]) == base.addingTimeInterval(900))
        #expect(ContactEvidence.lastHeard(announce: base.addingTimeInterval(1000), inbound: base) == base.addingTimeInterval(1000))
        #expect(ContactEvidence.lastHeard(announce: nil, inbound: base) == base)
        #expect(ContactEvidence.lastHeard(announce: nil, inbound: nil) == nil)
    }

    @Test("Delivery path rows for a known path, a cache miss with and without a relay, and an unknown lookup")
    func deliveryPath() {
        let known = DeliveryPathPresentation(lookup: .known(hops: 2), relayAvailable: false)
        #expect(known.title == "Direct path known")
        #expect(known.detail == "2 hops")
        #expect(DeliveryPathPresentation(lookup: .known(hops: 0), relayAvailable: true).detail == "0 hops")
        #expect(DeliveryPathPresentation(lookup: .known(hops: nil), relayAvailable: true).detail == nil)
        let relay = DeliveryPathPresentation(lookup: .noPath, relayAvailable: true)
        #expect(relay.title == "No known path")
        #expect(relay.detail == "If direct delivery fails, a relay may be used.")
        #expect(DeliveryPathPresentation(lookup: .noPath, relayAvailable: false).detail
            == "No relay available. Sending can still look for a direct path.")
        #expect(DeliveryPathPresentation(lookup: .unavailable, relayAvailable: true).detail == "Unknown")
        #expect(DeliveryPathPresentation(lookup: nil, relayAvailable: true).detail == "Unknown")
    }

    @Test("An open direct link reads Direct link open, never No known path, with the hops when known")
    func deliveryPathWithOpenLink() {
        // The reported case: Connected under the name while the path table has no current entry.
        for lookup: DeliveryPathLookup? in [.noPath, .unavailable, nil, .directLink(hops: nil)] {
            let row = DeliveryPathPresentation(lookup: lookup, relayAvailable: true, isLinkOpen: true)
            #expect(row.title == "Direct link open")
            #expect(row.detail == nil)
        }
        #expect(DeliveryPathPresentation(lookup: .directLink(hops: 2), relayAvailable: false, isLinkOpen: true).detail == "2 hops")
        #expect(DeliveryPathPresentation(lookup: .known(hops: 1), relayAvailable: false, isLinkOpen: true)
            == DeliveryPathPresentation(lookup: .directLink(hops: 1), relayAvailable: false, isLinkOpen: true))
        // A lookup that still names a link which closed since reads as no known path.
        let closed = DeliveryPathPresentation(lookup: .directLink(hops: 2), relayAvailable: true, isLinkOpen: false)
        #expect(closed.title == "No known path")
        #expect(closed.detail == DeliveryPathPresentation.relayFallback)
        #expect(DeliveryPathText.linkHops(0) == "0 hops")
        #expect(DeliveryPathText.linkHops(nil) == "Unknown")
    }

    @Test("Network activity rows read the exact time, the announce hops, and explicit unknowns")
    func networkText() {
        let at = date(2026, 12, 8, 6, 41)
        #expect(ContactNetworkText.lastHeard(nil) == "Not heard yet")
        #expect(ContactNetworkText.lastAnnounce(nil, hops: 3) == "None recorded")
        let announce = ContactNetworkText.lastAnnounce(at, hops: 1, calendar: romeCalendar(), locale: english)
        #expect(announce.hasPrefix("Dec 8, 2026"))
        #expect(announce.hasSuffix(" · 1 hop"))
        #expect(ContactNetworkText.lastAnnounce(at, hops: 0, calendar: romeCalendar(), locale: english).hasSuffix(" · 0 hops"))
    }

    @Test("The iPad contact pane reads the announce time, the path hops and the signature in short values")
    func compactValues() {
        let calendar = romeCalendar()
        let now = date(2026, 12, 11, 9, 41)
        #expect(ContactNetworkText.compactAnnounce(nil, now: now, calendar: calendar, locale: english) == "None recorded")
        let today = ContactNetworkText.compactAnnounce(date(2026, 12, 11, 9, 33), now: now, calendar: calendar, locale: english)
        #expect(today.hasPrefix("9:33"))
        #expect(ContactNetworkText.compactAnnounce(date(2026, 12, 10, 23, 50), now: now, calendar: calendar, locale: english) == "Yesterday")
        #expect(ContactNetworkText.compactAnnounce(date(2026, 12, 8, 6, 41), now: now, calendar: calendar, locale: english) == "Dec 8")
        #expect(ContactNetworkText.compactAnnounce(date(2025, 11, 29, 6, 41), now: now, calendar: calendar, locale: english) == "Nov 29, 2025")

        #expect(DeliveryPathPresentation(lookup: .known(hops: 2), relayAvailable: false).compactValue == "2 hops")
        #expect(DeliveryPathPresentation(lookup: .known(hops: nil), relayAvailable: false).compactValue == "Known")
        #expect(DeliveryPathPresentation(lookup: .noPath, relayAvailable: true).compactValue == "No known path")
        #expect(DeliveryPathPresentation(lookup: .directLink(hops: 1), relayAvailable: true).compactValue == "No known path")
        #expect(DeliveryPathPresentation(lookup: nil, relayAvailable: true).compactValue == "Unknown")
        #expect(DeliveryPathPresentation(lookup: .directLink(hops: 1), relayAvailable: true, isLinkOpen: true).compactValue == "1 hop")
        #expect(DeliveryPathPresentation(lookup: .noPath, relayAvailable: true, isLinkOpen: true).compactValue == "Direct link")

        #expect(LatestSignatureStatus.valid.compactText == "Verified")
        #expect(LatestSignatureStatus.invalid.compactText == "Invalid")
        #expect(LatestSignatureStatus.noReceivedMessages.compactText == "None received")
    }

    @Test("Message info keeps the recorded route of each of our messages")
    func outboundRoute() {
        func message(_ state: DeliveryState, route: DeliveryRoute?) -> StoredMessage {
            var message = StoredMessage(peer: peer, direction: .outbound, text: "Out", date: base, delivery: state)
            message.route = route
            return message
        }
        #expect(OutboundRouteText.text(for: message(.delivered(at: base), route: .direct)) == "Direct link")
        #expect(OutboundRouteText.text(for: message(.delivered(at: base), route: .opportunistic)) == "Direct")
        #expect(OutboundRouteText.text(for: message(.sent(at: base), route: .opportunistic)) == "Direct")
        #expect(OutboundRouteText.text(for: message(.storedForDelivery(at: base), route: nil)) == "Offline delivery")
        #expect(OutboundRouteText.text(for: message(.delivered(at: base), route: .propagated)) == "Offline delivery")
        #expect(OutboundRouteText.text(for: message(.waitingForPath, route: nil)) == "Pending")
        #expect(OutboundRouteText.text(for: message(.waitingForPath, route: .opportunistic)) == "Pending")
        #expect(OutboundRouteText.text(for: message(.delivered(at: base), route: nil)) == "Not recorded")
        #expect(OutboundRouteText.text(for: message(.failed(reason: "x"), route: nil)) == "Not recorded")
        // Held for one way (design/radio-send, Message info).
        #expect(OutboundRouteText.text(for: message(.queued, route: nil), attempt: .waitingForServer) == "Waiting for server")
        #expect(OutboundRouteText.text(for: message(.queued, route: nil), attempt: .waitingForAirtime(until: nil)) == "Radio")
        #expect(OutboundRouteText.text(
            for: message(.queued, route: nil), attempt: .waitingForAirtime(until: nil), radioName: "RNode 4A2F"
        ) == "Radio · RNode 4A2F")
        #expect(OutboundRouteText.text(for: message(.delivered(at: base), route: .direct), attempt: .waitingForServer) == "Direct link")
        #expect(OutboundMessageInfo(message: message(.delivered(at: base), route: .direct), now: base).route == "Direct link")
    }
}

@MainActor
@Suite("Contact reachability in the app model")
struct ContactReachabilityModelTests {
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let alice = Fixture.destination(1)
    private let bob = Fixture.destination(2)

    /// A model over a fresh store and a recording mock engine.
    private func makeModel() throws -> (MessengerModel, MockMessengerEngine, MessengerStore, TemporaryDirectory) {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        var settings = store.settings
        settings.displayName = "Tester"
        settings.endpoint = NodeEndpoint(host: "192.0.2.10", port: 4242)
        store.updateSettings(settings)
        let engine = MockMessengerEngine(ownDestination: Fixture.destination(0x99))
        let model = MessengerModel(engine: engine, store: store, now: { Self.now })
        return (model, engine, store, directory)
    }

    @Test("Link events open and close the badge once; a disconnection clears every link")
    func linkEvents() async throws {
        let (model, engine, _, _) = try makeModel()
        await model.launch()
        model.handle(.connection(.connected))
        engine.setDirectLink(alice, isOpen: true)
        await expectEventually { model.isDirectLinkOpen(alice) }
        #expect(!model.isDirectLinkOpen(bob))
        #expect(model.activity(of: alice, now: Self.now) == .connected)
        engine.setDirectLink(bob, isOpen: true)
        engine.setDirectLink(alice, isOpen: false)
        await expectEventually { model.openDirectLinks == [bob] }
        model.handle(.connection(.waitingToReconnect(retryAt: Self.now.addingTimeInterval(30), reason: "Reset")))
        #expect(model.openDirectLinks.isEmpty)
    }

    @Test("Foreground reconciliation takes the engine's links, and a missed close is corrected")
    func reconciliation() async throws {
        let (model, engine, _, _) = try makeModel()
        await model.launch()
        model.handle(.connection(.connected))
        // An open reported earlier whose close was missed (for example while suspended).
        model.handle(.directLink(destination: alice, isOpen: true))
        engine.setDirectLink(bob, isOpen: true)
        await model.reconcileReachability()
        #expect(model.openDirectLinks == [bob])
        #expect(model.reachabilityRefreshedAt == Self.now)
        // A stopped engine has no links, and the state is never persisted.
        await model.disconnect()
        #expect(model.openDirectLinks.isEmpty)
        await model.reconcileReachability()
        #expect(model.openDirectLinks.isEmpty)
    }

    @Test("A relaunch starts without links")
    func notPersisted() async throws {
        let (model, _, store, directory) = try makeModel()
        await model.launch()
        model.handle(.directLink(destination: alice, isOpen: true))
        model.handle(.peer(Fixture.announce(alice, name: "Alice", heardAt: Self.now)))
        model.saveNow()
        let reopened = try MessengerStore(directory: directory.url)
        let second = MessengerModel(engine: MockMessengerEngine(ownDestination: Fixture.destination(0x99)), store: reopened, now: { Self.now })
        #expect(second.openDirectLinks.isEmpty)
        #expect(second.activity(of: alice, now: Self.now) == .active)
        _ = store
    }

    @Test("Last heard combines announces and valid received messages, not outgoing ones")
    func lastHeardProjection() async throws {
        let (model, _, _, _) = try makeModel()
        await model.launch()
        #expect(model.activity(of: alice, now: Self.now) == .notHeard)
        model.handle(.peer(Fixture.announce(alice, name: "Alice", heardAt: Self.now.addingTimeInterval(-3 * 86400))))
        #expect(model.activity(of: alice, now: Self.now) == .daysAgo(3))
        // An outgoing message does not refresh activity.
        _ = await model.send("Hello", to: alice)
        #expect(model.activity(of: alice, now: Self.now) == .daysAgo(3))
        // An invalid signature does not either.
        model.handle(.received(Fixture.inbound(Fixture.hash(1), from: alice, at: Self.now.addingTimeInterval(-60), signature: .invalid)))
        #expect(model.activity(of: alice, now: Self.now) == .daysAgo(3))
        // A valid one does, and the last announce stays separate.
        model.handle(.received(Fixture.inbound(Fixture.hash(2), from: alice, at: Self.now.addingTimeInterval(-3 * 3600))))
        #expect(model.activity(of: alice, now: Self.now) == .heardRecently)
        #expect(model.lastHeard(alice) == Self.now.addingTimeInterval(-3 * 3600))
        #expect(model.peer(alice).lastHeard == Self.now.addingTimeInterval(-3 * 86400))
        // A later verdict that makes a message valid counts it.
        model.handle(.received(Fixture.inbound(Fixture.hash(3), from: alice, at: Self.now.addingTimeInterval(-600), signature: .unknownSender)))
        #expect(model.activity(of: alice, now: Self.now) == .heardRecently)
        model.handle(.signatureUpdated(messageHash: Fixture.hash(3), signature: .valid))
        #expect(model.activity(of: alice, now: Self.now) == .active)
    }

    @Test("Routes are recorded per message and survive later link changes")
    func recordedRoutes() async throws {
        let (model, _, _, _) = try makeModel()
        await model.launch()
        model.handle(.peer(Fixture.announce(alice, name: "Alice", heardAt: Self.now)))
        _ = await model.send("First", to: alice)
        _ = await model.send("Second", to: alice)
        let ids = model.messages(with: alice).map(\.id)
        model.handle(.outboundRoute(id: ids[0], route: .opportunistic))
        model.handle(.outbound(id: ids[0], status: .sent(at: Self.now)))
        model.handle(.outbound(id: ids[0], status: .delivered(at: Self.now)))
        model.handle(.outbound(id: ids[1], status: .storedForDelivery(at: Self.now, node: Fixture.destination(9))))
        // A later link or a late report does not rewrite either message.
        model.handle(.directLink(destination: alice, isOpen: true))
        model.handle(.outboundRoute(id: ids[0], route: .direct))
        model.handle(.outboundRoute(id: ids[1], route: .direct))
        let messages = model.messages(with: alice)
        #expect(OutboundRouteText.text(for: messages[0]) == "Direct")
        #expect(OutboundRouteText.text(for: messages[1]) == "Offline delivery")
    }

    @Test("The path evidence changes with every announce heard, so the details re-read the path")
    func pathEvidence() async throws {
        let (model, _, _, _) = try makeModel()
        await model.launch()
        let server = model.settings.servers.primary.id
        #expect(model.lastPathEvidence(alice) == nil)

        let heard = Self.now.addingTimeInterval(-60)
        model.handle(.peer(Fixture.announce(alice, name: "Alice", heardAt: heard)))
        #expect(model.lastPathEvidence(alice) == heard)

        // A repeated announce heard through a server, even with no new peer record.
        let again = Self.now
        model.handle(.heard(destination: alice, server: server, at: again))
        #expect(model.lastPathEvidence(alice) == again)
        #expect(model.lastPathEvidence(bob) == nil)
    }

    @Test("Delivery path reads the engine's table, and is unknown while the engine is stopped")
    func deliveryPathLookup() async throws {
        let (model, engine, _, _) = try makeModel()
        #expect(await model.deliveryPath(to: alice) == .unavailable)
        await model.launch()
        engine.setPath(.known(hops: 0), for: alice)
        #expect(await model.deliveryPath(to: alice) == .known(hops: 0))
        #expect(await model.deliveryPath(to: bob) == .noPath)
        // An open direct link is reported over the path table, with or without a cached path.
        engine.setDirectLink(bob, isOpen: true)
        #expect(await model.deliveryPath(to: bob) == .directLink(hops: nil))
        engine.setDirectLink(alice, isOpen: true)
        #expect(await model.deliveryPath(to: alice) == .directLink(hops: 0))
        #expect(await model.deliveryPathReport(to: bob).linkHops == .some(nil))
        engine.setDirectLink(alice, isOpen: false)
        engine.setDirectLink(bob, isOpen: false)
        #expect(await model.deliveryPathReport(to: bob).linkHops == nil)
        // Reading a path sends nothing.
        #expect(engine.calls.allSatisfy {
            switch $0 {
            case .start, .setProfilePhotoMarker, .setPersonalStatusMarker, .setBlockedDestinations: true
            default: false
            }
        })
    }
}
