// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if DEBUG
import Foundation
import MessengerCore
import SwiftUI

/// The states of the active peer boards that `--screen` opens with the mock engine: Nina Vale is
/// new, Maya Chen a contact, Kai Brooks blocked, and the fourth person has no name.
enum ActivePeerScreenshot: String, CaseIterable {
    /// A server's details with the four people (`mvp-apServer`, `peer-server`).
    case server = "peers-server"
    /// The same details scrolled to the people, for the largest text (`mvp-apLargeList`).
    case list = "peers-list"
    /// Connection with the same people (`mvp-apConnection`).
    case connection = "peers-connection"
    /// The choice for a new person (`mvp-apNew`, `peer-new`).
    case new = "peers-new"
    /// The choice for a new person scrolled to the actions (`mvp-apLargeActions`).
    case actions = "peers-actions"
    /// The choice for a contact (`mvp-apSaved`, `peer-saved`).
    case saved = "peers-saved"
    /// The choice for a blocked person (`mvp-apBlocked`, `peer-blocked`).
    case blocked = "peers-blocked"
    /// The choice for a person without a name (`mvp-apUnnamed`, `peer-unnamed`).
    case unnamed = "peers-unnamed"
    /// Review contact with the announced name (`mvp-apReview`).
    case review = "peers-review"
    /// Review contact without one (`mvp-apName`, `peer-review`).
    case name = "peers-name"
    /// Contact saved (`mvp-apAdded`, `peer-added`).
    case added = "peers-added"
    /// The Unblock confirmation (`mvp-apUnblock`, `peer-unblock`).
    case unblock = "peers-unblock"
    /// The choice after every connection dropped (`mvp-apAway`, `peer-stale`).
    case offline = "peers-offline"

    /// The state asked at launch, until a list plays it.
    @MainActor static var requested: ActivePeerScreenshot?
    /// Where the server details start, for `list`.
    @MainActor static var listAnchor: UnitPoint?
    /// Where the choice starts, for `actions`.
    @MainActor static var choiceAnchor: UnitPoint?

    /// Remembers the state asked at launch; nil for none.
    @MainActor
    static func request(_ screenshot: ActivePeerScreenshot?) {
        requested = screenshot
        listAnchor = screenshot == .list ? UnitPoint(x: 0.5, y: 0.45) : nil
        choiceAnchor = screenshot == .actions ? .bottom : nil
    }

    /// The state named by a `--screen` value, if any.
    init?(screen: String?) {
        guard let screen, let value = Self(rawValue: screen) else { return nil }
        self = value
    }

    /// Whether the state is on a server's details rather than on Connection.
    var isServer: Bool { self != .connection }

    /// The person whose choice opens; nil for the lists.
    private var destination: Data? {
        let people = DemoNetwork.boardPeers.map(\.destination)
        switch self {
        case .server, .list, .connection: return nil
        case .new, .actions, .review, .added, .offline: return people[0]
        case .saved: return people[1]
        case .blocked, .unblock: return people[2]
        case .unnamed, .name: return people[3]
        }
    }

    /// The state of that person once `prepare(_:)` ran.
    private var expectedState: ActivePeerState {
        switch self {
        case .saved: .saved
        case .blocked, .unblock: .blocked
        default: .new
        }
    }

    /// Saves Maya and blocks Kai.
    @MainActor
    static func prepare(_ model: MessengerModel) async {
        let people = DemoNetwork.boardPeers
        ContactsModel.shared(for: model).save(people[1].destination, alias: people[1].name)
        await model.block(people[2].destination)
    }

    /// Opens the state on the list that shows it, once its person was heard.
    @MainActor
    func play(_ peers: ActivePeerActionsModel, isServer: Bool) async {
        guard let destination, isServer == self.isServer else { return }
        Self.requested = nil
        let model = peers.contacts.messenger
        var row: ActivePeerRow?
        for _ in 0..<40 where row == nil {
            try? await Task.sleep(for: .milliseconds(250))
            let servers = ServersModel(model: model)
            row = peers.contacts.activePeerRows(servers.activePeers(now: Date())) { servers.lastHeard($0) }
                .first { $0.destination == destination && $0.state == expectedState }
        }
        try? await Task.sleep(for: .seconds(1))
        guard let row else { return }
        peers.open(row)
        try? await Task.sleep(for: .milliseconds(700))
        switch self {
        case .review, .name:
            peers.perform(.addContact)
        case .added:
            peers.perform(.addContact)
            try? await Task.sleep(for: .milliseconds(700))
            peers.saveContact()
        case .unblock:
            peers.perform(.unblock)
        case .offline:
            await model.disconnect()
        case .server, .list, .connection, .new, .actions, .saved, .blocked, .unnamed:
            break
        }
    }
}
#endif
