// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import Observation
import RNSKit

/// The saved contacts and the contact flows (Add contact, Find by name, New chat, Contact
/// details) on top of the app model: it reads peers and messages from `MessengerModel` and keeps
/// the contacts in its own `ContactStore`. It has no UI dependency, so tests drive it directly.
@MainActor
@Observable
public final class ContactsModel {
    /// How a save went.
    public enum SaveOutcome: Equatable, Sendable {
        /// The contact was saved now.
        case saved(SavedContact)
        /// A contact with this address already existed; it is returned unchanged.
        case alreadySaved(SavedContact)
        /// The destination is malformed or is our own address; nothing was saved.
        case rejected
    }

    /// What a scanned QR code leads to.
    public enum ScanOutcome: Equatable, Sendable {
        /// A valid address of someone else, to review.
        case destination(Data)
        /// A valid address that is our own.
        case ownAddress
        /// A payload that is not a supported LXMF code.
        case unsupported
    }

    /// The saved contacts, by name.
    public private(set) var contacts: [SavedContact] = []
    /// Each saved destination's position in `contacts`, built on first use after a reload.
    @ObservationIgnored private var contactIndexCache: [Data: Int]?
    /// Counts the reloads of `contacts`, for the shown-name cache.
    @ObservationIgnored private var contactsRevision = 0
    /// How many known peers show each name (alias or announced name, trimmed), with the
    /// revisions of `messenger.peers` and `contacts` it was counted from.
    @ObservationIgnored private var shownNameCache: (peers: Int, contacts: Int, counts: [String: Int])?
    /// The last error of the contact file, shown to the user; nil when saving works.
    public private(set) var storageError: String?
    /// Destinations whose conversation was started from these flows in this run, including
    /// those without messages yet (see `startConversation(with:)`).
    public private(set) var startedConversations: Set<Data> = []

    /// The app model the peers and messages come from.
    @ObservationIgnored public let messenger: MessengerModel
    @ObservationIgnored private let store: ContactStore
    @ObservationIgnored private let now: () -> Date

    /// Creates the model.
    ///
    /// - Parameters:
    ///   - messenger: The app model, read for peers, messages, and our own address.
    ///   - store: The saved contacts.
    ///   - now: The clock, replaceable in tests.
    public init(messenger: MessengerModel, store: ContactStore, now: @escaping () -> Date = Date.init) {
        self.messenger = messenger
        self.store = store
        self.now = now
        reloadContacts()
    }

    /// The contacts model of an app model, created on first use with the default contact file
    /// of our identity. Every screen of the app shares this instance.
    public static func shared(for messenger: MessengerModel) -> ContactsModel {
        ContactsModelRegistry.model(for: messenger)
    }

    /// Forgets the shared contacts model of an app model whose identity was deleted.
    static func discardShared(for messenger: MessengerModel) {
        ContactsModelRegistry.forget(messenger)
        PeerNameKeys.forgetAll()
    }

    // MARK: - Contacts

    /// The saved contact of a destination, if any.
    public func contact(_ destination: Data) -> SavedContact? {
        let list = contacts
        let index: [Data: Int]
        if let cached = contactIndexCache {
            index = cached
        } else {
            var built: [Data: Int] = [:]
            for (position, contact) in list.enumerated() where built[contact.destination] == nil {
                built[contact.destination] = position
            }
            contactIndexCache = built
            index = built
        }
        guard let position = index[destination], position < list.count, list[position].destination == destination else {
            return nil
        }
        return list[position]
    }

    /// How many known peers show `name`, or one that looks the same (`ActivePeerText.nameKey(_:)`):
    /// their alias when saved, else their announced name. Counted once per change of the peers or the contacts, so conversation
    /// titles can tell same-named peers apart without scanning every peer on each render.
    public func shownNameCount(_ name: String) -> Int {
        // Read both lists so a screen that asks is updated when either changes.
        let peers = messenger.peers
        _ = contacts
        let revisions = (peers: messenger.peersRevision, contacts: contactsRevision)
        if let cache = shownNameCache, cache.peers == revisions.peers, cache.contacts == revisions.contacts {
            return cache.counts[ActivePeerText.nameKey(name)] ?? 0
        }
        var counts: [String: Int] = [:]
        for peer in peers {
            var shown = peer
            if let alias = contact(peer.destination)?.alias {
                shown.displayName = alias
            }
            if let trimmed = shown.trimmedName {
                counts[ActivePeerText.nameKey(trimmed), default: 0] += 1
            }
        }
        shownNameCache = (revisions.peers, revisions.contacts, counts)
        return counts[ActivePeerText.nameKey(name)] ?? 0
    }

    /// Whether a destination is a saved contact.
    public func isSaved(_ destination: Data) -> Bool {
        contact(destination) != nil
    }

