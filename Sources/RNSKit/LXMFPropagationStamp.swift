// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CryptoKit
import Foundation

/// Propagation stamps: the proof of work a sender attaches to a message it
/// deposits on an LXMF propagation node (`LXMF.LXStamper`, LXMF 1.3.2).
///
/// The stamp is 32 bytes (`LXStamper.STAMP_SIZE`), bound to the transient ID of
/// the message: SHA-256 of its `lxmf_data` (destination hash followed by the
/// encrypted message). Its work is SHA-256(work block | stamp), valued and
/// checked with the fractional costs of Reticulum 1.6 (`RNS.Stamps`, see `Stamp`).
///
/// LXMF 1.3.2 generates the stamp over the transient ID itself
/// (`WORKBLOCK_EXPAND_ROUNDS_PN = 0`). Nodes still accept stamps made over the
/// legacy work block of earlier versions: 1000 rounds of HKDF expansion of the
/// transient ID, 256 000 bytes (`WORKBLOCK_EXPAND_ROUNDS_PN_LEGACY`). The
/// validator here does what `LXStamper.validate_pn_stamp` does: the plain work
/// block first, then the legacy one.
public enum LXMFPropagationStamp {
    /// Length in bytes of a propagation stamp (`LXStamper.STAMP_SIZE`).
    public static let length = 32
    /// Expansion rounds of the work block of new stamps (`LXStamper.WORKBLOCK_EXPAND_ROUNDS_PN`).
    public static let expandRounds = 0
    /// Expansion rounds of the legacy work block (`LXStamper.WORKBLOCK_EXPAND_ROUNDS_PN_LEGACY`).
    public static let legacyExpandRounds = 1000
    /// Bytes of work block each expansion round adds (`RNS.Stamps.WORKBLOCK_EXPAND_CHUNK`).
    public static let workblockChunk = 256
    /// Overhead of a packed LXMF message (`LXMessage.LXMF_OVERHEAD`): two hashes,
    /// a signature, a timestamp, and the MessagePack structure.
    public static let lxmfOverhead = 112

    /// The work block of some material (`RNS.Stamps.stamp_workblock`).
    ///
    /// With zero rounds (or fewer) the work block is the material itself.
    /// Otherwise each round `n` appends 256 bytes of HKDF-SHA256 derived from
    /// the material, with SHA-256(material | msgpack(n)) as salt and no context.
    public static func workblock(material: Data, expandRounds: Int) -> Data {
        let material = Data(material)
        guard expandRounds > 0, !material.isEmpty else { return material }
        let key = SymmetricKey(data: material)
        var workblock = Data(capacity: expandRounds * workblockChunk)
        for round in 0 ..< expandRounds {
            // Small non-negative integers always encode.
            let counter = (try? MsgPack.encode(.int(Int64(round)))) ?? Data()
            let salt = RNSHash.full(material + counter)
            let chunk = HKDF<SHA256>.deriveKey(inputKeyMaterial: key, salt: salt, info: Data(), outputByteCount: workblockChunk)
            chunk.withUnsafeBytes { workblock.append(contentsOf: $0) }
        }
        return workblock
    }

    /// Value of a stamp over the plain work block of a transient ID, a multiple of 1/256.
    public static func value(transientID: Data, stamp: Data) -> Double {
        Stamp.value(material: Data(transientID), stamp: Data(stamp))
    }

    /// Generates a propagation stamp of at least `cost` for a transient ID, on
    /// every available core, as `LXMessage.get_propagation_stamp` does.
    ///
    /// The expected work is 2^cost hashes of 64 bytes: about 6 million at the
    /// default node cost of 22.5. See `Stamp.generate` for cancellation and priority.
    ///
    /// - Parameters:
    ///   - transientID: The 32-byte transient ID of the message (`LXMFPropagatedMessage.transientID`).
    ///   - cost: The cost the node requires (`LXMFPropagationNodeInfo.requiredStampCost`).
    ///   - workerCount: Number of parallel workers. Defaults to the number of active cores.
    ///   - priority: Priority of the workers.
    public static func generate(
        transientID: Data,
        cost: Double,
        workerCount: Int? = nil,
        priority: TaskPriority? = nil
    ) async throws -> Stamp.SearchResult {
        try await Stamp.generate(
            material: Data(transientID), cost: cost, length: length, workerCount: workerCount, priority: priority
        )
    }

    /// A stamped message that passed validation.
    public struct Validation: Sendable, Equatable {
        /// SHA-256 of `lxmfData`.
        public let transientID: Data
        /// The message without its stamp: destination hash followed by the encrypted message.
        public let lxmfData: Data
        /// The stamp.
        public let stamp: Data
        /// Value of the stamp over the work block that validated it.
        public let value: Double
        /// True when only the legacy expanded work block validated the stamp.
        public let usedLegacyWorkblock: Bool
    }

    /// Validates a stamped message (`lxmf_data | stamp`) against a cost, as a
    /// propagation node does (`LXStamper.validate_pn_stamp`).
    ///
    /// Data no longer than `lxmfOverhead + length` bytes is refused before the
    /// stamp is looked at. The data is untrusted and never makes this trap.
    ///
    /// - Parameters:
    ///   - stampedData: The message followed by its 32-byte stamp.
    ///   - minimumCost: The cost to satisfy; a node uses `minimumAcceptedStampCost`.
    ///   - allowLegacy: False to skip the legacy work block, which costs about a
    ///     millisecond to expand.
    /// - Returns: The parts of the message and the value of its stamp, or nil when the stamp is refused.
    public static func validate(stampedData: Data, minimumCost: Double, allowLegacy: Bool = true) -> Validation? {
        let data = Data(stampedData)
        guard data.count > lxmfOverhead + length else { return nil }
        let lxmfData = Data(data.prefix(data.count - length))
        let stamp = Data(data.suffix(length))
        let transientID = RNSHash.full(lxmfData)
        let target = Stamp.Target(cost: minimumCost)

        let digest = Stamp.digest(material: transientID, stamp: stamp)
        if target.accepts(digest: digest) {
            return Validation(
                transientID: transientID, lxmfData: lxmfData, stamp: stamp,
                value: Stamp.value(digest: digest) ?? 0, usedLegacyWorkblock: false
            )
        }
        guard allowLegacy else { return nil }
        let legacy = workblock(material: transientID, expandRounds: legacyExpandRounds)
        let legacyDigest = Stamp.digest(material: legacy, stamp: stamp)
        guard target.accepts(digest: legacyDigest) else { return nil }
        return Validation(
            transientID: transientID, lxmfData: lxmfData, stamp: stamp,
            value: Stamp.value(digest: legacyDigest) ?? 0, usedLegacyWorkblock: true
        )
    }
}
