// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import os
import RNSKit

/// How a person under "Active peers" relates to this device. A block wins over a saved contact.
public enum ActivePeerState: Equatable, Sendable {
    /// Neither saved nor blocked.
    case new
    /// A saved contact.
    case saved
    /// Blocked on this device, saved or not.
    case blocked

    /// The words shown and spoken for the state; nil for a new person.
    public var label: String? {
        switch self {
        case .new: return nil
        case .saved: return "In contacts"
        case .blocked: return "Blocked"
        }
    }

    /// The actions offered, the primary one first.
    public var actions: [ActivePeerAction] {
        switch self {
        case .new: return [.message, .addContact]
        case .saved: return [.message, .contactDetails]
        case .blocked: return [.unblock]
        }
    }
}

/// What can be done with an active peer.
public enum ActivePeerAction: String, CaseIterable, Identifiable, Sendable {
    /// Opens the conversation. Nothing is sent.
    case message
    /// Opens Review contact, whose Save contact is the only step that writes.
    case addContact
    /// Opens the details of the saved contact.
    case contactDetails
    /// Asks before unblocking.
    case unblock

    /// The action itself.
    public var id: Self { self }

    /// The title of the button.
    public var title: String {
        switch self {
        case .message: return "Message"
        case .addContact: return "Add contact"
        case .contactDetails: return "Contact details"
        case .unblock: return "Unblock…"
        }
    }
}

/// One row under "Active peers", in Connection and in a server's details.
public struct ActivePeerRow: Equatable, Identifiable, Sendable {
    /// The full `lxmf.delivery` destination hash, which identifies the row.
    public let destination: Data
    /// The local name, else the announced one; nil without either.
    public let name: String?
    /// The announced name, also when a local one is shown; nil without one that can be seen.
    public let announcedName: String?
    /// Whether the person is new, saved, or blocked.
    public let state: ActivePeerState
    /// When the person was last heard on the servers of the list.
    public let lastHeard: Date?
    /// Whether the short address is shown: the person has no name, or shares it with another.
    public let showsAddress: Bool

    /// Creates a row.
    public init(
        destination: Data, name: String?, announcedName: String? = nil, state: ActivePeerState, lastHeard: Date?,
        showsAddress: Bool
    ) {
        self.destination = destination
        self.name = name
        self.announcedName = announcedName
        self.state = state
        self.lastHeard = lastHeard
        self.showsAddress = showsAddress
    }

    /// The full address, never the position in the list.
    public var id: Data { destination }

    /// The name, or "Unnamed".
    public var title: String { name ?? ActivePeerText.unnamed }

    /// The short address when the row shows one, for example `2ea9c0…4cc3`.
    public var shortAddress: String? {
        showsAddress ? ActivePeerText.shortAddress(destination) : nil
    }

    /// What VoiceOver reads: name, personal status, state, last heard, and the last four address
    /// digits.
    ///
    /// - Parameters:
    ///   - now: The time the last heard time is measured from.
    ///   - status: The person's status, read in full after the name.
    ///   - announcedText: Why the person matches a search, read before the state.
    public func accessibilityLabel(now: Date, status: PeerPersonalStatus? = nil, announcedText: String? = nil) -> String {
        [
            title, status?.rowAccessibilityLabel, announcedText, state.label, ActivePeerText.lastHeard(lastHeard, now: now),
            "Address ending in \(ActivePeerText.spelled(destination.hex.suffix(4)))",
        ].compactMap { $0 }.joined(separator: ", ")
    }
}

/// The words of the active peer rows and of their choice.
public enum ActivePeerText {
    /// The title of a person without a name.
    public static let unnamed = "Unnamed"
    /// The caution over the actions.
    public static let caution = "Names and photos aren’t verified. Check the address."
    /// Shown while no server is connected.
    public static let waiting = "Messages will wait for a connection."
    /// Under the name field of Review contact.
    public static let savedLocally = "Saved on this device. They won’t be notified."
    /// The body of the Unblock confirmation.
    public static let unblockMessage = "You’ll be able to exchange messages and calls again."