    /// The name from the latest announce of a destination, if any.
    public func announcedName(_ destination: Data) -> String? {
        messenger.knownPeer(destination)?.trimmedName
    }

    /// The name to show for a destination: the local alias, else the announced name.
    public func name(for destination: Data) -> String? {
        contact(destination)?.alias ?? announcedName(destination)
    }

    /// The name to show, or "Unnamed · " and the last four address digits.
    public func label(for destination: Data) -> String {
        name(for: destination) ?? ContactFormatting.unnamedLabel(destination)
    }

    /// Parses a typed or pasted address, rejecting our own.
    public func parseAddress(_ text: String) -> Result<Data, ContactAddressError> {
        ContactAddress.parse(text, ownDestination: messenger.ownDestination)
    }

    /// Decodes a scanned QR payload (see `ContactQRCode`), rejecting our own address.
    public func scan(_ payload: String) -> ScanOutcome {
        switch ContactQRCode.parse(payload) {
        case .destination(let destination):
            return destination == messenger.ownDestination ? .ownAddress : .destination(destination)
        case .unsupported:
            return .unsupported
        }
    }

    /// Saves a destination as a contact with an optional local name. A destination that is
    /// already saved keeps its record: the existing contact is returned.
    @discardableResult
    public func save(_ destination: Data, alias: String? = nil) -> SaveOutcome {
        guard destination.count == ContactAddress.byteCount, destination != messenger.ownDestination else {
            return .rejected
        }
        if let existing = store.contact(destination) {
            return .alreadySaved(existing)
        }
        let contact = store.insert(SavedContact(destination: destination, alias: alias, savedAt: now()))
        persist()
        reloadContacts()
        return .saved(contact)
    }

    /// Saves a destination like `save(_:alias:)`, and takes the new contact back when the file cannot
    /// be written, so that nothing looks saved that a relaunch would lose.
    ///
    /// - Returns: The outcome, or nil when the file could not be written (see `storageError`).
    func saveDurably(_ destination: Data, alias: String?) -> SaveOutcome? {
        let outcome = save(destination, alias: alias)
        guard case .saved = outcome, storageError != nil else { return outcome }
        store.takeBack(destination)
        reloadContacts()
        return nil
    }

    /// Changes the local name of a saved contact; a blank name falls back to the announced one.
    public func setAlias(_ alias: String?, for destination: Data) {
        store.setAlias(alias, for: destination)
        persist()
        reloadContacts()
    }

    /// What **Remove from Contacts** asks about a saved contact; nil when it is not saved.
    ///
    /// The address ending tells the contact from another one whose name looks the same.
    public func removalQuestion(for destination: Data) -> ContactRemovalQuestion? {
        guard isSaved(destination) else { return nil }
        let name = visibleName(destination)
        let key = name.map(ActivePeerText.nameKey)
        let isAmbiguous = key != nil && contacts.contains { other in
            other.destination != destination && visibleName(other.destination).map(ActivePeerText.nameKey) == key
        }
        return ContactRemovalQuestion(
            destination: destination, name: name, isAmbiguous: isAmbiguous, isBlocked: messenger.isBlocked(destination)
        )
    }

    /// Removes a saved contact of this identity. The conversation, its media and draft, and a block
    /// stay. What is shared only with contacts stops, and the engine forgets how it was reached.
    ///
    /// The file is written first: when that fails, the contact stays saved and nothing changes.
    ///
    /// - Returns: Whether the destination is not saved any more.
    @discardableResult
    public func remove(_ destination: Data) -> Bool {
        guard isSaved(destination) else { return true }
        do {
            try store.remove(destination)
        } catch {
            return false
        }
        storageError = nil
        reloadContacts()
        if let engine = messenger.engine as? any ContactRouteForgetting {
            Task { await engine.forgetRoutes(to: [destination]) }
        }
        return true
    }

    /// The name to show for a destination, or nil when there is none that can be seen.
    private func visibleName(_ destination: Data) -> String? {
        ActivePeerText.visibleName(name(for: destination))
    }

    // MARK: - Conversations

    /// Prepares the conversation with a destination and returns the destination to open.
    ///
    /// Conversations are keyed by destination, so an existing thread is reused. A destination
    /// without messages, for example an address entered before its first announce, opens an
    /// empty thread; it is remembered in `startedConversations` until a message makes it a
    /// regular conversation of `MessengerModel`.
    @discardableResult
    public func startConversation(with destination: Data) -> Data {
        if messenger.lastMessage(with: destination) == nil {
            startedConversations.insert(destination)
        }
        return destination
    }

    /// Forgets that the conversation with `destination` was started from these flows, so the
    /// Chats list no longer shows it as an empty thread (after Delete chat).
    func forgetStartedConversation(_ destination: Data) {
        if startedConversations.contains(destination) {
            startedConversations.remove(destination)
        }
    }

