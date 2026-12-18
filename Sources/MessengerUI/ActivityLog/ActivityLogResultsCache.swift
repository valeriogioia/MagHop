// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore

/// Keeps the filtered events of the activity log screen until something they depend on
/// changes: the events, the filters, the saved contacts, peer names, the relay or the servers.
///
/// Scrolling past the top, revealing new events, Show earlier and opening sheets redraw the
/// screen without filtering up to 5,000 events again.
@MainActor
final class ActivityLogResultsCache {
    /// Everything the results depend on.
    private struct Key: Equatable {
        let revision: UInt64
        let filter: ActivityLogFilter
        let contacts: [SavedContact]
        let peerNames: Int
        let relay: RelaySelection?
        let servers: [ServerEntry]
    }

    /// The inputs of the stored results.
    private var key: Key?
    /// The stored results.
    private var stored = ActivityLogResults.empty

    /// The results for the log's current events and filters, filtered again only when an
    /// input changed.
    ///
    /// - Parameters:
    ///   - log: The activity log.
    ///   - model: The app model, for peer names, the relay and the servers.
    ///   - contacts: The saved contacts of the current identity.
    ///   - context: How ids resolve to names, built from the same models.
    func results(log: ActivityLog, model: MessengerModel, contacts: ContactsModel, context: ActivityContext) -> ActivityLogResults {
        var names = Hasher()
        for peer in model.peers {
            names.combine(peer.destination)
            names.combine(peer.displayName)
        }
        let current = Key(
            revision: log.revision,
            filter: log.filter,
            contacts: contacts.contacts,
            peerNames: names.finalize(),
            relay: model.relay,
            servers: model.settings.servers.servers
        )
        if current != key {
            stored = ActivityLogResults(events: log.events, filter: log.filter, context: context)
            key = current
        }
        return stored
    }
}
