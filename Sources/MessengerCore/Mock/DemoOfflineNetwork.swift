// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

// The scripted demo network exists in debug builds only (screenshots, previews and tests);
// release builds compile it out, so they carry neither the mock engine nor its sample data.
#if DEBUG
import Foundation
import RNSKit

/// The data of the offline-delivery scenarios (`mvp-offline-*` boards) and of the composer
/// boards (`mvp-draft-*`): three conversations, a relay called North Ridge, the twelve messages
/// waiting on it, and drafts of exact sizes. Times are relative to the launch.
extension DemoNetwork {
    /// The message Alice is sent in the offline-delivery scenarios.
    public static let offlineOutgoing = "The north gate is open. I’ll leave the key in the lockbox."

    /// The relay of the demo network.
    public static let northRidge = RelaySelection(
        destination: Data(hex: "5e7a1d0c3b2f49a8b6c4d2e0f1a3c5e7")!,
        name: "North Ridge",
        hops: 2
    )

    /// Ridge station, the third conversation of the offline boards.
    public static let ridgeStation = Peer(
        destination: Data(hex: "93bb00a6a22f6308b0623a4b11cb2358")!,
        name: "Ridge station",
        hops: 3,
        heardSecondsAgo: 7200
    )

    /// The peers of the offline boards: Alice and Zoë are active (heard 4 and 12 minutes ago),
    /// Ridge station was heard two hours ago.
    public static let offlinePeers: [Peer] = [
        Peer(destination: peers[0].destination, name: "Alice", hops: 1, heardSecondsAgo: 240),
        Peer(destination: peers[5].destination, name: peers[5].name, hops: 2, heardSecondsAgo: 720),
        ridgeStation,
    ]

    /// One message of the offline batch: its sender (an index in `offlinePeers`), how many
    /// minutes before the launch it was sent, and its text.
    public struct OfflineItem: Sendable, Equatable {
        /// A stable id, which also makes the LXMF message hash.
        public let id: String
        /// Index of the sender in `offlinePeers`.
        public let peerIndex: Int
        /// Minutes between sending and the launch.
        public let minutesAgo: Int
        /// The text.
        public let text: String
        /// Whether the interrupted download of `off-sync-fail` already saved it.
        public let isInPartialDownload: Bool

        /// The message as the engine reports it.
        ///
        /// - Parameters:
        ///   - now: The launch time the offsets are relative to.
        ///   - route: How it reached this device.
        ///   - receivedAt: When it arrived; by default a few seconds after it was sent.
        public func inboundMessage(now: Date, route: DeliveryRoute, receivedAt: Date? = nil) -> InboundMessage {
            let sentAt = now.addingTimeInterval(TimeInterval(-minutesAgo * 60))
            return InboundMessage(
                messageHash: DemoNetwork.messageHash(id),
                source: DemoNetwork.offlinePeers[peerIndex].destination,
                sentAt: sentAt,
                receivedAt: receivedAt ?? sentAt.addingTimeInterval(5),
                title: "",
                content: text,
                signature: .valid,
                route: route
            )
        }
    }

    /// The twelve messages waiting on the relay, in three chats (Alice 2, Zoë 7, Ridge station
    /// 3). The interrupted download keeps the first 2, 4 and 2 of them; its retry adds the
    /// other four, in two chats.
    public static let offlineBatch: [OfflineItem] = [
        OfflineItem(id: "a1", peerIndex: 0, minutesAgo: 55, text: "I left the map in the cabin.", isInPartialDownload: true),
        OfflineItem(id: "a2", peerIndex: 0, minutesAgo: 50, text: "The creek crossing is clear.", isInPartialDownload: true),
        OfflineItem(id: "z1", peerIndex: 1, minutesAgo: 100, text: "At the bridge.", isInPartialDownload: true),
        OfflineItem(id: "z2", peerIndex: 1, minutesAgo: 88, text: "The path is open.", isInPartialDownload: true),
        OfflineItem(id: "z3", peerIndex: 1, minutesAgo: 79, text: "Signal is good here.", isInPartialDownload: true),
        OfflineItem(id: "z4", peerIndex: 1, minutesAgo: 65, text: "Moving north.", isInPartialDownload: true),
        OfflineItem(id: "z5", peerIndex: 1, minutesAgo: 53, text: "I can see the ridge.", isInPartialDownload: false),
        OfflineItem(id: "z6", peerIndex: 1, minutesAgo: 36, text: "Stopping for water.", isInPartialDownload: false),
        OfflineItem(id: "z7", peerIndex: 1, minutesAgo: 3, text: "Made it to the lookout.", isInPartialDownload: false),
        OfflineItem(id: "r1", peerIndex: 2, minutesAgo: 77, text: "Listening from the pass.", isInPartialDownload: true),
        OfflineItem(id: "r2", peerIndex: 2, minutesAgo: 44, text: "Wind is picking up.", isInPartialDownload: true),
        OfflineItem(id: "r3", peerIndex: 2, minutesAgo: 7, text: "The weather station is online.", isInPartialDownload: false),
    ]

