// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// Builds announce packets the way `RNS.Destination.announce` does.
///
/// Nothing here sends anything: the result is the raw packet, ready to be
/// framed and written to an interface.
///
/// The stamp of a destination depends only on its hash, its public key, and
/// its name hash. Generate it once with `generateStamp`, store it, and pass it
/// to every `build` call for that destination.
public enum AnnounceBuilder {
    public enum BuildError: Error, Equatable {
        /// The destination name is empty.
        case invalidName
        /// The stamp is not `Stamp.length` bytes long.
        case invalidStamp
        /// The random prefix is not 5 bytes long.
        case invalidRandomPrefix
        /// The packet would be longer than `maximumPacketLength`. The value is the length it would have.
        case tooLarge(Int)
    }

    /// Longest announce packet the reference emits: the Reticulum MTU of 500
    /// bytes minus the 16 bytes of the transport identifier that a transport
    /// node inserts when it rebroadcasts the announce (`RNS.Packet.pack`).
    public static let maximumPacketLength = 484
    /// Packet context of an announce sent in response to a path request (`RNS.Packet.PATH_RESPONSE`).
    public static let pathResponseContext: UInt8 = 0x0B
    /// Functionality flag of LXMF delivery announces: compressed messages are supported (`LXMF.SF_COMPRESSION`).
    static let lxmfCompressionFlag: Int64 = 0

    /// The bytes that the stamp of a destination is bound to: destination
    /// hash, public key, and name hash (`RNS.Destination.stamp_material`).
    public static func stampMaterial(identity: Identity, fullName: String) -> Data {
        identity.destinationHash(fullName: fullName) + identity.publicKey + RNSHash.nameHash(fullName)
    }

    /// Generates the stamp of a destination on every available core.
    ///
    /// See `Stamp.generate` for how the work is scheduled and cancelled. At the
    /// default value the search takes a second or so on a recent phone and can
    /// take several times longer when unlucky, so run it in the background and
    /// keep the result: the stamp stays valid for as long as the identity lives.
    ///
    /// - Parameters:
    ///   - identity: The identity that owns the destination.
    ///   - fullName: Full name of the destination, for example "lxmf.delivery".
    ///   - value: The cost the stamp must satisfy. The reference generates stamps of
    ///     `Stamp.defaultDestinationValue`, above the `Stamp.defaultDestinationCost`
    ///     that nodes require, so that stricter nodes accept them too.
    ///   - workerCount: Number of parallel workers. Defaults to the number of active cores.
    ///   - priority: Priority of the workers. Defaults to the priority of the caller.
    public static func generateStamp(
        identity: Identity,
        fullName: String,
        value: Double = Stamp.defaultDestinationValue,
        workerCount: Int? = nil,
        priority: TaskPriority? = nil
    ) async throws -> Stamp.SearchResult {
        try await Stamp.generate(
            material: stampMaterial(identity: identity, fullName: fullName),
            cost: value,
            length: Stamp.length,
            workerCount: workerCount,
            priority: priority
        )
    }

    /// The 18-byte trailer that carries a destination stamp at the end of the
    /// application data of an announce.
    ///
    /// - Parameters:
    ///   - stamp: The stamp, `Stamp.length` bytes.
    ///   - linkCost: Stamp cost that the destination requires on link requests,
    ///     rounded to 1/256 and clamped to `0...Stamp.costCap`. Zero means no stamp is required.
    ///   - flags: Reserved flags byte. The reference writes zero.
    /// - Returns: The trailer, or nil when the stamp has the wrong length.
    public static func stampTrailer(
        stamp: Data,
        linkCost: Double = Stamp.defaultLinkRequestCost,
        flags: UInt8 = 0
    ) -> Data? {
        guard stamp.count == Stamp.length else { return nil }
        let cost = Stamp.fixedPoint(cost: linkCost)
        var trailer = Data([Stamp.extensionMarker, flags])
        trailer.append(stamp)
        // Fraction first, then the integer part with the reserved top bit clear.
        trailer.append(UInt8(truncatingIfNeeded: cost))
        trailer.append(UInt8(truncatingIfNeeded: cost >> Stamp.fixedPointBits) & 0x7F)
        return trailer
    }

