// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// Which contacts the engine asks about on its own after a connect (`ContactPathPreparing`).
///
/// A server sees every address we ask for. So only what the user wrote counts, never what they
/// received: nobody gets on the list by writing to the user, and no stranger's message changes it.
enum ContactPathRanking {
    /// How far back the messages count.
    static let period: TimeInterval = 7 * 24 * 3600

    /// What the user wrote to one contact.
    struct Entry: Equatable {
        /// The contact.
        let destination: Data
        /// When the user wrote each message.
        let writtenAt: [Date]
    }

    /// The contacts the user wrote to most recently and most often within `period` before `now`, at
    /// most `limit`. The two orders take turns, the most recent first, so that neither a new contact
    /// nor a frequent one is left out.
    static func contacts(_ entries: [Entry], now: Date, limit: Int = ContactPathLimits.maximumContacts) -> [Data] {
        let start = now.addingTimeInterval(-period)
        let written = entries.compactMap { entry -> (destination: Data, latest: Date, count: Int)? in
            let dates = entry.writtenAt.filter { $0 > start && $0 <= now }
            return dates.max().map { (entry.destination, $0, dates.count) }
        }
        let recent = written.sorted { ($0.latest, $0.count, $0.destination.hex) > ($1.latest, $1.count, $1.destination.hex) }
        let frequent = written.sorted { ($0.count, $0.latest, $0.destination.hex) > ($1.count, $1.latest, $1.destination.hex) }
        var chosen: [Data] = []
        for candidate in zip(recent, frequent).flatMap({ [$0.destination, $1.destination] })
            where chosen.count < limit && !chosen.contains(candidate) {
            chosen.append(candidate)
        }
        return chosen
    }
}

extension MessengerModel {
    /// The contacts whose paths the engine may ask for on its own, in order: conversations in which
    /// the user wrote lately, without blocked ones.
    var contactPathCandidates: [Data] {
        let time = now()
        let start = time.addingTimeInterval(-ContactPathRanking.period)
        let entries = peers.compactMap { peer -> ContactPathRanking.Entry? in
            guard let last = peer.lastMessageAt, last > start, isContactPathCandidate(peer.destination) else { return nil }
            let written = messages(with: peer.destination).filter { $0.direction == .outbound }.map(\.date)
            return ContactPathRanking.Entry(destination: peer.destination, writtenAt: written)
        }
        return ContactPathRanking.contacts(entries, now: time)
    }

    /// The conversation on screen, when the user wrote in it and it is not blocked.
    var openContactPathCandidate: Data? {
        guard let open = activeConversation, isContactPathCandidate(open),
              messages(with: open).contains(where: { $0.direction == .outbound }) else { return nil }
        return open
    }

    /// Whether `destination` is neither blocked nor our own address.
    private func isContactPathCandidate(_ destination: Data) -> Bool {
        destination != ownDestination && !isBlocked(destination)
    }

    /// Hands the engine the contacts whose paths it may ask for, and none outside the foreground.
    /// Called on a connect, on a return to the app, and when the conversation on screen changes;
    /// several calls in a row count as one.
    func shareContactPathNeeds() {
        guard !isSharingContactPathNeeds, let engine = engine as? any ContactPathPreparing else { return }
        isSharingContactPathNeeds = true
        Task {
            isSharingContactPathNeeds = false
            let isActive = isInForeground && identityDeletion.isIdentityActive
            await engine.prepareContactPaths(
                recent: isActive ? contactPathCandidates : [], open: isActive ? openContactPathCandidate : nil
            )
        }
    }
}