    /// The first six and last four address digits, for example `2ea9c0…4cc3`.
    public static func shortAddress(_ destination: Data) -> String {
        let hex = destination.hex
        guard hex.count > 11 else { return hex }
        return "\(hex.prefix(6))…\(hex.suffix(4))"
    }

    /// How long ago the person was heard: "Just now", "5 min ago", "2 h ago", or "3 d ago".
    public static func ago(_ date: Date, now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        switch seconds {
        case ..<60: return "Just now"
        case ..<3_600: return "\(seconds / 60) min ago"
        case ..<86_400: return "\(seconds / 3_600) h ago"
        default: return "\(seconds / 86_400) d ago"
        }
    }

    /// "Last heard 5 min ago", "Last heard just now", or "Not heard yet".
    public static func lastHeard(_ date: Date?, now: Date) -> String {
        guard let date else { return "Not heard yet" }
        let ago = ago(date, now: now)
        return "Last heard \(ago == "Just now" ? "just now" : ago)"
    }

    /// The complete address for VoiceOver: single digits, with a pause after every fourth.
    public static func spokenAddress(_ destination: Data) -> String {
        let digits = Array(destination.hex)
        return stride(from: 0, to: digits.count, by: 4)
            .map { spelled(String(digits[$0..<min($0 + 4, digits.count)])) }
            .joined(separator: ", ")
    }

    /// The title of the Unblock confirmation. The name is untrusted text, so its direction
    /// stays its own.
    public static func unblockTitle(_ name: String) -> String {
        "Unblock \u{2068}\(name)\u{2069}?"
    }

    /// `name`, or nil when nothing of it can be seen: a name of blank letters or invisible
    /// characters would leave a row without a title.
    public static func visibleName(_ name: String?) -> String? {
        name.flatMap { nameKey($0).isEmpty ? nil : $0 }
    }

    /// A name without what the eye cannot tell apart: case, accents, width, invisible
    /// characters, and the kind and number of spaces. Two people whose names have the same key
    /// look alike. Look-alike letters of other scripts keep their own key.
    static func nameKey(_ name: String) -> String {
        PeerNameKeys.of(name).look
    }

    /// Works out `nameKey(_:)`.
    fileprivate static func makeNameKey(_ name: String) -> String {
        var visible = String.UnicodeScalarView()
        visible.append(contentsOf: name.unicodeScalars.filter { scalar in
            let category = scalar.properties.generalCategory
            // The blank letters are ignorable too, but take up room: `plain` makes them spaces.
            return category != .format && (category == .otherLetter || !scalar.properties.isDefaultIgnorableCodePoint)
        })
        return FileNameText.plain(String(visible))
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// Digits with a space between them, so each is read on its own.
    static func spelled(_ digits: some StringProtocol) -> String {
        digits.map(String.init).joined(separator: " ")
    }
}

/// The comparable forms of names. Lists compare every name again at each redraw and each edit of a
/// search, and folding one costs far more than looking it up, so they are kept.
enum PeerNameKeys {
    /// The forms of one name.
    struct Keys: Sendable {
        /// What the name looks like (`ActivePeerText.nameKey(_:)`).
        let look: String
        /// The name as a search compares it: `look` in decomposed UTF-8, so the same letters
        /// written in two ways are the same bytes, and without the accents, vowel points and
        /// letter marks that the folding of the system keeps in some scripts.
        let search: [UInt8]

        /// Works out the forms of `name`.
        init(_ name: String) {
            look = ActivePeerText.makeNameKey(name)
            var letters = String.UnicodeScalarView()
            letters.append(contentsOf: look.decomposedStringWithCanonicalMapping.unicodeScalars.filter { scalar in
                // A virama joins letters in Indic scripts and is no accent.
                let combining = scalar.properties.canonicalCombiningClass
                return combining == .notReordered || combining == .virama
            })
            search = Array(String(letters).utf8)
        }
    }

