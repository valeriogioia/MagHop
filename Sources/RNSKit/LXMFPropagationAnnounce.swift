// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// What an LXMF propagation node announces about itself: the application data
/// of an `lxmf.propagation` announce, as LXMF 1.3.2 writes and reads it.
///
/// LXMF 1.3.2 (`LXMRouter.get_propagation_node_app_data`) announces the
/// MessagePack array:
///
///     0: False                       legacy propagation support, always False
///     1: timebase                    the node's clock, integer seconds
///     2: node state                  True when the node accepts messages from anyone
///     3: per-transfer limit          kilobytes (1000 bytes) per message
///     4: per-sync limit              kilobytes per incoming sync or resource
///     5: [cost, flexibility, peering cost], rounded up to integers
///     6: metadata map                0x00 version, 0x01 name (bytes), 0xFE implementation name
///     7: [cost, flexibility, peering cost], fractional (transitional, from LXMF 1.3)
///
/// Nodes before the transitional element 7 send the first seven elements, with
/// the costs in element 5. Reading follows `LXMF.pn_announce_data_is_valid` and
/// `LXMFPropagationAnnounceHandler`: the costs come from element 7 when there is
/// one, from element 5 otherwise.
///
/// The data comes from the network and is untrusted. Parsing never traps. It
/// is slightly stricter than the reference in three places, all of which only
/// refuse data no real node sends: numbers written as text are refused (the
/// reference would parse `"16"`), the costs must be finite numbers rather than
/// booleans (the reference validator accepts them, but its sender then finds
/// no usable cost), and the data must be an array (the reference would also
/// index a map with integer keys).
public struct LXMFPropagationNodeInfo: Sendable, Equatable {
    /// Why application data was refused.
    public enum ParseError: Error, Sendable, Equatable {
        /// The data is not MessagePack.
        case notMsgPack
        /// The data is not a MessagePack array.
        case notAnArray
        /// The array has fewer than `minimumFieldCount` elements. Carries the count.
        /// Announces of LXMF versions before 0.9 look like this.
        case tooFewFields(Int)
        /// Element 1 is not a number.
        case invalidTimebase
        /// Element 2 is neither true nor false.
        case invalidNodeState
        /// Element 3 is not a number.
        case invalidTransferLimit
        /// Element 4 is not a number.
        case invalidSyncLimit
        /// Element 5 is not an array of at least three numbers.
        case invalidStampCosts
        /// Element 6 is not a map.
        case invalidMetadata
        /// The metadata has no implementation name (key 0xFE).
        case missingImplementationName
        /// The metadata has no version (key 0x00).
        case missingVersion
        /// Element 7 is present but not an array of at least three numbers.
        case invalidFractionalStampCosts
        /// The costs in use are not finite numbers (booleans, infinities, or not-a-number).
        case unusableStampCosts
    }

    /// Fewest elements of valid application data.
    public static let minimumFieldCount = 7
    /// Metadata key of the version string (`LXMF.PN_META_VERSION`).
    public static let metadataVersionKey: Int64 = 0x00
    /// Metadata key of the node name, UTF-8 bytes (`LXMF.PN_META_NAME`).
    public static let metadataNameKey: Int64 = 0x01
    /// Metadata key of the implementation name, for example `lxmd` (`LXMF.PN_META_IMPL_NAME`).
    public static let metadataImplementationNameKey: Int64 = 0xFE
    /// Bytes a node adds to the size of each message when it checks the
    /// per-transfer limit (`per_message_overhead` in `LXMPeer.sync`).
    public static let perMessageOverhead = 16
    /// Bytes a node allows for the structure around the messages of one transfer
    /// (`cumulative_size` in `LXMRouter.message_get_request` and `LXMPeer.sync`).
    public static let transferStructureOverhead = 24
    /// Default stamp cost of an LXMF 1.3.2 node (`LXMRouter.PROPAGATION_COST`).
    public static let defaultStampCost = 22.5
    /// Lowest stamp cost an LXMF 1.3.2 node can be configured with (`LXMRouter.PROPAGATION_COST_MIN`).
    public static let minimumConfigurableStampCost = 13.0
    /// Default per-transfer limit of an LXMF 1.3.2 node, kilobytes (`LXMRouter.PROPAGATION_LIMIT`).
    public static let defaultTransferLimit: Int64 = 256

