// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// A local list of LXMF sources whose messages are refused before they are accepted.
///
/// The filter reads only the source hash of a packed LXMF message: the 16 bytes after the
/// 16-byte destination hash (`destination | source | signature | payload`, the layout of
/// `LXMF.LXMessage.packed`). Every delivery route hands the receiver this layout: a link data
/// packet or resource carries it as is, and an opportunistic or propagated message has its
/// destination put back in front (`LXMFOpportunisticReceive.Opened.lxmfData`).
///
/// A refused message is dropped before it is proved, parsed or reported, so its sender gets no
/// proof and nothing else: the filter never makes a packet of its own. Nothing about the list is
/// ever sent on the network.
public struct LXMFSourceFilter: Sendable, Equatable {
    /// Length of an LXMF source or destination hash.
    public static let hashLength = 16

    /// The refused `lxmf.delivery` source hashes (16 bytes each).
    public private(set) var blockedSources: Set<Data>

    /// Creates a filter refusing `blockedSources`; entries that are not 16 bytes long are ignored.
    public init(blockedSources: Set<Data> = []) {
        self.blockedSources = Set(blockedSources.filter { $0.count == Self.hashLength }.map { Data($0) })
    }

    /// Whether the filter refuses nothing.
    public var isEmpty: Bool {
        blockedSources.isEmpty
    }

    /// The source hash of a packed LXMF message (`destination | source | …`), or nil when the
    /// data is too short to hold one. Never reads past the end of `lxmfData`.
    public static func sourceHash(ofPacked lxmfData: Data) -> Data? {
        guard lxmfData.count >= 2 * hashLength else { return nil }
        let start = lxmfData.startIndex + hashLength
        return Data(lxmfData[start..<(start + hashLength)])
    }

    /// Whether `source` is refused.
    public func refuses(source: Data) -> Bool {
        !blockedSources.isEmpty && blockedSources.contains(source)
    }

    /// Whether a packed LXMF message comes from a refused source. Data too short to name a
    /// source is not refused here: the LXMF parser drops it as malformed.
    public func refuses(packed lxmfData: Data) -> Bool {
        guard !blockedSources.isEmpty, let source = Self.sourceHash(ofPacked: lxmfData) else { return false }
        return blockedSources.contains(source)
    }
}
