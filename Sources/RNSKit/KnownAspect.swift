// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// Destination names (application name plus aspects) that this client can
/// recognize from the name hash carried by an announce.
public enum KnownAspect: String, Sendable, CaseIterable {
    /// LXMF message delivery destination of a user.
    case lxmfDelivery = "lxmf.delivery"
    /// LXMF propagation node.
    case lxmfPropagation = "lxmf.propagation"
    /// Node (`nomadnetwork.node`) that serves pages and files.
    case nomadNetworkNode = "nomadnetwork.node"
    /// LXST voice telephony destination.
    case lxstTelephony = "lxst.telephony"

    /// Name hashes of every known aspect, computed once.
    private static let byNameHash: [Data: KnownAspect] = {
        var table: [Data: KnownAspect] = [:]
        for aspect in allCases {
            table[RNSHash.nameHash(aspect.rawValue)] = aspect
        }
        return table
    }()

    /// The 10-byte name hash that announces of this aspect carry.
    public var nameHash: Data {
        RNSHash.nameHash(rawValue)
    }

    /// Finds the known aspect with the given name hash, if any.
    public init?(nameHash: Data) {
        guard let aspect = Self.byNameHash[Data(nameHash)] else { return nil }
        self = aspect
    }
}