    /// Names kept before all are dropped, so that announced names cannot fill the memory.
    static let capacity = 20_000
    private static let kept = OSAllocatedUnfairLock<[String: Keys]>(initialState: [:])

    /// How many names are kept now.
    static var keptCount: Int { kept.withLock { $0.count } }

    /// The forms of `name`.
    static func of(_ name: String) -> Keys {
        if let keys = kept.withLock({ $0[name] }) { return keys }
        let keys = Keys(name)
        kept.withLock { kept in
            if kept.count >= capacity { kept.removeAll() }
            kept[name] = keys
        }
        return keys
    }

    /// Forgets every name, with the identity that heard them.
    static func forgetAll() {
        kept.withLock { $0.removeAll() }
    }
}

/// Where the focus is in a list of active peers, and where it goes when the choice closes.
public enum ActivePeerFocus: Hashable, Sendable {
    /// The search field.
    case field
    /// Search in New chat or Review in New chat, when nobody matches.
    case offer
    /// The row of this address.
    case row(Data)
    /// The "Active peers" heading, when the person left the list.
    case section
    /// The title of the screen, when the whole section left.
    case screen

    /// The place to restore for `destination`.
    ///
    /// - Parameters:
    ///   - destination: The person whose choice closed.
    ///   - rows: The addresses in the list now; nil when the section is not on screen.
    public static func restored(for destination: Data, rows: [Data]?) -> ActivePeerFocus {
        guard let rows else { return .screen }
        return rows.contains(destination) ? .row(destination) : .section
    }

    /// The address a row above or below `current`, or nil at the end of the list.
    public static func neighbor(of current: Data, offset: Int, in rows: [Data]) -> Data? {
        guard let index = rows.firstIndex(of: current), rows.indices.contains(index + offset) else { return nil }
        return rows[index + offset]
    }
}

extension ContactsModel {
    /// Whether `destination` is new, saved, or blocked now.
    public func activePeerState(_ destination: Data) -> ActivePeerState {
        if messenger.isBlocked(destination) { return .blocked }
        return isSaved(destination) ? .saved : .new
    }

    /// The rows of active peers, in the given order and one per address.
    ///
    /// - Parameters:
    ///   - peers: The active peers, newest first.
    ///   - lastHeard: When an address was last heard on the servers of the list.
    public func activePeerRows(_ peers: [StoredPeer], lastHeard: (Data) -> Date?) -> [ActivePeerRow] {
        // Who carries each name: the people listed and every saved contact, so somebody who
        // announces the name of a contact is told apart even when the contact is not active.
        var owners: [String: Set<Data>] = [:]
        for contact in contacts {
            if let name = ActivePeerText.visibleName(name(for: contact.destination)) {
                owners[ActivePeerText.nameKey(name), default: []].insert(contact.destination)
            }
        }
        var seen: Set<Data> = []
        let listed = peers.filter { seen.insert($0.destination).inserted }.map { peer in
            let name = ActivePeerText.visibleName(contact(peer.destination)?.alias ?? peer.trimmedName)
            if let name { owners[ActivePeerText.nameKey(name), default: []].insert(peer.destination) }
            return (peer: peer, name: name)
        }
        return listed.map { peer, name in
            ActivePeerRow(
                destination: peer.destination,
                name: name,
                announcedName: ActivePeerText.visibleName(peer.trimmedName),
                state: activePeerState(peer.destination),
                lastHeard: lastHeard(peer.destination) ?? peer.lastHeard,
                showsAddress: name.map { (owners[ActivePeerText.nameKey($0)]?.count ?? 0) > 1 } ?? true
            )
        }
    }
}

/// The choice opened from a row of "Active peers": what is offered for one person, Review
/// contact, and the Unblock confirmation.
///
/// It holds the identity and the full address it was opened for, so a list that reorders,
/// expires, or disconnects never points it at somebody else. The saved and blocked states are
/// read again before every action. Opening it, adding and unblocking send nothing; only
/// `saveContact()` writes a contact, on this device.
@MainActor
@Observable
public final class ActivePeerActionsModel {
    /// The person the choice is about.
    public struct Selection: Equatable, Identifiable, Sendable {
        /// The identity in use when the choice opened.
        public let identity: Data
        /// The person's full address.
        public let destination: Data
        /// When the person was last heard, as the row said.
        public let lastHeard: Date?

