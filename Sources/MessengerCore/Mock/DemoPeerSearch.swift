// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if DEBUG
import Foundation
import RNSKit

/// The boards of the search of active peers, opened with the mock engine and
/// `--screen peer-search-…`: 34 active people with two namesakes, a contact saved under another
/// name, a blocked person and one without a name, and Robin Ellis, heard an hour ago.
public enum PeerSearchBoard: String, CaseIterable, Sendable {
    /// The empty field over everybody (`peer-search-empty`).
    case empty = "peer-search-empty"
    /// Two namesakes (`peer-search-matches`).
    case matches = "peer-search-matches"
    /// The same search in a server's details (`mvp-apSearchServer`).
    case server = "peer-search-server"
    /// A contact found by the name she announces (`peer-search-one`).
    case one = "peer-search-one"
    /// The same search in a server's details (`peer-search-one` of iPad and Mac).
    case oneOnServer = "peer-search-one-server"
    /// Nobody matches (`peer-search-none`).
    case noMatch = "peer-search-none"
    /// A complete address nobody has (`mvp-apSearchAddress`).
    case address = "peer-search-address"
    /// Connected with nobody heard lately (`peer-search-zero`).
    case zero = "peer-search-zero"
    /// Disconnected (`peer-search-offline`).
    case offline = "peer-search-offline"
    /// Every server waits to retry during a search (`connection-retry` of the Mac).
    case retry = "connection-retry"
    /// New chat over the search that found nobody (`new-from-peers` of the Mac).
    case newFromPeers = "new-from-peers"

    /// The board asked at launch, until a list plays it.
    @MainActor public static var requested: PeerSearchBoard?

    /// The board named by a `--screen` value, if any.
    public init?(screen: String?) {
        guard let screen, let board = Self(rawValue: screen) else { return nil }
        self = board
    }

    /// The scenario of the mock engine under the board.
    public var scenario: DemoScenario { self == .zero ? .peerSearchQuiet : .peerSearch }

    /// Whether the board is on a server's details rather than on Connection.
    public var isServer: Bool { self == .server || self == .oneOnServer }

    /// The words typed on the board; empty for none.
    public var text: String {
        switch self {
        case .empty, .zero, .offline: ""
        case .matches, .server, .retry: "Nina"
        case .one, .oneOnServer: "Juniper"
        case .noMatch, .newFromPeers: "Robin"
        case .address: "ab9d3021f810ee5b69a1305a4322bcaf"
        }
    }

    /// Saves the contacts and blocks the blocked person of the boards.
    @MainActor
    public static func prepare(_ model: MessengerModel) async {
        let contacts = ContactsModel.shared(for: model)
        for (destination, name) in DemoNetwork.savedSearchPeers {
            contacts.save(destination, alias: name)
        }
        await model.block(DemoNetwork.blockedSearchPeer)
    }

    /// Every server closes the connection and waits eight minutes before the next attempt.
    @MainActor
    public static func pauseServers(of model: MessengerModel) {
        let retry = ConnectionStatus.waitingToReconnect(
            retryAt: Date().addingTimeInterval(480), reason: ConnectionStatus.refusedReason
        )
        for server in model.engineServers { model.handle(.serverStatus(id: server.id, retry)) }
        model.handle(.connection(retry))
    }

    /// Types the words of the requested board in the list that shows it, once the people were
    /// heard. A board without words changes nothing but the connection.
    ///
    /// - Returns: Whether the board belongs to this list and has words, so its field is edited.
    @MainActor
    @discardableResult
    public static func play(_ search: ActivePeerSearchModel) async -> Bool {
        guard let board = requested, board.isServer == (search.server != nil) else { return false }
        requested = nil
        if board == .zero { return false }
        for _ in 0..<40 where search.results(now: Date()).total < DemoNetwork.searchPeers.count - 1 {
            try? await Task.sleep(for: .milliseconds(250))
        }
        if board == .offline { await search.contacts.messenger.disconnect() }
        search.text = board.text
        if board == .retry {
            // The last server of the demo network connects 1.4 seconds after the launch.
            try? await Task.sleep(for: .seconds(2))
            pauseServers(of: search.contacts.messenger)
        }
        return !board.text.isEmpty
    }
}

extension DemoNetwork {
    /// The people of the search boards: 34 active ones, and Robin Ellis heard 65 minutes ago.
    public static let searchPeers: [Peer] = {
        let twin = Peer(
            destination: Data(hex: "6142a34ab5463543a1967b015bf4da1f")!, name: "Nina Vale", hops: 2,
            heardSecondsAgo: 8 * 60 + 5
        )
        let robin = Peer(
            destination: Data(hex: "b7cfd021af663f6472b2036174b87b2a")!, name: "Robin Ellis", hops: 3,
            heardSecondsAgo: 65 * 60
        )
        // Maya announces another name than the one she is saved under.
        let board = boardPeers.map { peer in
            peer.destination == searchMaya
                ? Peer(destination: peer.destination, name: "Juniper", hops: peer.hops, heardSecondsAgo: peer.heardSecondsAgo)
                : peer
        }
        let others = searchNames.enumerated().map { index, name in
            // Nobody is so old that they leave the list while a picture is taken.
            Peer(
                destination: searchDestination(index), name: name, hops: index % 4 + 1,
                heardSecondsAgo: TimeInterval(min(27, index + 1) * 60 + 5)
            )
        }
        return board + [twin] + others + [robin]
    }()

    /// The contacts of the search boards, with the names they are saved under.
    static let savedSearchPeers: [(destination: Data, name: String)] =
        [(searchMaya, "Maya Chen")]
            + searchNames.enumerated().filter { $0.offset % 7 == 0 }.map { (searchDestination($0.offset), $0.element) }

    /// The private personal statuses on the active peer boards: Maya Chen, and Léa Tran with one that
    /// is longer than a row.
    static let boardStatuses: [(destination: Data, text: String)] = [
        (searchMaya, "On a hike 🏔️"), (searchDestination(0), "On the trail until sunset. Back this evening."),
    ]

    /// Kai Brooks, blocked on the search boards.
    static let blockedSearchPeer = boardPeers[2].destination

    /// Maya Chen, who announces "Juniper" on the search boards.
    private static let searchMaya = boardPeers[1].destination

    /// The names of the people who fill the list.
    private static let searchNames = [
        "Léa Tran", "Alex West", "Ana López", "André Silva", "Rosa Kim", "Sam Rivera", "Milo Grant", "佐藤 結衣",
        "Ravi Patel", "Drew Singh", "Sofia Costa", "Theo Park", "Jules Roy", "Remy Shaw", "Noor Ali", "Lara Müller",
        "Cora Green", "Ben Rossi", "Pia Falk", "Blair Fox", "Avery Ng", "Eli Turner", "Imani Reed", "Charlie Gray",
        "伊藤 蓮", "Zoe James", "Rory Hill", "Gabriel Cruz", "Marta Kowalska",
    ]

    /// The address of the person at `index` of `searchNames`, as on the boards.
    private static func searchDestination(_ index: Int) -> Data {
        let prefix = UInt32(index + 1) &* 0x9e37_79b1
        let suffix = prefix ^ 0x3f61_1d16
        return Data(hex: String(format: "%08x40828d75c3ee2d17%08x", prefix, suffix))!
    }
}
#endif