    /// The latest message of each conversation before the offline batch, already read.
    public static let offlineCached: [OfflineItem] = [
        OfflineItem(id: "ac", peerIndex: 0, minutesAgo: 13, text: "See you at the cabin.", isInPartialDownload: false),
        OfflineItem(id: "zc", peerIndex: 1, minutesAgo: 102, text: "Heading out now.", isInPartialDownload: false),
        OfflineItem(id: "rc", peerIndex: 2, minutesAgo: 83, text: "Morning check-in.", isInPartialDownload: false),
    ]

    /// The messages a late-arrival scenario downloads from the relay at launch: Alice's two
    /// delayed messages (`off-late`, `off-info`), one with an unusable sender time
    /// (`off-received`), or one sent before midnight (`off-overnight`).
    public static func lateItems(for scenario: DemoScenario, now: Date, calendar: Calendar = .current) -> [InboundMessage] {
        let alice = offlinePeers[0].destination
        switch scenario {
        case .offLate, .offInfo:
            return offlineBatch.filter { $0.peerIndex == 0 }.map { $0.inboundMessage(now: now, route: .propagated, receivedAt: now) }
        case .offReceived:
            return [InboundMessage(
                messageHash: messageHash("unusable-time"),
                source: alice,
                sentAt: now.addingTimeInterval(3 * 24 * 3600),
                receivedAt: now,
                title: "",
                content: "Battery is low, heading back.",
                signature: .valid,
                route: .propagated
            )]
        case .offOvernight:
            return [InboundMessage(
                messageHash: messageHash("overnight"),
                source: alice,
                sentAt: calendar.startOfDay(for: now).addingTimeInterval(-10 * 60),
                receivedAt: now,
                title: "",
                content: "Camp is set up for the night.",
                signature: .valid,
                route: .propagated
            )]
        default:
            return []
        }
    }

    /// Fills a fresh store with what the scenario shows before the engine connects: the peers,
    /// the read conversations, and the time of the last successful check for messages.
    public static func seed(_ store: MessengerStore, for scenario: DemoScenario, now: Date) {
        guard scenario.usesOfflineNetwork else { return }
        for peer in offlinePeers {
            store.recordAnnouncement(peer.announcement(now: now))
        }
        let alice = offlinePeers[0].destination
        switch scenario {
        case _ where scenario.sendsOfflineMessage:
            let question = OfflineItem(
                id: "aq", peerIndex: 0, minutesAgo: 3, text: "How do I get in when I reach the cabin?", isInPartialDownload: false
            )
            store.addInbound(question.inboundMessage(now: now, route: .direct), read: true)
        case .composer:
            let first = OfflineItem(
                id: "d1", peerIndex: 0, minutesAgo: 29, text: "Did you get a chance to check the lower trail?", isInPartialDownload: false
            )
            store.addInbound(first.inboundMessage(now: now, route: .direct), read: true)
            let reply = UUID()
            let replyAt = now.addingTimeInterval(-25 * 60)
            store.addOutbound(id: reply, to: alice, text: "Yes, we just reached the cabin.", at: replyAt)
            store.updateOutbound(id: reply, status: .delivered(at: replyAt.addingTimeInterval(20)))
            let second = OfflineItem(
                id: "d2", peerIndex: 0, minutesAgo: 23, text: "Great. Can you send your field notes?", isInPartialDownload: false
            )
            store.addInbound(second.inboundMessage(now: now, route: .direct), read: true)
        case .offUnverified, .offUnverifiedInfo:
            seedUnverified(store, now: now)
        default:
            for item in offlineCached {
                store.addInbound(item.inboundMessage(now: now, route: .direct), read: true)
            }
        }
        if scenario == .offSyncNone || scenario == .offSyncFail {
            store.recordInboxSync(at: now.addingTimeInterval(-120))
        }
    }