    /// The shared contacts model of an app model, if one was created; nil otherwise (nothing is
    /// created).
    static func existingShared(for messenger: MessengerModel) -> ContactsModel? {
        ContactsModelRegistry.existing(for: messenger)
    }

    // MARK: - Lists

    /// Saved contacts and peers heard on this device whose name or address contains `query`
    /// (ignoring case and diacritics; an empty query matches everything), most recently heard
    /// first, then by name. Used by Find by name.
    public func candidates(matching query: String) -> [ContactCandidate] {
        let search = PeerSearchQuery(query)
        return allCandidates()
            .filter { Self.matches($0, search) }
            .sorted(by: Self.byRecency)
    }

    /// Most rows New chat shows in each heard group (Active, Heard earlier), newest first; the
    /// rest stay reachable through the search.
    public static let newChatHeardLimit = 50

    /// The rows of New chat whose name or address contains `query`: saved contacts, then peers
    /// heard within the active window, then peers heard earlier.
    ///
    /// Each heard group keeps its `newChatHeardLimit` newest rows and counts the rest: with
    /// thousands of announced peers the screen stays light, and the search reaches the others.
    /// Only the rows kept are ordered by name on ties, so the cost grows with the peer count,
    /// not with the number of name comparisons.
    public func newChatSections(matching query: String, now: Date) -> NewChatSections {
        let search = PeerSearchQuery(query)
        let found = allCandidates().filter { Self.matches($0, search) }
        var saved: [ContactCandidate] = []
        var active: [ContactCandidate] = []
        var earlier: [ContactCandidate] = []
        for candidate in found {
            if candidate.isSaved {
                saved.append(candidate)
            } else if let heardAt = candidate.lastHeard {
                if now.timeIntervalSince(heardAt) <= MessengerModel.activePeerWindow {
                    active.append(candidate)
                } else {
                    earlier.append(candidate)
                }
            }
        }
        let limit = Self.newChatHeardLimit
        return NewChatSections(
            saved: saved.sorted(by: Self.byName),
            active: Self.newest(active, limit: limit),
            earlier: Self.newest(earlier, limit: limit),
            activeHiddenCount: max(0, active.count - limit),
            earlierHiddenCount: max(0, earlier.count - limit)
        )
    }

    /// The first `limit` candidates in `byRecency` order. The candidates are ordered by time
    /// alone, then only those up to the last kept time are ordered fully, so the name
    /// comparison runs on a few rows instead of every one.
    static func newest(_ candidates: [ContactCandidate], limit: Int) -> [ContactCandidate] {
        guard limit > 0, !candidates.isEmpty else { return [] }
        let byTime = candidates.sorted { ($0.lastHeard ?? .distantPast) > ($1.lastHeard ?? .distantPast) }
        guard byTime.count > limit else { return byTime.sorted(by: byRecency) }
        let boundary = byTime[limit - 1].lastHeard ?? .distantPast
        var end = limit
        while end < byTime.count, (byTime[end].lastHeard ?? .distantPast) == boundary {
            end += 1
        }
        return Array(byTime[..<end].sorted(by: byRecency).prefix(limit))
    }

    /// What contact details show about a destination, known or not.
    public func detail(for destination: Data) -> ContactDetail {
        let peer = messenger.knownPeer(destination)
        let latestInbound = messenger.messages(with: destination).last { $0.direction == .inbound }
        return ContactDetail(
            destination: destination,
            alias: contact(destination)?.alias,
            announcedName: peer?.trimmedName,
            isSaved: isSaved(destination),
            lastHeard: peer?.lastHeard,
            hops: peer?.lastHeard == nil ? nil : peer?.hops,
            latestSignature: latestInbound.map { LatestSignatureStatus(latest: $0) } ?? .noReceivedMessages,
            isBlocked: messenger.isBlocked(destination)
        )
    }

    /// The rows of Settings → Privacy → Blocked contacts: saved names and address-only blocks
    /// together, by name then address. Blocking an address never creates a contact.
    public func blockedContacts() -> [BlockedContactRow] {
        messenger.blockedEntries.map { entry in
            let peer = messenger.knownPeer(entry.destination)
            return BlockedContactRow(
                destination: entry.destination,
                alias: contact(entry.destination)?.alias,
                announcedName: peer?.trimmedName,
                isSaved: isSaved(entry.destination),
                blockedAt: entry.blockedAt,
                hasHistory: !messenger.messages(with: entry.destination).isEmpty
            )
        }.sorted { lhs, rhs in
            let order = lhs.label.localizedStandardCompare(rhs.label)
            return order == .orderedSame ? lhs.destination.hex < rhs.destination.hex : order == .orderedAscending
        }
    }

    // MARK: - Private

