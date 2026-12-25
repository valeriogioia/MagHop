// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if DEBUG
import Foundation
import RNSKit

/// The boards of **Contacts**, opened with the mock engine and `--screen contacts…`: twelve saved
/// people with two namesakes, a blocked one, three statuses, and four never heard on the network.
public enum SavedContactBoard: String, CaseIterable, Sendable {
    /// Everybody (`contacts`).
    case all = "contacts"
    /// The two people named Alex Park (`contacts-search`).
    case search = "contacts-search"
    /// The details of Maya Chen (`contacts-detail`).
    case details = "contacts-detail"
    /// The details of Luca Rossi, who is blocked (`contacts-blocked`).
    case blocked = "contacts-blocked"
    /// Nobody matches (`contacts-none`).
    case noMatch = "contacts-none"
    /// Nobody is saved (`contacts-empty`).
    case empty = "contacts-empty"
    /// The details of Maya Chen without a connection (`contacts-seated` of iPhone Duo).
    case offline = "contacts-offline"

    /// The board asked at launch, until Contacts plays it.
    @MainActor public static var requested: SavedContactBoard?

    /// The board named by a `--screen` value, if any.
    public init?(screen: String?) {
        guard let screen, let board = Self(rawValue: screen) else { return nil }
        self = board
    }

    /// The words typed on the board; empty for none.
    public var text: String {
        switch self {
        case .search: "Alex"
        case .noMatch: "Robin"
        case .all, .details, .blocked, .empty, .offline: ""
        }
    }

    /// The person whose details are open on the board, if any.
    public var selection: Data? {
        switch self {
        case .details, .offline: DemoNetwork.savedPeople.first { $0.name == "Maya Chen" }?.destination
        case .blocked: DemoNetwork.blockedSavedPerson
        case .all, .search, .noMatch, .empty: nil
        }
    }

    /// Saves the people of the board and blocks Luca Rossi.
    @MainActor
    public func prepare(_ model: MessengerModel) async {
        guard self != .empty else { return }
        let contacts = ContactsModel.shared(for: model)
        for person in DemoNetwork.savedPeople {
            contacts.save(person.destination, alias: person.name)
        }
        await model.block(DemoNetwork.blockedSavedPerson)
    }

    /// Types the words of the requested board and opens its details, once its people are saved
    /// and their statuses arrived.
    ///
    /// - Returns: Whether the board has words, so its field is edited.
    @MainActor
    @discardableResult
    public static func play(_ book: SavedContactsModel) async -> Bool {
        guard let board = requested else { return false }
        requested = nil
        guard board != .empty else { return false }
        for _ in 0..<40 where !isReady(book) {
            try? await Task.sleep(for: .milliseconds(250))
        }
        if board == .offline { await book.contacts.messenger.disconnect() }
        book.text = board.text
        if let selection = board.selection { book.open(selection) }
        return !board.text.isEmpty
    }

    /// Whether everybody is saved, the block is in effect, and the statuses arrived.
    @MainActor
    private static func isReady(_ book: SavedContactsModel) -> Bool {
        let rows = book.results(now: Date()).sections.flatMap(\.rows)
        return rows.count == DemoNetwork.savedPeople.count && rows.contains(where: \.isBlocked)
            && rows.filter { $0.status != nil }.count == DemoNetwork.savedPeople.filter { $0.status != nil }.count
    }
}

extension DemoNetwork {
    /// A person of the address book of the boards.
    struct SavedPerson: Sendable {
        /// The full address.
        let destination: Data
        /// The saved name.
        let name: String
        /// Minutes since the last announce; nil for somebody never heard.
        var minutesAgo: Double?
        /// The public status announced, if any.
        var status: String?
    }

    /// The twelve contacts of the boards.
    static let savedPeople: [SavedPerson] = {
        func person(_ name: String, _ address: String, _ minutesAgo: Double? = nil, _ status: String? = nil) -> SavedPerson {
            SavedPerson(destination: Data(hex: address)!, name: name, minutesAgo: minutesAgo, status: status)
        }
        return [
            person("Ada Wilson", "4aed60d8955a6bf470424240b6f4f641", 4_320),
            person("Alex Park", "8d4901a134ef48028483c56a72049a6c"),
            person("Alex Park", "f20b857946dcf3ab310955a931238d01", 2_880),
            person("Eli Brooks", "21c45d3883d3cc96d2102278c1ffa8dc", 45),
            person("Inés Vidal", "61085eb94111541c545bc013f1c74613"),
            person("Kai Nakamura", "b21600c2380982ae61f18882d54f3b26", 960),
            person("Luca Rossi", "755fdabc7a4c21defceecdf3acbb63a8"),
            person("Maya Chen", "ee1475a82264881531d6b3ecfe264670", 0, "On a hike 🏔️"),
            person("Noor Ali", "95e368c2b85653cf7eb787bf8cddf00e", 25, "أراكم غدًا 🌙"),
            person("Sofia García", "b8d5c660c870a602d49651f68540c62b", 900, "Back Monday"),
            person("Zoë Åström", "e3d185ed67fd403da17679540299474e", 12),
            person("佐藤 結衣", "c01a562e707fd7a84c9d6813a8215442"),
        ]
    }()

    /// Luca Rossi, blocked on the boards.
    static let blockedSavedPerson = savedPeople[6].destination

    /// The people of the boards heard on the network. Maya Chen announces another name.
    static let savedPeers: [Peer] = savedPeople.compactMap { person in
        person.minutesAgo.map { minutes in
            Peer(
                destination: person.destination, name: person.name == "Maya Chen" ? "Juniper" : person.name, hops: 2,
                heardSecondsAgo: minutes * 60 + 5
            )
        }
    }
}
#endif