        /// The person's address.
        public var id: Data { destination }
    }

    /// What the panel shows.
    public enum Step: Equatable, Sendable {
        /// The person and the actions.
        case choice
        /// Review contact with the name field.
        case review
        /// The Unblock confirmation.
        case confirmUnblock
    }

    /// The person chosen; nil while nothing is open.
    public private(set) var selection: Selection?
    /// The person to draw: the one chosen, and after closing still that one, while the panel
    /// goes away. Nothing acts on it.
    public private(set) var shown: Selection?
    /// What the panel shows.
    public private(set) var step: Step = .choice
    /// The name typed in Review contact.
    public var draftName = ""
    /// The contact just saved, for "Contact saved" with Message.
    public private(set) var savedContact: Data?
    /// Why the last save or unblock did not work.
    public private(set) var failure: String?
    /// The people whose unblock is running.
    private var unblocking: Set<Data> = []
    /// Whether the unblock of the person chosen is running. One of somebody else does not count.
    public var isWorking: Bool {
        selection.map { unblocking.contains($0.destination) } ?? false
    }

    /// The contacts and, through them, the app model.
    @ObservationIgnored public let contacts: ContactsModel
    /// The server of the list; nil for Connection, which lists every server's peers.
    @ObservationIgnored public let server: UUID?
    /// The identity in use now, replaceable in tests.
    @ObservationIgnored var currentIdentity: () -> Data
    /// Unblocks an address on this device, replaceable in tests.
    @ObservationIgnored var unblock: @MainActor (Data) async -> BlockChangeResult

    /// Creates the choice of a list.
    ///
    /// - Parameters:
    ///   - contacts: The contacts of the app model.
    ///   - server: The server whose peers are listed; nil for all of them.
    public init(contacts: ContactsModel, server: UUID? = nil) {
        self.contacts = contacts
        self.server = server
        currentIdentity = { [messenger = contacts.messenger] in messenger.ownDestination }
        unblock = { [messenger = contacts.messenger] in await messenger.unblock($0) }
    }

    // MARK: - Reading

    /// Whether the choice still belongs to the identity in use.
    public var isCurrent: Bool {
        selection?.identity == currentIdentity()
    }

    /// The person's state now.
    public var state: ActivePeerState {
        shown.map { contacts.activePeerState($0.destination) } ?? .new
    }

    /// The local name, else the announced one; nil without either.
    public var name: String? {
        shown.flatMap { ActivePeerText.visibleName(contacts.name(for: $0.destination)) }
    }

    /// The name, or "Unnamed".
    public var title: String { name ?? ActivePeerText.unnamed }

    /// When the person was last heard: what the row said, or a newer announce since. It stays
    /// after the row left the list or the connection dropped.
    public var lastHeard: Date? {
        guard let shown else { return nil }
        let messenger = contacts.messenger
        let servers = server.map { [$0] } ?? messenger.settings.servers.servers.map(\.id) + [RadioModel.route]
        return [shown.lastHeard, messenger.lastHeard(shown.destination, onAnyOf: servers)].compactMap { $0 }.max()
    }

    /// The person's status at `date`, or nil: withdrawn, expired and blocked ones leave the open
    /// choice too, and one held for another identity is not shown. Nothing is asked of the network.
    public func personalStatus(at date: Date) -> PeerPersonalStatus? {
        guard let shown, shown.identity == currentIdentity() else { return nil }
        return contacts.messenger.personalStatus(for: shown.destination, at: date)
    }

    /// Whether a message would wait, because no server and no radio is connected.
    public var waitsForConnection: Bool {
        state != .blocked && contacts.messenger.overallPhase != .connected
    }

