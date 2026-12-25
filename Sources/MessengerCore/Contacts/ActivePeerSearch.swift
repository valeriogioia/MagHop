// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// Words typed to find a person by name or address, prepared once and compared with many people.
///
/// A name matches when it contains the words, ignoring case, accents, character width, invisible
/// characters, and the kind and number of spaces. An address matches when it contains the digits,
/// ignoring case and spaces. Used under "Active peers", in Find by name and in New chat, so the
/// same words find the same person in all of them.
public struct PeerSearchQuery: Equatable, Sendable {
    /// The words exactly as typed.
    public let text: String
    /// The address when the words are a complete one: 32 hexadecimal digits, with or without
    /// spaces between them; nil otherwise.
    public let completeAddress: Data?
    /// The comparable form of the words; empty when nothing of them can be seen.
    private let name: [UInt8]
    /// The words as lowercase hexadecimal digits; nil when they cannot be part of an address.
    private let digits: [UInt8]?
    /// Whether the words are longer than any name or address, so they match nobody.
    private let isTooLong: Bool

    /// The longest text compared, in UTF-8 bytes. It is far more than a name or an address, and
    /// keeps a pasted document from being compared with everybody.
    static let maximumLength = 4_096

    /// Prepares the words for comparing.
    public init(_ text: String) {
        self.text = text
        isTooLong = text.utf8.count > Self.maximumLength
        name = isTooLong ? [] : Self.key(text)
        digits = isTooLong ? nil : Self.digits(text)
        completeAddress = digits.flatMap { digits in
            digits.count == ContactAddress.digitCount ? Data(hex: String(decoding: digits, as: UTF8.self)) : nil
        }
    }

    /// Whether nothing visible is typed, which matches everybody.
    public var isBlank: Bool { name.isEmpty && !isTooLong }

    /// Whether `name` contains the words. Blank words match every name.
    public func matches(name: String?) -> Bool {
        guard !isBlank else { return true }
        guard !isTooLong, let name else { return false }
        return Self.contains(Self.key(name), self.name)
    }

    /// Whether the full address contains the words as digits. Blank words match every address.
    public func matches(address: Data) -> Bool {
        guard !isBlank else { return true }
        guard let digits, digits.count <= address.count * 2 else { return false }
        return Self.contains(Array(address.hex.utf8), digits)
    }

    /// The comparable form of a name, in decomposed UTF-8, so the same letters written in two
    /// ways are the same bytes.
    private static func key(_ name: String) -> [UInt8] {
        Array(ActivePeerText.nameKey(name).decomposedStringWithCanonicalMapping.utf8)
    }

    /// `text` without spaces, in lowercase, when only the digits 0–9 and a–f are left.
    private static func digits(_ text: String) -> [UInt8]? {
        var result: [UInt8] = []
        for scalar in text.unicodeScalars where !scalar.properties.isWhitespace {
            switch scalar {
            case "0"..."9", "a"..."f": result.append(UInt8(scalar.value))
            case "A"..."F": result.append(UInt8(scalar.value) + 32)
            default: return nil
            }
        }
        return result.isEmpty ? nil : result
    }

    /// Whether `bytes` contains `part`, which is not empty.
    private static func contains(_ bytes: [UInt8], _ part: [UInt8]) -> Bool {
        guard bytes.count >= part.count else { return false }
        return bytes.withUnsafeBytes { bytes in
            part.withUnsafeBytes { part in
                memmem(bytes.baseAddress!, bytes.count, part.baseAddress!, part.count) != nil
            }
        }
    }
}

/// A person under "Active peers" while the list is searched.
public struct ActivePeerMatch: Equatable, Identifiable, Sendable {
    /// The person's row, the same as without a search: its short address stays when only one
    /// of several namesakes matches.
    public let row: ActivePeerRow
    /// The announced name, when it is the only reason the person matches; nil when the name
    /// shown or the address explains the match. It comes from the network.
    public let announcedAs: String?

    /// The person's full address.
    public var id: Data { row.destination }

    /// "Announced as Juniper", under the name; nil when the match needs no explanation. The name
    /// keeps its own direction and stays on one line of text.
    public var announcedText: String? {
        announcedAs.map { "Announced as \(FileNameText.isolated($0))" }
    }