    /// Application data of an `lxmf.delivery` announce, as LXMF 1.3.2 builds it
    /// (`LXMF.LXMRouter.get_announce_app_data`): a MessagePack array of the
    /// display name, the stamp cost rounded up to an integer, the supported
    /// functionality, and the exact stamp cost.
    ///
    /// A public status takes the place of the exact stamp cost. LXMF 1.3.2 then reads the rounded
    /// cost (`LXMF.stamp_cost_from_app_data`), so a cost still counts, rounded up.
    ///
    /// - Parameters:
    ///   - displayName: Name shown to other users, or nil for none.
    ///   - stampCost: Stamp cost required on incoming messages, or nil for none.
    ///     Costs outside the open range from 0 to `Stamp.costCap` are left out, as LXMF does.
    ///   - publicStatus: The owner's public status, or its clear (see `PublicStatusExtension`).
    ///     With `.absent` the data is that of LXMF.
    public static func lxmfDeliveryAppData(
        displayName: String?, stampCost: Double? = nil, publicStatus: PublicStatusExtension = .absent
    ) -> Data {
        let name: MsgPackValue = displayName.map { .binary(Data($0.utf8)) } ?? .null
        var exactCost: MsgPackValue = .null
        var integerCost: MsgPackValue = .null
        if let stampCost, stampCost > 0, stampCost < Stamp.costCap {
            let quantized = Stamp.quantize(stampCost)
            exactCost = .double(quantized)
            // LXMF leaves the integer out when the quantized cost is zero.
            if quantized != 0 {
                integerCost = .int(Int64(quantized.rounded(.up)))
            }
        }
        let last = publicStatus.appDataElement ?? exactCost
        let fields: MsgPackValue = .array([name, integerCost, .array([.int(lxmfCompressionFlag)]), last])
        // Four small elements never reach the size at which encoding fails.
        return (try? MsgPack.encode(fields)) ?? Data()
    }

    /// Builds a complete, signed announce packet for a destination.
    ///
    /// The payload is laid out as in `RNS.Destination._announce`, without a ratchet:
    ///
    ///     publicKey (64) | nameHash (10) | randomHash (10) | signature (64) | appData | stamp trailer (18)
    ///
    /// The signature covers the destination hash followed by everything above
    /// except the signature itself, so it covers the stamp trailer too.
    ///
    /// - Parameters:
    ///   - identity: The identity that owns the destination and signs the announce.
    ///   - fullName: Full name of the destination, for example "lxmf.delivery".
    ///   - appData: Application data, or nil for none.
    ///   - stamp: The stamp of the destination from `generateStamp`, or nil to
    ///     build an announce without a stamp, which current nodes drop.
    ///   - linkCost: Stamp cost required on link requests, announced next to the stamp.
    ///   - emitted: Emission time written into the announce.
    ///   - randomPrefix: The 5 random bytes in front of the emission time. Random when nil.
    ///   - pathResponse: True to mark the announce as a response to a path request.
    /// - Returns: The raw packet.
    public static func build(
        identity: Identity,
        fullName: String,
        appData: Data? = nil,
        stamp: Data?,
        linkCost: Double = Stamp.defaultLinkRequestCost,
        emitted: Date = Date(),
        randomPrefix: Data? = nil,
        pathResponse: Bool = false
    ) throws -> Data {
        guard !fullName.isEmpty else { throw BuildError.invalidName }

        var fullAppData = appData.map { Data($0) } ?? Data()
        if let stamp {
            guard let trailer = stampTrailer(stamp: stamp, linkCost: linkCost) else { throw BuildError.invalidStamp }
            fullAppData.append(trailer)
        }

        var randomHash: Data
        if let randomPrefix {
            guard randomPrefix.count == 5 else { throw BuildError.invalidRandomPrefix }
            randomHash = Data(randomPrefix)
        } else {
            var generator = SystemRandomNumberGenerator()
            randomHash = Data((0 ..< 5).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
        }
        let seconds = UInt64(min(max(emitted.timeIntervalSince1970, 0), 1_099_511_627_775))
        for shift in stride(from: 32, through: 0, by: -8) {
            randomHash.append(UInt8(truncatingIfNeeded: seconds >> UInt64(shift)))
        }

        let destinationHash = identity.destinationHash(fullName: fullName)
        let nameHash = RNSHash.nameHash(fullName)
        let signedData = destinationHash + identity.publicKey + nameHash + randomHash + fullAppData
        let signature = try identity.sign(signedData)

        // HEADER_1, no context flag, broadcast, SINGLE destination, ANNOUNCE packet, zero hops.
        var packet = Data([0x01, 0x00])
        packet.append(destinationHash)
        packet.append(pathResponse ? pathResponseContext : 0x00)
        packet.append(identity.publicKey)
        packet.append(nameHash)
        packet.append(randomHash)
        packet.append(signature)
        packet.append(fullAppData)
        guard packet.count <= maximumPacketLength else { throw BuildError.tooLarge(packet.count) }
        return packet
    }
}