    /// Whether Save contact is on: the name can be seen.
    public var canSave: Bool {
        ActivePeerText.visibleName(SavedContact.cleanAlias(draftName)) != nil
    }

    // MARK: - Opening and closing

    /// Opens the choice for a row. A row of our own address opens nothing.
    public func open(_ row: ActivePeerRow) {
        guard row.destination != contacts.messenger.ownDestination else { return }
        savedContact = nil
        failure = nil
        draftName = ""
        step = .choice
        selection = Selection(
            identity: currentIdentity(), destination: row.destination, lastHeard: row.lastHeard
        )
        shown = selection
    }

    /// Closes the choice. Nothing was changed. The panel keeps showing the person, the step and
    /// the typed name while it goes away; `open(_:)` starts afresh.
    public func close() {
        selection = nil
    }

    /// Goes back from Review contact or the confirmation to the choice, and from there closes.
    public func stepBack() {
        guard step != .choice else { return close() }
        step = .choice
        failure = nil
    }

    /// Takes "Contact saved" away.
    public func dismissSavedContact() {
        savedContact = nil
    }

    // MARK: - Actions

    /// Runs one of the offered actions, after reading the person's state again. An action that
    /// is no longer offered does nothing, and the panel shows what is.
    ///
    /// - Returns: The address to open for Message and Contact details; nil for the others.
    @discardableResult
    public func perform(_ action: ActivePeerAction) -> Data? {
        guard let destination = verifiedDestination() else { return nil }
        failure = nil
        guard state.actions.contains(action) else {
            step = .choice
            return nil
        }
        switch action {
        case .message:
            close()
            return contacts.startConversation(with: destination)
        case .contactDetails:
            close()
            return destination
        case .addContact:
            draftName = ActivePeerText.visibleName(contacts.announcedName(destination)) ?? ""
            step = .review
        case .unblock:
            step = .confirmUnblock
        }
        return nil
    }

    /// Save contact: keeps the person under the typed name on this device, then closes.
    ///
    /// - Returns: Whether the contact was saved now.
    @discardableResult
    public func saveContact() -> Bool {
        guard step == .review, let destination = verifiedDestination(), canSave else { return false }
        guard state == .new else {
            // Blocked or saved meanwhile: show that instead of writing.
            step = .choice
            return false
        }
        guard case .saved = contacts.save(destination, alias: draftName) else {
            step = .choice
            return false
        }
        if let error = contacts.storageError {
            failure = error
            step = .choice
            return false
        }
        close()
        savedContact = destination
        return true
    }

    /// Unblock, confirmed: back to the choice with what is offered now.
    ///
    /// - Returns: Whether the person is no longer blocked.
    @discardableResult
    public func confirmUnblock() async -> Bool {
        guard step == .confirmUnblock, let destination = verifiedDestination(),
              unblocking.insert(destination).inserted else { return false }
        defer { unblocking.remove(destination) }
        let result = await unblock(destination)
        // The panel may have been closed, opened for somebody else, or moved on meanwhile.
        guard selection?.destination == destination, step == .confirmUnblock else { return result.isInEffect }
        // Either way back to the choice, which offers what applies now, or Unblock… again.
        failure = result.isInEffect ? nil : "Couldn’t unblock on this device. Nothing changed. Try again."
        step = .choice
        return result.isInEffect
    }

    /// Message on "Contact saved".
    ///
    /// - Returns: The address to open, or nil when the person was blocked since.
    public func messageSavedContact() -> Data? {
        guard let destination = savedContact else { return nil }
        savedContact = nil
        guard contacts.activePeerState(destination) != .blocked else { return nil }
        return contacts.startConversation(with: destination)
    }

    /// The person's address, or nil after closing a choice of another identity.
    private func verifiedDestination() -> Data? {
        guard let selection else { return nil }
        guard isCurrent else {
            close()
            return nil
        }
        return selection.destination
    }
}