    /// What VoiceOver reads: name, announced name, state, last heard, and the last four digits.
    public func accessibilityLabel(now: Date) -> String {
        row.accessibilityLabel(now: now, announcedText: announcedText)
    }
}

/// Whether the servers of a list are connected.
public enum ActivePeerConnection: Equatable, Sendable {
    /// Connected and listening.
    case connected
    /// The first connection is being made.
    case connecting
    /// Turned off, dropped, or never reached.
    case disconnected

    /// The connection of a phase.
    public init(_ phase: ConnectionPhase) {
        switch phase {
        case .connected: self = .connected
        case .connecting, .delayed: self = .connecting
        case .off, .lost, .unreachable, .localNetworkDenied: self = .disconnected
        }
    }

    /// The connection of one server.
    public init(_ status: ServerStatus) {
        switch status {
        case .connection(let phase): self.init(phase)
        case .disconnected: self = .disconnected
        }
    }
}

/// What the "Active peers" section shows.
public enum ActivePeerListState: Equatable, Sendable {
    /// The rows: everybody, or those who match.
    case people
    /// Nobody in the list matches. Offers Search in New chat.
    case noMatch
    /// A complete address nobody in the list has. Offers Review in New chat.
    case unlistedAddress(Data)
    /// Connected, and nobody was heard in the last 30 minutes.
    case noPeers
    /// The first connection is being made, so nobody could be heard yet.
    case connecting
    /// Not connected, so there is no list.
    case disconnected
}

/// Which wording of the boards a screen uses.
public enum ActivePeerSurface: Sendable {
    /// iPhone.
    case phone
    /// iPhone Duo, in every posture.
    case duo
    /// iPad and Mac.
    case wide
}

/// "Active peers" at one moment: who is shown, the heading, and the words of an empty list.
public struct ActivePeerResults: Equatable, Sendable {
    /// The words searched.
    public let query: PeerSearchQuery
    /// The people to show, in the order of the list.
    public let matches: [ActivePeerMatch]
    /// How many people the list has without the search.
    public let total: Int
    /// What the section shows.
    public let state: ActivePeerListState
    /// Whether the search field is on screen: somebody is in the list, or a search is going on.
    /// A list that empties or disconnects during a search keeps it.
    public let showsField: Bool
    /// Whether the list is that of one server.
    public let isServer: Bool

    /// Searches the rows of a list.
    ///
    /// - Parameters:
    ///   - rows: Every row of the list, with namesakes already told apart (`activePeerRows`).
    ///   - query: The words typed.
    ///   - connection: Whether the servers of the list are connected. Without a connection there
    ///     is no list, and `rows` are not shown.
    ///   - isEditing: Whether the search is being edited.
    ///   - isServer: Whether the list is that of one server.
    public init(
        rows: [ActivePeerRow], query: PeerSearchQuery, connection: ActivePeerConnection,
        isEditing: Bool = false, isServer: Bool = false
    ) {
        let rows = connection == .connected ? rows : []
        self.query = query
        self.isServer = isServer
        total = rows.count
        matches = rows.compactMap { Self.match($0, query) }
        showsField = !rows.isEmpty || isEditing || !query.text.isEmpty
        if !matches.isEmpty {
            state = .people
        } else if !rows.isEmpty {
            state = query.completeAddress.map { .unlistedAddress($0) } ?? .noMatch
        } else {
            switch connection {
            case .connected: state = .noPeers
            case .connecting: state = .connecting
            case .disconnected: state = .disconnected
            }
        }
    }

    /// The match of a row; nil when neither its names nor its address contain the words.
    private static func match(_ row: ActivePeerRow, _ query: PeerSearchQuery) -> ActivePeerMatch? {
        if query.isBlank || query.matches(name: row.name) || query.matches(address: row.destination) {
            return ActivePeerMatch(row: row, announcedAs: nil)
        }
        guard query.matches(name: row.announcedName) else { return nil }
        return ActivePeerMatch(row: row, announcedAs: row.announcedName)
    }

    /// The addresses shown, in order.
    public var destinations: [Data] { matches.map(\.id) }

    // MARK: - Words

    /// The count of the heading: "34", or "2 of 34" while searching.
    public var countText: String {
        query.isBlank || total == 0 ? "\(total)" : "\(matches.count) of \(total)"
    }

