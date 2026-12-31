// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// A signed, stamped `lxmf.delivery` announce, checked the way a default node
/// would check it before it is sent anywhere.
///
/// Nothing here sends anything. Make one with `prepare` (from a stamp you
/// already have) or `generate` (which searches for a new stamp first), then
/// hand `packet` to `TCPClientInterface.send(packet:)`.
public struct LXMFDeliveryAnnounce: Sendable, Equatable {
    /// Why an announce was not prepared.
    public enum PreparationError: Error, Sendable, Equatable {
        /// The packet that was built does not parse as an announce. Carries a readable reason.
        case unparseable(String)
        /// The signature or the destination hash does not verify.
        case invalid
        /// The parsed announce is not the one that was asked for: another
        /// destination, aspect, display name, public status, header, or hop count.
        case mismatch(String)
        /// A node with default settings would drop the announce because its stamp
        /// is missing or worth less than `Stamp.defaultDestinationCost`.
        /// Carries the value of the stamp, or nil when there is none.
        case stampTooWeak(value: Double?)
    }

    /// Full name of the destination that the announce is for.
    public static let fullName = KnownAspect.lxmfDelivery.rawValue

    /// The raw packet, without framing.
    public let packet: Data
    /// The announce as this library parses it back from `packet`.
    public let announce: Announce
    /// Hash of the identity that signed the announce.
    public let identityHash: Data
    /// Hash of the `lxmf.delivery` destination of the identity.
    public let destinationHash: Data
    /// Value of the stamp carried by the announce.
    public let stampValue: Double

    /// Builds the announce from a stamp that was already generated for the
    /// `lxmf.delivery` destination of `identity`, then parses it back and checks it.
    ///
    /// The announce is returned only when the parsed packet is a HEADER_1
    /// announce with zero hops for the expected destination, with a valid
    /// signature and destination hash, the expected display name, and a stamp
    /// that a Reticulum 1.6.2 node with default settings accepts
    /// (`Announce.isAcceptedByDefaultNode`).
    ///
    /// - Parameters:
    ///   - identity: The identity that owns the destination and signs the announce.
    ///   - displayName: The display name to announce, or nil for none.
    ///   - stamp: The stamp of the destination, `Stamp.length` bytes.
    ///   - stampCost: Stamp cost that the destination requires on incoming
    ///     LXMF messages, or nil for none (see `AnnounceBuilder.lxmfDeliveryAppData`).
    ///   - linkCost: Stamp cost that the destination requires on link requests,
    ///     announced next to the stamp. LXMF 1.3.2 announces
    ///     `LXMRouter.DELIVERY_LINK_COST` (3.25); the default keeps the 12.5 of earlier versions of this library.
    ///   - emitted: Emission time written into the announce.
    ///   - pathResponse: True to mark the announce as the answer to a path request.
    ///   - publicStatus: The owner's public status, or its clear; `.absent` for none.
    /// - Throws: `AnnounceBuilder.BuildError` when the packet cannot be built,
    ///   `PreparationError` when it fails a check.
    public static func prepare(
        identity: Identity,
        displayName: String?,
        stamp: Data,
        stampCost: Double? = nil,
        linkCost: Double = Stamp.defaultLinkRequestCost,
        emitted: Date = Date(),
        pathResponse: Bool = false,
        publicStatus: PublicStatusExtension = .absent
    ) throws -> LXMFDeliveryAnnounce {
        let appData = AnnounceBuilder.lxmfDeliveryAppData(displayName: displayName, stampCost: stampCost, publicStatus: publicStatus)
        let raw = try AnnounceBuilder.build(
            identity: identity, fullName: fullName, appData: appData, stamp: stamp, linkCost: linkCost, emitted: emitted,
            pathResponse: pathResponse
        )
        let announce = try check(raw, identity: identity, displayName: displayName)
        guard announce.announce.destinationStamp?.linkCost == Stamp.quantize(linkCost) else {
            throw PreparationError.mismatch("link cost")
        }
        guard announce.announce.publicStatus == publicStatus else {
            throw PreparationError.mismatch("public status")
        }
        return announce
    }

    /// Generates a stamp of at least `value` for the `lxmf.delivery`
    /// destination of `identity`, then builds and checks the announce as `prepare` does.
    ///
    /// The search takes about a second at the default value with optimised
    /// code and can take much longer in a debug build or when unlucky.
    ///
    /// - Parameters:
    ///   - identity: The identity that owns the destination and signs the announce.
    ///   - displayName: The display name to announce, or nil for none.
    ///   - value: The value the stamp must reach. Below `Stamp.defaultDestinationCost`
    ///     the announce is almost always refused with `PreparationError.stampTooWeak`.
    ///   - stampCost: Stamp cost required on incoming LXMF messages, or nil for none.
    ///   - linkCost: Stamp cost required on link requests (see `prepare`).
    ///   - emitted: Emission time written into the announce.
    /// - Returns: The checked announce and the result of the stamp search.
    public static func generate(
        identity: Identity,
        displayName: String?,
        value: Double = Stamp.defaultDestinationValue,
        stampCost: Double? = nil,
        linkCost: Double = Stamp.defaultLinkRequestCost,
        emitted: Date = Date()
    ) async throws -> (announce: LXMFDeliveryAnnounce, search: Stamp.SearchResult) {
        let search = try await AnnounceBuilder.generateStamp(identity: identity, fullName: fullName, value: value)
        let announce = try prepare(
            identity: identity, displayName: displayName, stamp: search.stamp, stampCost: stampCost, linkCost: linkCost,
            emitted: emitted
        )
        return (announce, search)
    }

    /// Parses a freshly built packet and runs every check of `prepare`.
    private static func check(_ raw: Data, identity: Identity, displayName: String?) throws -> LXMFDeliveryAnnounce {
        let packet: Packet
        let announce: Announce
        do {
            packet = try Packet(raw: raw)
            announce = try Announce(packet: packet)
        } catch {
            throw PreparationError.unparseable(String(describing: error))
        }
        guard announce.isValid else { throw PreparationError.invalid }

        let destinationHash = identity.destinationHash(fullName: fullName)
        guard packet.headerType == .header1, packet.hops == 0, packet.transportID == nil else {
            throw PreparationError.mismatch("not a HEADER_1 packet with zero hops")
        }
        guard announce.destinationHash == destinationHash, announce.publicKey == identity.publicKey else {
            throw PreparationError.mismatch("destination hash or public key")
        }
        guard announce.aspect == .lxmfDelivery else {
            throw PreparationError.mismatch("aspect")
        }
        guard announce.displayName == displayName.flatMap(Announce.sanitize) else {
            throw PreparationError.mismatch("display name")
        }
        guard announce.isAcceptedByDefaultNode, let value = announce.stampValue else {
            throw PreparationError.stampTooWeak(value: announce.stampValue)
        }
        return LXMFDeliveryAnnounce(
            packet: raw,
            announce: announce,
            identityHash: identity.hash,
            destinationHash: destinationHash,
            stampValue: value
        )
    }
}