    /// The node's clock when it announced, seconds since the Unix epoch.
    public let timebase: Int64
    /// True when the node accepts messages from clients (`node_state`). False
    /// when propagation is off or the node only takes messages from its static peers.
    public let isEnabled: Bool
    /// Largest message the node stores and passes on, in kilobytes of 1000 bytes. May be negative.
    public let transferLimit: Int64
    /// Largest incoming transfer the node accepts, in kilobytes of 1000 bytes. May be negative.
    public let syncLimit: Int64
    /// Stamp cost the node asks for, as announced. Possibly fractional.
    public let stampCost: Double
    /// How far below `stampCost` the node still accepts a stamp.
    public let stampCostFlexibility: Double
    /// Cost of the key other nodes need to peer with this one.
    public let peeringCost: Double
    /// True when the costs were read from the fractional element 7.
    public let hasFractionalStampCosts: Bool
    /// Number of elements of the application data.
    public let fieldCount: Int
    /// Name of the node, sanitized for display, or nil when it announces none.
    public let name: String?
    /// Implementation name, for example `lxmd`, when it is a string.
    public let implementationName: String?
    /// Implementation version, for example `1.3.2`, when it is a string.
    public let version: String?
    /// The complete metadata map, as received.
    public let metadata: [MsgPackPair]

    /// The stamp cost a sender generates for this node, clamped to `0...Stamp.costCap`
    /// as `LXMRouter.get_outbound_propagation_cost` does.
    public var requiredStampCost: Double {
        min(max(stampCost, 0), Stamp.costCap)
    }

    /// The lowest stamp cost the node accepts on a deposit:
    /// `max(0, cost - flexibility)` (`LXMRouter.propagation_packet`).
    public var minimumAcceptedStampCost: Double {
        max(0, stampCost - stampCostFlexibility)
    }

    /// True when the node stores and passes on a message whose stamped
    /// `lxmf_data` is `messageSize` bytes long.
    ///
    /// A node drops a message whose size plus `perMessageOverhead` exceeds the
    /// per-transfer limit when it syncs to its peers (`LXMPeer.sync`), and
    /// refuses a deposit larger than its per-sync limit (`propagation_resource_advertised`).
    public func accepts(messageSize: Int) -> Bool {
        guard messageSize >= 0 else { return false }
        let size = Int64(messageSize)
        return Self.fits(size + Int64(Self.perMessageOverhead), limit: transferLimit)
            && Self.fits(size + Int64(Self.transferStructureOverhead), limit: syncLimit)
    }

    /// True when `bytes` is not above `limit` kilobytes, without overflowing.
    private static func fits(_ bytes: Int64, limit: Int64) -> Bool {
        let (scaled, overflow) = limit.multipliedReportingOverflow(by: 1000)
        if overflow { return limit > 0 }
        return bytes <= scaled
    }

    /// True when `LXMF.pn_announce_data_is_valid` would accept the data and the costs are usable.
    public static func isValid(appData: Data) -> Bool {
        (try? LXMFPropagationNodeInfo(appData: appData)) != nil
    }

    /// Parses the application data of an `lxmf.propagation` announce, without
    /// the destination stamp (`Announce.appDataWithoutStamp`). Bytes after the
    /// MessagePack array are ignored, as the reference ignores them.
    public init(appData: Data) throws(ParseError) {
        let value: MsgPackValue
        do {
            value = try MsgPack.decode(Data(appData))
        } catch {
            throw .notMsgPack
        }
        try self.init(value: value)
    }

    /// Reads decoded application data. See `init(appData:)`.
    public init(value: MsgPackValue) throws(ParseError) {
        guard let fields = value.arrayValue else { throw .notAnArray }
        guard fields.count >= Self.minimumFieldCount else { throw .tooFewFields(fields.count) }
        guard let timebase = PythonNumber.int(fields[1]) else { throw .invalidTimebase }
        guard let enabled = PythonNumber.boolEquivalent(fields[2]) else { throw .invalidNodeState }
        guard let transferLimit = PythonNumber.int(fields[3]) else { throw .invalidTransferLimit }
        guard let syncLimit = PythonNumber.int(fields[4]) else { throw .invalidSyncLimit }
        guard let integerCosts = fields[5].arrayValue, integerCosts.count >= 3,
              integerCosts.prefix(3).allSatisfy({ PythonNumber.float($0) != nil }) else {
            throw .invalidStampCosts
        }
        guard let metadata = fields[6].mapValue else { throw .invalidMetadata }
        guard metadata.contains(where: { $0.key == .int(Self.metadataImplementationNameKey) }) else {
            throw .missingImplementationName
        }
        guard metadata.contains(where: { $0.key == .int(Self.metadataVersionKey) }) else { throw .missingVersion }
        var costs = integerCosts
        if fields.count > Self.minimumFieldCount {
            guard let fractional = fields[7].arrayValue, fractional.count >= 3,
                  fractional.prefix(3).allSatisfy({ PythonNumber.float($0) != nil }) else {
                throw .invalidFractionalStampCosts
            }
            costs = fractional
        }
        guard let stampCost = PythonNumber.finiteCost(costs[0]),
              let flexibility = PythonNumber.finiteCost(costs[1]),
              let peeringCost = PythonNumber.finiteCost(costs[2]) else {
            throw .unusableStampCosts
        }

        self.timebase = timebase
        self.isEnabled = enabled
        self.transferLimit = transferLimit
        self.syncLimit = syncLimit
        self.stampCost = stampCost
        self.stampCostFlexibility = flexibility
        self.peeringCost = peeringCost
        self.hasFractionalStampCosts = fields.count > Self.minimumFieldCount
        self.fieldCount = fields.count
        self.metadata = metadata
        let entry = { (key: Int64) in metadata.first { $0.key == .int(key) }?.value }
        // LXMF.pn_name_from_app_data decodes bytes only.
        self.name = entry(Self.metadataNameKey)?.binaryValue
            .flatMap { String(data: $0, encoding: .utf8) }
            .flatMap(Announce.sanitize)
        self.implementationName = entry(Self.metadataImplementationNameKey)?.stringValue
        self.version = entry(Self.metadataVersionKey)?.stringValue
    }
}

