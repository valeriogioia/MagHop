// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

// The scripted demo network exists in debug builds only (screenshots, previews and tests);
// release builds compile it out, so they carry neither the mock engine nor its sample data.
#if DEBUG
import Foundation
import RNSKit

/// The delivery path stories of the demo network (RM-082), for the `--screen path-…`
/// screenshots: Alice's current path, her open link, the outcome of Find a new path, and three
/// recorded deliveries. Nothing here touches the network.
public enum DemoPathStory: String, CaseIterable, Sendable {
    /// Contact details with Direct path known · 3 hops (`dpContact`).
    case contact = "path-contact"
    /// Three hops through the server and a named next hop, with an open link (`dpRoute`).
    case route = "path-route"
    /// The relay that accepted the 09:32 message, read only (`dpRelayDetail`).
    case relayDetail = "path-relay-detail"
    /// The route at accessibility text sizes (`dpLarge`).
    case large = "path-large"
    /// Zero hops on the local network, without a server (`dpLocal`).
    case local = "path-local"
    /// One hop: the contact is the next hop (`dpOne`).
    case one = "path-one"
    /// Two hops through an unnamed next hop (`dpTwo`).
    case two = "path-two"
    /// Seven hops; the server proved it is the next hop (`dpMany`).
    case many = "path-many"
    /// No known path and no relay (`dpNone`).
    case none = "path-none"
    /// Find a new path waiting for the network (`dpLooking`).
    case looking = "path-looking"
    /// Find a new path answered with two hops (`dpFound`).
    case found = "path-found"
    /// Find a new path timed out without a path (`dpMiss`).
    case miss = "path-miss"
    /// Find a new path timed out; the cached path is still valid (`dpRetained`).
    case retained = "path-retained"
    /// The cached path expired five minutes ago (`dpExpired`).
    case expired = "path-expired"
    /// No known path, with a relay available (`dpRelay`).
    case relay = "path-relay"
    /// No connected server (`dpOffline`).
    case offline = "path-offline"
    /// Alice blocked while the screen is open (`dpBlocked`).
    case blocked = "path-blocked"

    /// The contact of the stories: Alice of the demo network.
    public static var alice: Data { DemoNetwork.peers[0].destination }
    /// The next hop of the stories, `a3f9…12c0`.
    public static let nextHop = Data(hex: "a3f9e27b5d4c8a01f6b3d2e9c47a12c0")!

    /// The story named by a `--screen` value, if any.
    public init?(screen: String?) {
        guard let screen, let story = DemoPathStory(rawValue: screen) else { return nil }
        self = story
    }

    /// Whether the story stays on contact details.
    public var staysOnContact: Bool {
        self == .contact
    }

    /// Whether the story records three deliveries to Alice.
    public var hasHistory: Bool {
        switch self {
        case .none, .looking, .found, .miss, .retained: return false
        default: return true
        }
    }

    /// Whether the story runs Find a new path once the network is up.
    public var looksUpPath: Bool {
        switch self {
        case .looking, .found, .miss, .retained: return true
        default: return false
        }
    }

    /// How long Find a new path waits for an answer in the story.
    public var answerTimeout: TimeInterval {
        switch self {
        case .miss, .retained: return 3
        case .looking: return 120
        default: return DeliveryPathFinder.defaultAnswerTimeout
        }
    }

    /// Records three deliveries to Alice, newest first 2, 3 and 9 minutes before `now`: Direct,
    /// Direct link, and Stored on relay at North Ridge. Does nothing when they are there.
    public static func seedDeliveries(_ store: MessengerStore, now: Date) {
        let alice = Self.alice
        guard !store.messages(with: alice).contains(where: { $0.text == "Path demo: direct" }) else { return }
        let rows: [(text: String, minutesAgo: Double, route: DeliveryRoute)] = [
            ("Path demo: relay", 9, .propagated),
            ("Path demo: link", 3, .direct),
            ("Path demo: direct", 2, .opportunistic),
        ]
        for row in rows {
            let id = UUID()
            let at = now.addingTimeInterval(-row.minutesAgo * 60)
            store.addOutbound(id: id, to: alice, text: row.text, at: at)
            if row.route == .propagated {
                store.updateOutbound(id: id, status: .storedForDelivery(at: at, node: DemoNetwork.northRidge.destination))
            } else {
                store.recordOutboundRoute(id: id, route: row.route)
                store.recordAttempt(id: id, at: at)
                // Delivered, so the app never hands it to the engine again at launch.
                store.updateOutbound(id: id, status: .delivered(at: at.addingTimeInterval(5)))
            }
        }
    }

    /// Sets Alice's path, link, and lookup answer on the mock engine, then reports Alice heard
    /// so that open screens read the path again.
    ///
    /// - Parameters:
    ///   - engine: The demo engine, already started.
    ///   - server: The server the path was heard through.
    public func configure(_ engine: MockMessengerEngine, server: ServerEndpoint?) {
        let alice = Self.alice
        let now = Date()
        let learned = now.addingTimeInterval(-240)
        let expires = learned.addingTimeInterval(PathTable.defaultPathTimeout)
        func known(_ hops: Int, server: ServerEndpoint?, nextHop: Data? = nil, name: String? = nil, merged: Bool = false) -> DeliveryPathState {
            .known(KnownDeliveryPath(
                hops: hops, server: server, nextHop: nextHop, nextHopName: name, serverIsNextHop: merged,
                timestamp: learned, timestampKind: .learned, expires: expires
            ))
        }
        let route = known(3, server: server, nextHop: Self.nextHop, name: "Hilltop")
        var roundTrip: TimeInterval?
        let state: DeliveryPathState
        switch self {
        case .contact, .route, .relayDetail, .large, .blocked:
            state = route
            roundTrip = 0.24
            engine.setDirectLink(alice, isOpen: true)
        case .retained:
            state = route
        case .local:
            state = known(0, server: nil)
        case .one:
            state = known(1, server: server)
        case .two:
            state = known(2, server: server, nextHop: Self.nextHop)
        case .many:
            state = known(7, server: server, nextHop: Self.nextHop, merged: true)
        case .none, .looking, .found, .miss, .relay:
            state = .noPath
        case .expired:
            state = .expired(at: now.addingTimeInterval(-300), server: server)
        case .offline:
            state = .notConnected
        }
        engine.setPathReport(DeliveryPathReport(path: state, linkRoundTrip: roundTrip), for: alice)
        switch self {
        case .found:
            let answer = KnownDeliveryPath(hops: 2, server: server, nextHop: Self.nextHop, timestamp: now, expires: expires)
            engine.setPathLookup(.answer(answer, after: 1.5), for: alice)
        default:
            engine.setPathLookup(.silent, for: alice)
        }
        switch self {
        case .none, .looking, .found, .miss, .retained:
            // The boards without a relay.
            engine.emit(.relay(nil))
        default:
            break
        }
        if let server {
            engine.emit(.heard(destination: alice, server: server.id, at: now))
        }
    }
}
#endif
