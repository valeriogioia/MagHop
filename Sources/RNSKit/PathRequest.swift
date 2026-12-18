// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// A path request: the packet a node broadcasts to ask the network for a
/// route to a destination.
///
/// A path request is a DATA packet to the PLAIN destination
/// `rnstransport.path.request`. From Reticulum 1.6 its payload is 64 bytes
/// (`RNS.Transport.request_path` and `RNS.Transport.parse_path_request`):
///
///     destinationHash (16) | transportID (16) | tag (16) | 0xC1 | flags (1) | stamp (14)
///
/// The work of the stamp is SHA-256(destinationHash | tag | stamp). Nodes that
/// enforce stamps, which is the default, drop path requests whose stamp does
/// not satisfy their path request cost (`Stamp.defaultPathRequestCost`), and
/// drop the unstamped formats of older versions (48 and 32 bytes) altogether.
public struct PathRequest: Sendable, Equatable {
    /// Hash of the destination `rnstransport.path.request`, which every path request is addressed to.
    public static let controlDestinationHash = RNSHash.truncated(RNSHash.nameHash("rnstransport.path.request"))
    /// Payload length of a stamped path request (`RNS.Transport.PR_STAMPED_LENGTH`).
    public static let stampedLength = 64
    /// Payload length of the unstamped format of Reticulum before 1.6 (`RNS.Transport.PR_LENGTH`).
    public static let unstampedLength = 48
    /// Payload length of the oldest format, without a transport identifier (`RNS.Transport.PR_LEGACY_LENGTH`).
    public static let legacyLength = 32
    /// Flags byte that a stamp-aware node writes, with a stamp of zeros, when
    /// it relays a path request that arrived without a stamp.
    public static let relayedUnstampedFlags: UInt8 = 0xFF

    /// Hash of the destination a path is requested for (16 bytes).
    public let destinationHash: Data
    /// Identity hash of the transport instance of the requester (16 bytes). Nil in the oldest format.
    public let transportID: Data?
    /// Random tag that makes the request unique (16 bytes).
    public let tag: Data
    /// Flags byte of the stamp extension. Nil when the request carries no extension.
    public let extensionFlags: UInt8?
    /// The stamp (14 bytes). Nil when the request carries no extension, or one
    /// that does not start with the marker byte.
    public let stamp: Data?

    /// Parses the payload of a path request.
    ///
    /// Accepts the three payload lengths that the reference accepts (64, 48,
    /// and 32 bytes) and returns nil for anything else.
    public init?(data input: Data) {
        let data = Data(input)
        let hashLength = RNSHash.truncatedLength
        switch data.count {
        case Self.stampedLength:
            destinationHash = data.slice(0, hashLength)
            transportID = data.slice(hashLength, hashLength)
            tag = data.slice(hashLength * 2, hashLength)
            let marker = data[hashLength * 3]
            extensionFlags = data[hashLength * 3 + 1]
            stamp = marker == Stamp.extensionMarker ? data.slice(hashLength * 3 + 2, Stamp.length) : nil
        case Self.unstampedLength:
            destinationHash = data.slice(0, hashLength)
            transportID = data.slice(hashLength, hashLength)
            tag = data.slice(hashLength * 2, hashLength)
            extensionFlags = nil
            stamp = nil
        case Self.legacyLength:
            destinationHash = data.slice(0, hashLength)
            transportID = nil
            tag = data.slice(hashLength, hashLength)
            extensionFlags = nil
            stamp = nil
        default:
            return nil
        }
    }

    /// The bytes the stamp of this request is bound to.
    public var stampMaterial: Data {
        Self.stampMaterial(destinationHash: destinationHash, tag: tag)
    }

    /// Value of the stamp as the reference computes it, or nil when there is no stamp.
    public var stampValue: Double? {
        stamp.map { Stamp.value(material: stampMaterial, stamp: $0) }
    }

    /// True when the request carries a stamp that satisfies `cost`
    /// (`RNS.Transport.validate_pr_stamp`).
    public func stampSatisfies(cost: Double = Stamp.defaultPathRequestCost) -> Bool {
        guard let stamp, stamp.count == Stamp.length else { return false }
        return Stamp.isValid(stamp: stamp, cost: cost, material: stampMaterial)
    }

    /// True when a Reticulum 1.6.2 node with default settings processes this
    /// request instead of dropping it.
    public var isAcceptedByDefaultNode: Bool {
        stampSatisfies(cost: Stamp.defaultPathRequestCost)
    }

    /// The bytes that the stamp of a path request is bound to: the requested
    /// destination hash and the tag (`RNS.Transport.pr_stamp_material`).
    public static func stampMaterial(destinationHash: Data, tag: Data) -> Data {
        destinationHash + tag
    }

    /// Generates the stamp of a path request.
    ///
    /// At the default value this takes a few milliseconds. See `Stamp.generate`
    /// for how the work is scheduled and cancelled.
    ///
    /// - Parameters:
    ///   - destinationHash: Hash of the destination a path is requested for.
    ///   - tag: The tag of the request.
    ///   - value: The cost the stamp must satisfy.
    ///   - workerCount: Number of parallel workers. Defaults to the number of active cores.
    ///   - priority: Priority of the workers. Defaults to the priority of the caller.
    public static func generateStamp(
        destinationHash: Data,
        tag: Data,
        value: Double = Stamp.defaultPathRequestValue,
        workerCount: Int? = nil,
        priority: TaskPriority? = nil
    ) async throws -> Stamp.SearchResult {
        try await Stamp.generate(
            material: stampMaterial(destinationHash: destinationHash, tag: tag),
            cost: value,
            length: Stamp.length,
            workerCount: workerCount,
            priority: priority
        )
    }

    /// Builds the payload of a stamped path request.
    ///
    /// - Parameters:
    ///   - destinationHash: Hash of the destination a path is requested for (16 bytes).
    ///   - transportID: Identity hash of the transport instance of the requester (16 bytes).
    ///   - tag: Random tag of the request (16 bytes).
    ///   - stamp: The stamp from `generateStamp` (14 bytes).
    /// - Returns: The 64-byte payload, or nil when an argument has the wrong length.
    public static func data(destinationHash: Data, transportID: Data, tag: Data, stamp: Data) -> Data? {
        let hashLength = RNSHash.truncatedLength
        guard destinationHash.count == hashLength, transportID.count == hashLength, tag.count == hashLength,
              stamp.count == Stamp.length else { return nil }
        var data = Data(capacity: stampedLength)
        data.append(destinationHash)
        data.append(transportID)
        data.append(tag)
        data.append(Stamp.extensionMarker)
        data.append(0x00)
        data.append(stamp)
        return data
    }

    /// Builds the raw packet of a stamped path request.
    ///
    /// The arguments are those of `data(destinationHash:transportID:tag:stamp:)`.
    /// Returns nil when an argument has the wrong length.
    public static func packet(destinationHash: Data, transportID: Data, tag: Data, stamp: Data) -> Data? {
        guard let data = data(destinationHash: destinationHash, transportID: transportID, tag: tag, stamp: stamp) else {
            return nil
        }
        // HEADER_1, no context flag, broadcast, PLAIN destination, DATA packet, zero hops, no context.
        var packet = Data([0x08, 0x00])
        packet.append(controlDestinationHash)
        packet.append(0x00)
        packet.append(data)
        return packet
    }
}