/// A heard `lxmf.propagation` announce: who the node is and what it accepts.
public struct LXMFPropagationAnnounce: Sendable, Equatable {
    /// Why an announce was not read as a propagation node announce.
    public enum ReadError: Error, Sendable, Equatable {
        /// The packet is not an announce of an `lxmf.propagation` destination.
        case notAPropagationAnnounce
        /// The signature or the destination hash does not verify.
        case invalidAnnounce
        /// The application data is not valid propagation node data.
        case invalidAppData(LXMFPropagationNodeInfo.ParseError)
    }

    /// Hash of the `lxmf.propagation` destination: where deposits and `/get` requests go.
    public let destinationHash: Data
    /// The 64-byte public key of the node identity, needed to open a link to it.
    public let publicKey: Data
    /// Hash of the node identity.
    public let identityHash: Data
    /// Hops to the node as the reference stores them in its path table: the
    /// hop field of the received announce plus one.
    public let pathHops: Int
    /// Emission time claimed by the node, if any.
    public let emittedAt: Date?
    /// What the node announced.
    public let node: LXMFPropagationNodeInfo

    /// Reads a parsed announce. The announce must be valid; its destination
    /// stamp is not judged here, since the node that relayed it already did.
    public init(announce: Announce) throws(ReadError) {
        guard announce.aspect == .lxmfPropagation else { throw .notAPropagationAnnounce }
        guard announce.isValid else { throw .invalidAnnounce }
        do {
            node = try LXMFPropagationNodeInfo(appData: announce.appDataWithoutStamp)
        } catch {
            throw .invalidAppData(error)
        }
        destinationHash = announce.destinationHash
        publicKey = announce.publicKey
        identityHash = announce.identityHash
        pathHops = announce.hops + 1
        emittedAt = announce.emittedAt
    }

    /// Reads a received announce packet.
    public init(packet: Packet) throws(ReadError) {
        guard let announce = try? Announce(packet: packet) else { throw .notAPropagationAnnounce }
        try self.init(announce: announce)
    }
}

/// Conversions of decoded MessagePack values that mirror the Python built-ins
/// the reference applies to announce data, limited to numbers and booleans.
enum PythonNumber {
    /// `int(value)`: integers as they are, floats truncated toward zero,
    /// booleans as 0 or 1. Values beyond 64 bits are clamped. Nil for
    /// infinities, not-a-number, and every other type.
    static func int(_ value: MsgPackValue) -> Int64? {
        switch value {
        case .int(let number):
            return number
        case .uint:
            return Int64.max
        case .bool(let flag):
            return flag ? 1 : 0
        case .double(let number):
            guard number.isFinite else { return nil }
            let truncated = number.rounded(.towardZero)
            if truncated >= 9.223372036854775807e18 { return Int64.max }
            if truncated <= -9.223372036854775808e18 { return Int64.min }
            return Int64(truncated)
        default:
            return nil
        }
    }

    /// `float(value)`: any number or boolean. Nil for every other type.
    static func float(_ value: MsgPackValue) -> Double? {
        switch value {
        case .bool(let flag):
            return flag ? 1 : 0
        default:
            return value.numberValue
        }
    }

    /// A cost the reference sender can use: an integer or a finite float, not a boolean.
    static func finiteCost(_ value: MsgPackValue) -> Double? {
        guard let number = value.numberValue, number.isFinite else { return nil }
        return number
    }

    /// The truth of `value == True` and `value == False` in Python: nil when
    /// the value equals neither (the reference then refuses the data).
    static func boolEquivalent(_ value: MsgPackValue) -> Bool? {
        switch value {
        case .bool(let flag):
            return flag
        case .int(let number) where number == 0 || number == 1:
            return number == 1
        case .double(let number) where number == 0 || number == 1:
            return number == 1
        default:
            return nil
        }
    }
}