    /// Saved contacts and heard peers, one candidate per destination. Duplicate peer records
    /// keep the first; nothing is built per comparison later. Each was last heard at its newest
    /// announce or message, as in the conversation header (`MessengerModel.lastHeard(_:)`).
    private func allCandidates() -> [ContactCandidate] {
        let blocked = messenger.blockedDestinations
        let own = messenger.ownDestination
        var result: [ContactCandidate] = []
        result.reserveCapacity(contacts.count + messenger.peers.count)
        var seen = Set<Data>(minimumCapacity: contacts.count + messenger.peers.count)
        for contact in contacts where seen.insert(contact.destination).inserted {
            let peer = messenger.knownPeer(contact.destination)
            result.append(ContactCandidate(
                destination: contact.destination,
                alias: contact.alias,
                announcedName: peer?.trimmedName,
                lastHeard: messenger.lastHeard(contact.destination),
                hops: peer?.lastHeard == nil ? nil : peer?.hops,
                isSaved: true,
                isBlocked: blocked.contains(contact.destination)
            ))
        }
        for peer in messenger.peers where peer.lastHeard != nil && peer.destination != own {
            guard seen.insert(peer.destination).inserted else { continue }
            result.append(ContactCandidate(
                destination: peer.destination,
                alias: nil,
                announcedName: peer.trimmedName,
                lastHeard: ContactEvidence.lastHeard(
                    announce: peer.lastHeard, inbound: messenger.lastInboundObservation(peer.destination)
                ),
                hops: peer.hops,
                isSaved: false,
                isBlocked: blocked.contains(peer.destination)
            ))
        }
        return result
    }

    /// Whether a candidate's alias, announced name, or address contains the query.
    private static func matches(_ candidate: ContactCandidate, _ query: PeerSearchQuery) -> Bool {
        query.isBlank || query.matches(name: candidate.alias) || query.matches(name: candidate.announcedName)
            || query.matches(address: candidate.destination)
    }

    /// Most recently heard first, never heard last, then by name and address.
    private static func byRecency(_ lhs: ContactCandidate, _ rhs: ContactCandidate) -> Bool {
        let left = lhs.lastHeard ?? .distantPast
        let right = rhs.lastHeard ?? .distantPast
        if left != right {
            return left > right
        }
        return byName(lhs, rhs)
    }

    /// By name in the user's locale order, then by address.
    private static func byName(_ lhs: ContactCandidate, _ rhs: ContactCandidate) -> Bool {
        let order = lhs.label.localizedStandardCompare(rhs.label)
        if order != .orderedSame {
            return order == .orderedAscending
        }
        return lhs.destination.hex < rhs.destination.hex
    }

    /// Copies the contacts from the store, by name.
    private func reloadContacts() {
        contactIndexCache = nil
        contactsRevision &+= 1
        contacts = store.contacts.sorted { lhs, rhs in
            let left = lhs.alias ?? announcedName(lhs.destination) ?? ContactFormatting.unnamedLabel(lhs.destination)
            let right = rhs.alias ?? announcedName(rhs.destination) ?? ContactFormatting.unnamedLabel(rhs.destination)
            let order = left.localizedStandardCompare(right)
            return order == .orderedSame ? lhs.destination.hex < rhs.destination.hex : order == .orderedAscending
        }
        contactIndexCache = nil
        // Saving or removing a contact changes who may receive the profile photo (My Contacts).
        messenger.updateSavedContacts(Set(contacts.map(\.destination)))
    }

    /// Writes the contact file, recording or clearing the error.
    private func persist() {
        do {
            try store.flush()
            storageError = nil
        } catch {
            storageError = "Could not save contacts: \(error.localizedDescription)"
        }
    }
}

/// One `ContactsModel` per `MessengerModel`, so every screen sees the same contacts.
@MainActor
private enum ContactsModelRegistry {
    /// The models created so far, by app model.
    private static var models: [ObjectIdentifier: ContactsModel] = [:]

    /// The contacts model of an app model, created with the default contact file on first use.
    /// When the default location cannot be resolved, a file in the temporary directory is used.
    static func model(for messenger: MessengerModel) -> ContactsModel {
        let key = ObjectIdentifier(messenger)
        if let model = models[key] {
            return model
        }
        let file = messenger.storeDirectory.appendingPathComponent("contacts-\(messenger.ownDestination.hex).json")
        let model = ContactsModel(messenger: messenger, store: ContactStore(file: file))
        models[key] = model
        return model
    }

    /// The contacts model of an app model, if one was created.
    static func existing(for messenger: MessengerModel) -> ContactsModel? {
        models[ObjectIdentifier(messenger)]
    }

    /// Drops the contacts model of an app model whose identity was deleted, so neither is kept
    /// alive by the registry.
    static func forget(_ messenger: MessengerModel) {
        models[ObjectIdentifier(messenger)] = nil
    }
}
