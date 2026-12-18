// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// Everything heard so far from one destination.
struct AnnounceEntry: Identifiable, Equatable, Sendable {
    /// The most recent announce heard from the destination.
    let announce: Announce
    /// When the destination was heard for the first time.
    let firstHeard: Date
    /// When the destination was heard most recently.
    let lastHeard: Date
    /// How many announces arrived from the destination.
    let timesHeard: Int

    /// The destination hash, which identifies the entry.
    var id: Data { announce.destinationHash }

    /// Creates the entry for a destination heard for the first time.
    init(first announce: Announce, at date: Date) {
        self.announce = announce
        self.firstHeard = date
        self.lastHeard = date
        self.timesHeard = 1
    }

    /// Creates an entry from explicit values.
    private init(announce: Announce, firstHeard: Date, lastHeard: Date, timesHeard: Int) {
        self.announce = announce
        self.firstHeard = firstHeard
        self.lastHeard = lastHeard
        self.timesHeard = timesHeard
    }

    /// Returns the entry after another announce from the same destination.
    func updated(with announce: Announce, at date: Date) -> AnnounceEntry {
        AnnounceEntry(
            announce: announce,
            firstHeard: firstHeard,
            lastHeard: date,
            timesHeard: timesHeard + 1
        )
    }
}

/// Counters of the packets received during one connection.
struct PacketCounts: Equatable, Sendable {
    /// Every frame received, readable or not.
    var total = 0
    /// Data packets.
    var data = 0
    /// Announce packets, including the ones that could not be decoded.
    var announce = 0
    /// Link request packets.
    var linkRequest = 0
    /// Proof packets.
    var proof = 0
    /// Frames too short to be a packet.
    var unparseable = 0
    /// Packets protected by an interface access code, which cannot be read.
    var ifacProtected = 0
    /// Announce packets whose content could not be decoded.
    var malformedAnnounces = 0
}

/// Why the last connection attempt ended.
struct ConnectionFailure: Equatable, Sendable {
    /// Plain explanation for the user.
    let message: String
    /// Technical reason reported by the network layer, when there is one.
    let reason: String?
}

/// Navigation value that opens the detail of one destination.
struct AnnounceRoute: Hashable, Sendable {
    /// The destination to show.
    let destinationHash: Data
}
