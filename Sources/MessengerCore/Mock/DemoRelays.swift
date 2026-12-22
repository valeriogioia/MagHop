// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

// The scripted demo network exists in debug builds only (screenshots, previews and tests);
// release builds compile it out, so they carry neither the mock engine nor its sample data.
#if DEBUG
import Foundation
import RNSKit

/// The relays of the relay-choice scenarios (`mvp-offline-relay-*` and related boards): North
/// Ridge, Home Relay, West Hill, an unnamed relay and the MagHop inbox, with this device's
/// observations of them.
extension DemoNetwork {
    /// A relay of the demo network as its announce describes it.
    public struct DemoRelay: Sendable {
        /// The `lxmf.propagation` destination hash.
        public let destination: Data
        /// The announced name, or nil for an unnamed relay.
        public let name: String?
        /// Hops to the relay.
        public let hops: Int
        /// The announced stamp cost.
        public let stampCost: Double
        /// The announced message limit, in kilobytes.
        public let transferLimit: Int64
        /// How long ago it was heard.
        public let heardSecondsAgo: TimeInterval

        /// The selection an engine reports for this relay.
        public var selection: RelaySelection {
            RelaySelection(destination: destination, name: name, hops: hops, transferLimit: transferLimit, syncLimit: 10_240)
        }

        /// The announcement of the relay, heard `heardSecondsAgo` before `now`.
        func announcement(now: Date) -> PropagationNodeAnnouncement {
            PropagationNodeAnnouncement(
                destination: destination, name: name, heardAt: now.addingTimeInterval(-heardSecondsAgo), hops: hops,
                stampCost: stampCost, isEnabled: true, rawPacket: Data(), transferLimit: transferLimit
            )
        }
    }

    /// The MagHop inbox, which Automatic prefers.
    public static let magHopInbox = DemoRelay(
        destination: MagHopInbox.destination, name: MagHopInbox.name, hops: 2, stampCost: 16, transferLimit: 256, heardSecondsAgo: 20
    )

    /// Home Relay, the relay the owner chooses in the scenarios with a specific relay.
    public static let homeRelay = DemoRelay(
        destination: Data(hex: "9a0c3651568d14ea3b6fd26b973eee71")!, name: "Home Relay", hops: 1, stampCost: 8,
        transferLimit: 256, heardSecondsAgo: 60
    )

    /// The heard relays: North Ridge (the automatic choice without the MagHop inbox), Home
    /// Relay, West Hill, an unnamed relay heard yesterday, and the MagHop inbox.
    public static let relayDirectory: [DemoRelay] = [
        DemoRelay(
            destination: northRidge.destination, name: northRidge.name, hops: 2, stampCost: 16, transferLimit: 256,
            heardSecondsAgo: 180
        ),
        homeRelay,
        DemoRelay(
            destination: Data(hex: "45d89c6563f6496180db421cc900ebb2")!, name: "West Hill", hops: 4, stampCost: 24,
            transferLimit: 128, heardSecondsAgo: 28 * 60
        ),
        DemoRelay(
            destination: Data(hex: "74ef32ab12dd4ecda985ed2af1926206")!, name: nil, hops: 6, stampCost: 12,
            transferLimit: 256, heardSecondsAgo: 26 * 3600
        ),
        magHopInbox,
    ]

    /// An address that no relay announced, for the Not heard yet board.
    public static let unheardRelay = Data(hex: "d78e4f2dc5f2d594772d232749af21a5")!

    /// Puts the heard relays and the owner's choice of a relay scenario in a fresh store.
    ///
    /// - Parameters:
    ///   - store: The mock store.
    ///   - scenario: The scenario.
    ///   - identity: The identity's `lxmf.delivery` destination hash.
    ///   - now: The launch time.
    public static func seedRelays(_ store: MessengerStore, for scenario: DemoScenario, identity: Data, now: Date) {
        guard scenario.isRelayChoiceScenario, scenario != .offRelaysNone else { return }
        for relay in relayDirectory where scenario != .offRelaysFallback || relay.destination != magHopInbox.destination {
            store.recordRelay(relay.announcement(now: now))
        }
        let north = northRidge.destination
        let west = relayDirectory[2].destination
        var record = RelayChoiceRecord(identity: identity)
        let quiet = scenario == .offRelayQuiet
        for activity in [
            RelayActivity(node: west, kind: .depositRefused, at: now.addingTimeInterval(-29 * 60)),
            RelayActivity(node: north, kind: .depositAccepted, at: now.addingTimeInterval(-9 * 60)),
            RelayActivity(node: north, kind: .checkSucceeded, at: now.addingTimeInterval(-3 * 60)),
            RelayActivity(node: magHopInbox.destination, kind: .checkSucceeded, at: now.addingTimeInterval(-2 * 60)),
            RelayActivity(node: homeRelay.destination, kind: .depositAccepted, at: now.addingTimeInterval(-5 * 60)),
            RelayActivity(node: homeRelay.destination, kind: .checkSucceeded, at: now.addingTimeInterval(quiet ? -44 * 60 : -60)),
        ] {
            record.record(activity)
        }
        switch scenario {
        case .offRelaysOff:
            record.isOff = true
        case .offRelaysAny:
            record.prefersMagHopInboxes = false
        case .offRelaySpecific:
            record.specific = homeRelay.destination
            record.previous = PreviousRelayCollection(destination: north, until: now.addingTimeInterval(PreviousRelayCollection.duration))
        case .offRelayQuiet:
            record.specific = homeRelay.destination
        case .offRelayPending:
            record.specific = unheardRelay
        default:
            break
        }
        store.updateRelayChoice(record)
    }
}

extension DemoScenario {
    /// Whether the scenario shows the relay choice (`off-relays…`, `off-relay-…`).
    public var isRelayChoiceScenario: Bool {
        switch self {
        case .offRelays, .offRelaysAny, .offRelaysFallback, .offRelaysOff, .offRelaysNone, .offRelaySpecific, .offRelayPending,
             .offRelayQuiet:
            return true
        default: return false
        }
    }

    /// The relay the demo network selects in Automatic: the MagHop inbox when the owner prefers
    /// it and the scenario's network has it, else the scenario's relay.
    func automaticRelay(prefersMagHopInboxes: Bool) -> RelaySelection? {
        guard isRelayChoiceScenario, prefersMagHopInboxes, self != .offRelaysFallback, self != .offRelaysNone else { return relay }
        return DemoNetwork.magHopInbox.selection
    }
}
#endif
