// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import Observation
import RNSKit

/// A key pressed in a list of active peers on Mac and iPad.
public enum ActivePeerKey: Sendable {
    /// The down arrow.
    case down
    /// The up arrow.
    case up
    /// Return.
    case confirm
    /// Escape.
    case escape
    /// Command-F.
    case find
}

/// What a key leads to. The screen carries it out.
public enum ActivePeerKeyResult: Equatable, Sendable {
    /// The key is not for the list: the system handles it.
    case ignored
    /// The key is used up and nothing changes, for example the down arrow on the last row.
    case handled
    /// Moves the focus.
    case focus(ActivePeerFocus)
    /// Opens the choice of a person (`ActivePeerActionsModel.open(_:)`).
    case open(ActivePeerRow)
    /// Opens New chat.
    case newChat(NewChatSearch)
    /// Takes the open choice one step back (`ActivePeerActionsModel.stepBack()`).
    case stepBack
}

/// The search of a list of active peers, in Connection or in a server's details. The screen owns
/// one per list, so the words survive its redraws, a new posture, an empty list, and a dropped
/// connection.
///
/// It only reads what the list shows: nothing is asked of the network, sent, or saved.
@MainActor
@Observable
public final class ActivePeerSearchModel {
    /// A count for VoiceOver. Each has its own number, so the same words are spoken again after
    /// another edit.
    public struct Announcement: Equatable, Sendable {
        /// Counts the announcements of this search.
        public let number: Int
        /// The words to speak, politely.
        public let text: String
    }

    /// How long after the last edit the count is spoken.
    public static let announcementDelay = Duration.milliseconds(400)

    /// The words in the field, exactly as typed. Changing them is an edit.
    public var text = "" {
        didSet {
            guard text != oldValue else { return }
            query = PeerSearchQuery(text)
            announceSoon()
        }
    }
    /// Whether the field is being edited. The screen sets it with the focus of the field. It
    /// keeps the field on screen while the list is empty.
    public var isEditing = false
    /// The latest count to speak. Post it when it changes; live changes never set it.
    public private(set) var announcement: Announcement?

    /// The words, prepared for comparing.
    private var query = PeerSearchQuery("")
    /// The count waiting for the end of the edits.
    @ObservationIgnored private var pending: Task<Void, Never>?

    /// The contacts and, through them, the app model.
    @ObservationIgnored public let contacts: ContactsModel
    /// The server of the list; nil for Connection, which lists the people of every connected one.
    @ObservationIgnored public let server: UUID?
    @ObservationIgnored private let servers: ServersModel
    @ObservationIgnored private let clock: any Clock<Duration>
    @ObservationIgnored private let now: () -> Date

    /// Creates the search of a list.
    ///
    /// - Parameters:
    ///   - contacts: The contacts of the app model.
    ///   - server: The server whose peers are listed; nil for all of them.
    ///   - clock: The clock of the announcement, replaceable in tests.
    ///   - now: The time a spoken count is taken at, replaceable in tests.
    public init(
        contacts: ContactsModel, server: UUID? = nil, clock: any Clock<Duration> = ContinuousClock(),
        now: @escaping () -> Date = Date.init
    ) {
        self.contacts = contacts
        self.server = server
        self.clock = clock
        self.now = now
        servers = ServersModel(model: contacts.messenger)
    }

    // MARK: - Reading

    /// What the section shows at `now`. Read it in the body of the screen, which follows the
    /// words, the people, the contacts, the blocks, and the connection.
    public func results(now: Date) -> ActivePeerResults {
        ActivePeerResults(
            rows: rows(now: now), query: query, connection: connection, isEditing: isEditing, isServer: server != nil
        )
    }

    /// Whether the servers of the list are connected.
    private var connection: ActivePeerConnection {
        guard let server else { return ActivePeerConnection(contacts.messenger.connectionPhase) }
        return ActivePeerConnection(servers.status(of: server))
    }

    /// Every row of the list, without the search; none while disconnected.
    private func rows(now: Date) -> [ActivePeerRow] {
        guard connection == .connected else { return [] }
        guard let server else {
            return contacts.activePeerRows(servers.activePeers(now: now)) { servers.lastHeard($0) }
        }
        return contacts.activePeerRows(servers.activePeers(on: server, now: now)) {
            contacts.messenger.lastHeard($0, onAnyOf: [server])
        }
    }

    // MARK: - Editing

