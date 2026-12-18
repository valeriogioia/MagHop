// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// How the activity log resolves the ids in events to names: saved contacts, relays and
/// servers. The app builds it from `ContactsModel` and `MessengerModel`; tests build it
/// directly.
public struct ActivityContext {
    /// Whether a full LXMF delivery destination is a saved contact of the current identity.
    public var isSaved: (Data) -> Bool
    /// The name to show for a peer, if any.
    public var peerName: (Data) -> String?
    /// The name to show for a relay, if any.
    public var relayName: (Data) -> String?
    /// The saved server of an event: its name and its address, if it is still saved.
    public var server: (ActivityEvent) -> (name: String, address: String)?

    /// Creates a context.
    public init(
        isSaved: @escaping (Data) -> Bool,
        peerName: @escaping (Data) -> String? = { _ in nil },
        relayName: @escaping (Data) -> String? = { _ in nil },
        server: @escaping (ActivityEvent) -> (name: String, address: String)? = { _ in nil }
    ) {
        self.isSaved = isSaved
        self.peerName = peerName
        self.relayName = relayName
        self.server = server
    }

    /// A context that knows no names and no contacts.
    public static var empty: ActivityContext {
        ActivityContext(isSaved: { _ in false })
    }
}

/// The filters of the activity log: one category, Problems only, Contacts only and a search.
/// All of them apply together.
public struct ActivityLogFilter: Equatable, Sendable {
    /// The one category shown; nil shows all categories.
    public var category: ActivityCategory?
    /// Shows only warnings and errors.
    public var problemsOnly = false
    /// Shows only events attributed to a saved contact.
    public var contactsOnly = false
    /// Case-insensitive text searched in lines, summaries, hosts, names and hashes.
    public var query = ""

    /// Creates the filters, all off.
    public init(category: ActivityCategory? = nil, problemsOnly: Bool = false, contactsOnly: Bool = false, query: String = "") {
        self.category = category
        self.problemsOnly = problemsOnly
        self.contactsOnly = contactsOnly
        self.query = query
    }

    /// Whether any filter hides events.
    public var isActive: Bool {
        category != nil || problemsOnly || contactsOnly || !trimmedQuery.isEmpty
    }

    /// Turns every filter off (Clear filters).
    public mutating func reset() {
        self = ActivityLogFilter()
    }

    /// The search without surrounding spaces.
    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Whether the event passes every filter.
    ///
    /// Contacts only needs the event's full destination to be a saved contact: a name, a path
    /// or an earlier chat is not enough, and server, relay and background events never match.
    public func matches(_ event: ActivityEvent, context: ActivityContext) -> Bool {
        if let category, event.category != category {
            return false
        }
        if problemsOnly, !event.severity.isProblem {
            return false
        }
        if contactsOnly {
            guard let destination = event.destination, destination.count == 16, context.isSaved(destination) else {
                return false
            }
        }
        let query = trimmedQuery
        guard !query.isEmpty else { return true }
        return Self.searchText(of: event, context: context).range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    /// Everything the search looks in, as one text.
    static func searchText(of event: ActivityEvent, context: ActivityContext) -> String {
        var parts = [event.line, ActivityPresentation.summary(of: event, context: context), event.category.title, event.severity.title]
        if let server = event.server {
            parts.append(server)
        }
        if let server = context.server(event) {
            parts.append(server.name)
            parts.append(server.address)
        }
        if let destination = event.destination {
            parts.append(destination.hex)
            parts.append(ActivityPresentation.shortHash(destination.hex))
            if let name = context.peerName(destination) {
                parts.append(name)
            }
        }
        if let relay = event.relay {
            parts.append(relay.hex)
            parts.append(ActivityPresentation.shortHash(relay.hex))
            if let name = context.relayName(relay) {
                parts.append(name)
            }
        }
        for run in ActivityClassifier.hexRuns(in: event.line) {
            parts.append(ActivityPresentation.shortHash(String(run)))
        }
        return parts.joined(separator: "\n")
    }
}