    /// The heading: "Active peers · 34", or "Active peers · 2 of 34" while searching. iPad and
    /// Mac leave the count out while disconnected.
    public func heading(on surface: ActivePeerSurface) -> String {
        if surface == .wide, state == .disconnected || state == .connecting { return ActivePeerSearchText.section }
        return "\(ActivePeerSearchText.section) · \(countText)"
    }

    /// The title shown in place of the rows; nil while there are rows.
    public var title: String? {
        switch state {
        case .people: nil
        case .noMatch, .unlistedAddress: "No matching peers"
        case .noPeers: "No active peers"
        case .connecting: "No recent peers"
        case .disconnected: "Disconnected"
        }
    }

    /// The line under `title`; nil while there are rows. For a complete address the iPhone shows
    /// `fullAddress` in its place, so it is nil there too.
    public func message(on surface: ActivePeerSurface) -> String? {
        switch (state, surface) {
        case (.people, _), (.unlistedAddress, .phone): nil
        case (.noMatch, _): "Try a different name or address."
        case (.unlistedAddress, .duo): "This address isn’t in the active list."
        case (.unlistedAddress, .wide): "Check the full address before starting a chat."
        case (.noPeers, .phone) where isServer: "Listening for announces."
        case (.noPeers, .phone): "Listening for announces. You can still message a known address."
        case (.noPeers, .duo): "People will appear here as you hear from them."
        case (.noPeers, .wide): "No one has been heard in the last 30 minutes."
        case (.connecting, _): "Peers appear here after they announce."
        case (.disconnected, .phone) where isServer: "Peers appear here when the server is connected."
        case (.disconnected, .phone): "Peers appear when you reconnect."
        case (.disconnected, .duo): "Reconnect to see active peers."
        case (.disconnected, .wide): "Connect to see active peers."
        }
    }

    /// The 32 digits of a complete address outside the list; nil otherwise.
    public var fullAddress: String? {
        if case .unlistedAddress(let destination) = state { return destination.hex }
        return nil
    }

    /// What New chat would open with, offered when nobody matches; nil otherwise.
    public var offer: NewChatSearch? {
        switch state {
        case .noMatch, .unlistedAddress: NewChatSearch(query.text)
        case .people, .noPeers, .connecting, .disconnected: nil
        }
    }

    /// What VoiceOver says after an edit: "2 matches among 34 active peers.", or why there are
    /// no people.
    public var spokenCount: String {
        switch state {
        case .noPeers, .connecting: return "No active peers."
        case .disconnected: return "Disconnected."
        case .people, .noMatch, .unlistedAddress: break
        }
        let people = total == 1 ? "1 active peer" : "\(total) active peers"
        guard !query.isBlank else { return "\(people)." }
        switch matches.count {
        case 0: return "No matches among \(people)."
        case 1: return "1 match among \(people)."
        default: return "\(matches.count) matches among \(people)."
        }
    }

    // MARK: - Focus

    /// Where the focus belongs after the list changed: a row keeps it by address, wherever it
    /// moved. When the row left, the field has it, or the heading without a field.
    ///
    /// - Parameter focus: Where it was; nil when nothing of the list had it.
    public func focus(keeping focus: ActivePeerFocus?) -> ActivePeerFocus? {
        switch focus {
        case nil, .section, .screen: return focus
        case .row(let destination) where matches.contains { $0.id == destination }: return focus
        case .offer where offer != nil: return focus
        case .field, .offer, .row: return showsField ? .field : .section
        }
    }

    /// Where the focus goes when the choice of `destination` closes.
    ///
    /// - Parameter isSectionShown: Whether the section is on screen at all.
    public func focus(afterChoiceOf destination: Data, isSectionShown: Bool = true) -> ActivePeerFocus {
        guard isSectionShown else { return .screen }
        return focus(keeping: .row(destination)) ?? .section
    }
}

/// The fixed words of the search of active peers.
public enum ActivePeerSearchText {
    /// The name of the section, without its count.
    public static let section = "Active peers"
    /// The window of the list, at the end of the heading.
    public static let window = "Last 30 min"
    /// The prompt of the field.
    public static let prompt = "Name or address"
    /// The VoiceOver label of the field.
    public static let fieldLabel = "Search active peers"
    /// The VoiceOver label of the clear button.
    public static let clearLabel = "Clear search"
    /// Ends editing on iPhone and keeps the words.
    public static let done = "Done"
}