    /// Clear search: takes the words away. The field keeps the focus.
    public func clear() {
        text = ""
    }

    /// Done: ends editing and keeps the words.
    public func endEditing() {
        isEditing = false
    }

    /// Drops a count that was not spoken yet, when the screen goes away.
    public func cancelAnnouncement() {
        pending?.cancel()
        pending = nil
    }

    /// Speaks the count once, `announcementDelay` after the last edit.
    private func announceSoon() {
        pending?.cancel()
        pending = Task { [weak self, clock] in
            try? await clock.sleep(for: Self.announcementDelay)
            guard !Task.isCancelled, let self else { return }
            pending = nil
            announcement = Announcement(
                number: (announcement?.number ?? 0) + 1, text: results(now: now()).spokenCount
            )
        }
    }

    // MARK: - Keyboard

    /// Answers a key on Mac and iPad.
    ///
    /// The arrows move by row without wrapping, and the up arrow on the first row returns to the
    /// field. Escape first takes an open choice back, then clears the words and keeps the field,
    /// then leaves the empty field for the title. After that it is no longer for the list.
    ///
    /// - Parameters:
    ///   - key: The key.
    ///   - focus: Where the focus is; nil when nothing of the list has it.
    ///   - isChoiceOpen: Whether the choice of a person is open.
    ///   - results: What the section shows.
    public func press(
        _ key: ActivePeerKey, focus: ActivePeerFocus?, isChoiceOpen: Bool = false, in results: ActivePeerResults
    ) -> ActivePeerKeyResult {
        if isChoiceOpen { return key == .escape ? .stepBack : .ignored }
        switch key {
        case .down: return down(from: focus, in: results)
        case .up: return up(from: focus, in: results)
        case .confirm: return confirm(focus, in: results)
        case .escape: return escape(from: focus)
        case .find: return results.showsField ? .focus(.field) : .ignored
        }
    }

    /// From the field to the first row, or to the offer without rows; from a row to the next.
    private func down(from focus: ActivePeerFocus?, in results: ActivePeerResults) -> ActivePeerKeyResult {
        switch focus {
        case .field:
            if let first = results.matches.first { return .focus(.row(first.id)) }
            return results.offer == nil ? .handled : .focus(.offer)
        case .row(let destination):
            guard results.destinations.contains(destination) else { return moveToKept(focus, in: results) }
            let next = ActivePeerFocus.neighbor(of: destination, offset: 1, in: results.destinations)
            return next.map { .focus(.row($0)) } ?? .handled
        case .offer: return .handled
        case nil, .section, .screen: return .ignored
        }
    }

    /// From a row to the one above, and from the first row or the offer to the field.
    private func up(from focus: ActivePeerFocus?, in results: ActivePeerResults) -> ActivePeerKeyResult {
        switch focus {
        case .row(let destination):
            guard results.destinations.contains(destination) else { return moveToKept(focus, in: results) }
            let previous = ActivePeerFocus.neighbor(of: destination, offset: -1, in: results.destinations)
            return .focus(previous.map { .row($0) } ?? .field)
        case .offer: return .focus(.field)
        case nil, .field, .section, .screen: return .ignored
        }
    }

    /// Opens the row or the offer that has the focus, or the first match from the field.
    private func confirm(_ focus: ActivePeerFocus?, in results: ActivePeerResults) -> ActivePeerKeyResult {
        switch focus {
        case .row(let destination):
            guard let match = results.matches.first(where: { $0.id == destination }) else {
                return moveToKept(focus, in: results)
            }
            return .open(match.row)
        case .offer: return results.offer.map { .newChat($0) } ?? moveToKept(focus, in: results)
        case .field:
            guard !results.query.isBlank, let first = results.matches.first else { return .handled }
            return .open(first.row)
        case nil, .section, .screen: return .ignored
        }
    }

    /// Clears the words, or leaves the empty search.
    private func escape(from focus: ActivePeerFocus?) -> ActivePeerKeyResult {
        if !text.isEmpty {
            clear()
            return .focus(.field)
        }
        switch focus {
        case .field, .row, .offer:
            endEditing()
            return .focus(.screen)
        case nil, .section, .screen: return .ignored
        }
    }

    /// Moves the focus off something that left the list.
    private func moveToKept(_ focus: ActivePeerFocus?, in results: ActivePeerResults) -> ActivePeerKeyResult {
        results.focus(keeping: focus).map { .focus($0) } ?? .ignored
    }
}