    /// Alice's two unchecked messages of the signature boards: "The cabin is by the lake.",
    /// stored as by an earlier version without the data to check it (it shows "Couldn’t verify
    /// message" from launch), and "Message from my second device.", whose data is kept for a
    /// later check (it keeps "Waiting for sender identity").
    static func seedUnverified(_ store: MessengerStore, now: Date) {
        let alice = offlinePeers[0].destination
        let calendar = Calendar.current
        let older = calendar.date(bySettingHour: 16, minute: 20, second: 0, of: now.addingTimeInterval(-24 * 3600)) ?? now
        store.addInbound(InboundMessage(
            messageHash: messageHash("unverified"),
            source: alice,
            sentAt: older,
            receivedAt: older.addingTimeInterval(120),
            title: "",
            content: "The cabin is by the lake.",
            signature: .unknownSender,
            route: .direct
        ), read: true)
        let pendingHash = messageHash("unchecked")
        let pendingAt = now.addingTimeInterval(-6 * 60)
        store.addInbound(InboundMessage(
            messageHash: pendingHash,
            source: alice,
            sentAt: pendingAt,
            receivedAt: pendingAt.addingTimeInterval(5),
            title: "",
            content: "Message from my second device.",
            signature: .unknownSender,
            route: .direct
        ), read: true)
        store.applyAwaitingKeyChange(MessagesAwaitingKeyChange(added: [MessageAwaitingKey(
            messageHash: pendingHash, source: alice, receivedAt: pendingAt.addingTimeInterval(5), route: .direct,
            packed: Data(repeating: 0x01, count: 64)
        )], removed: []), at: now)
    }

    /// A 32-byte message hash made from a short id.
    static func messageHash(_ id: String) -> Data {
        let bytes = Data("demo-\(id)".utf8).prefix(32)
        return bytes + Data(repeating: 0, count: 32 - bytes.count)
    }

    // MARK: - Drafts

    /// The everyday draft of the composer board.
    public static let everydayDraft = "I’ll send my notes from the ridge."

    /// Field notes of exactly `bytes` UTF-8 bytes (at least 120), ending like the composer
    /// boards: "…The route to the cabin is clear."
    public static func fieldReport(bytes: Int) -> String {
        let section = "We followed the creek from the lower bridge and logged each turn. The map shows a side trail before the shelter. Both paths meet the ridge at the same overlook.\n\n"
        let ending = "The boards are dry and the west handrail is secure.\n\nWe marked the last turn on the map. The route to the cabin is clear."
        let prefixLength = max(0, bytes - ending.utf8.count - 2)
        var prefix = String(String(repeating: section, count: prefixLength / section.utf8.count + 1).prefix(prefixLength))
        if let lastSpace = prefix.lastIndex(of: " "), prefix.count == prefixLength {
            prefix = String(prefix[..<lastSpace])
        }
        prefix += String(repeating: " ", count: max(0, prefixLength - prefix.utf8.count))
        return prefix + "\n\n" + ending
    }

    /// The drafts of the composer boards, by name: `everyday`, `near` (80% of the limit),
    /// `warning` (95%), `exact` (the limit), `over` (42 characters over), and `over-one` (one
    /// joined emoji over, as on the large-text board).
    public static func draftSample(named name: String, limit: Int = MessageLimits.maximumContentLength) -> String? {
        switch name {
        case "everyday":
            return everydayDraft
        case "near":
            return fieldReport(bytes: ComposerMeter.visibleThreshold(limit: limit))
        case "warning":
            return fieldReport(bytes: ComposerMeter.warningThreshold(limit: limit))
        case "exact":
            return fieldReport(bytes: limit)
        case "over":
            return fieldReport(bytes: limit) + " I’ll send the last photo from the cabin 🏕️"
        case "over-one":
            return fieldReport(bytes: limit) + "👩🏽‍🚀"
        default:
            return nil
        }
    }
}

extension DemoNetwork.Peer {
    /// The peer's announce as the engine reports it, heard `heardSecondsAgo` before `now`.
    public func announcement(now: Date) -> PeerAnnouncement {
        PeerAnnouncement(
            destination: destination,
            displayName: name,
            identityHash: Data(repeating: destination[0], count: 16),
            heardAt: now.addingTimeInterval(-heardSecondsAgo),
            hops: hops,
            rawPacket: Data("mock-announce".utf8) + destination
        )
    }
}
#endif
