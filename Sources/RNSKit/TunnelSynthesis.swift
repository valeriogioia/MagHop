// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CryptoKit
import Foundation

/// The signed tunnel synthesis that two Reticulum instances exchange when a TCP connection
/// opens (`RNS.Transport.synthesize_tunnel` and `tunnel_synthesize_handler`, RNS 1.6.1+).
///
/// It is a DATA packet, HEADER_1 and broadcast, to the PLAIN destination
/// `rnstransport.tunnel.synthesize`. The payload is
///
///     publicKey (64) | interfaceHash (32) | randomHash (16) | signature (64) | extPayload
///
/// The signature, by the transport identity whose public key opens the payload, covers
/// `publicKey | interfaceHash | randomHash | extPayload`. The extension is a MessagePack map
/// with integer keys (`RNS.Discovery`): `0xFD` implementation name, `0xFC` version,
/// `0x01` whether transport is enabled, `0xFB` the announce (destination) stamp cost the
/// sender requires, `0xFA` the path request stamp cost it requires. The two costs must be
/// floats and the flag a boolean, or the reference counts a protocol violation.
///
/// The client sends its synthesis first; a reference node answers once with its own
/// (`reverse=True`), only when the client's carried the extension. The tunnel id is
/// SHA-256(publicKey | interfaceHash): the node uses it to restore the paths it learned
/// through the client when the same tunnel reconnects.
public struct TunnelSynthesis: Sendable, Equatable {
    /// Errors of `parse(_:)` and `verify(_:)`.
    public enum ParseError: Error, Equatable {
        /// The payload is shorter than the fixed part or longer than the packet MDU.
        case badLength(Int)
        /// The signature does not match the public key.
        case badSignature
        /// The extension is missing, or is not a map with every required key of the right type.
        case badExtension(String)
    }

    /// The hash of the PLAIN destination `rnstransport.tunnel.synthesize`.
    public static let controlDestinationHash = RNSHash.truncated(RNSHash.nameHash("rnstransport.tunnel.synthesize"))
    /// Length of the fixed part: key, interface hash, random hash and signature.
    public static let fixedLength = Identity.keyLength + 32 + RNSHash.truncatedLength + 64
    /// The largest payload the reference accepts (`RNS.Packet.MDU`).
    public static let maximumLength = 464

    /// Extension key of the implementation name (`RNS.Discovery.TRANSPORT_IMPL`).
    public static let implementationKey: Int64 = 0xFD
    /// Extension key of the version (`RNS.Discovery.TRANSPORT_VERS`).
    public static let versionKey: Int64 = 0xFC
    /// Extension key of the transport flag (`RNS.Discovery.TRANSPORT`).
    public static let transportKey: Int64 = 0x01
    /// Extension key of the required announce stamp cost (`RNS.Discovery.DST_COST`).
    public static let destinationCostKey: Int64 = 0xFB
    /// Extension key of the required path request stamp cost (`RNS.Discovery.PR_COST`).
    public static let pathRequestCostKey: Int64 = 0xFA

    /// The public key of the sender's transport identity (64 bytes).
    public let publicKey: Data
    /// The hash of the sender's interface (32 bytes).
    public let interfaceHash: Data
    /// Random bytes that make every synthesis unique (16 bytes).
    public let randomHash: Data
    /// The Ed25519 signature (64 bytes).
    public let signature: Data
    /// The raw extension, empty when the sender sent none.
    public let extensionPayload: Data

    /// What the sender says about itself, from the extension.
    public struct Info: Sendable, Equatable {
        /// The implementation name, for example "RNS" or "RNSKit".
        public let implementation: String
        /// The version string, for example "1.6.2".
        public let version: String
        /// The version as numbers (`RNS.Discovery.version_tuple`).
        public let versionNumbers: [Int]
        /// Whether the sender has transport enabled.
        public let transport: Bool
        /// The announce stamp cost the sender requires, quantized to 1/256.
        public let destinationCost: Double
        /// The path request stamp cost the sender requires, quantized to 1/256.
        public let pathRequestCost: Double

        /// Creates the information.
        public init(
            implementation: String, version: String, versionNumbers: [Int],
            transport: Bool, destinationCost: Double, pathRequestCost: Double
        ) {
            self.implementation = implementation
            self.version = version
            self.versionNumbers = versionNumbers
            self.transport = transport
            self.destinationCost = destinationCost
            self.pathRequestCost = pathRequestCost
        }

        /// Whether the sender is known to handle links with an MTU above
        /// `LinkRequest.defaultMTU`: to lower the MTU a link request asks for to what its
        /// interfaces carry, and to carry packets of that size. True for the reference
        /// implementation from 1.6.1, the first version that presents itself (checked in the
        /// sources of 1.6.1 and 1.6.2). Any other implementation counts as not able to: a small
        /// radio node may have no memory for such a packet, and must not find out by receiving one.
        public var handlesLargeLinkMTU: Bool {
            implementation == "RNS" && !versionNumbers.lexicographicallyPrecedes([1, 6, 1])
        }
    }

    /// The tunnel id: SHA-256(publicKey | interfaceHash).
    public var tunnelID: Data {
        RNSHash.full(publicKey + interfaceHash)
    }

    /// The identity hash of the sender's transport identity.
    public var transportIdentityHash: Data {
        RNSHash.truncated(publicKey)
    }

    /// The bytes the signature covers.
    public var signedData: Data {
        publicKey + interfaceHash + randomHash + extensionPayload
    }

    /// The packet payload.
    public var payload: Data {
        publicKey + interfaceHash + randomHash + signature + extensionPayload
    }

    // MARK: Building

    /// The interface hash for a TCP client connection to `host:port`: SHA-256 of a name in the
    /// style of the reference's `str(interface)`. It stays the same across reconnects to the
    /// same server, so the server sees the same tunnel id for one transport identity.
    ///
    /// - Parameters:
    ///   - host: The server's host name or address.
    ///   - port: The server's TCP port.
    /// - Returns: 32 bytes.
    public static func interfaceHash(host: String, port: UInt16) -> Data {
        RNSHash.full(Data("TCPInterface[\(RNSKitInfo.implementationName)/\(host):\(port)]".utf8))
    }

    /// The extension map, in the reference's key order.
    ///
    /// - Parameters:
    ///   - implementation: The implementation name.
    ///   - version: The version string.
    ///   - transport: Whether transport is enabled.
    ///   - destinationCost: The announce stamp cost required of incoming announces.
    ///   - pathRequestCost: The path request stamp cost required of incoming path requests.
    /// - Returns: The MessagePack bytes.
    public static func extensionPayload(
        implementation: String = RNSKitInfo.implementationName,
        version: String = RNSKitInfo.version,
        transport: Bool,
        destinationCost: Double,
        pathRequestCost: Double
    ) throws -> Data {
        try MsgPack.encode(.map([
            MsgPackPair(key: .int(implementationKey), value: .string(implementation)),
            MsgPackPair(key: .int(versionKey), value: .string(version)),
            MsgPackPair(key: .int(transportKey), value: .bool(transport)),
            MsgPackPair(key: .int(destinationCostKey), value: .double(destinationCost)),
            MsgPackPair(key: .int(pathRequestCostKey), value: .double(pathRequestCost)),
        ]))
    }

    /// Creates and signs a synthesis.
    ///
    /// - Parameters:
    ///   - identity: The transport identity that signs it (not the user's LXMF identity).
    ///   - interfaceHash: The 32-byte interface hash (see `interfaceHash(host:port:)`).
    ///   - extensionPayload: The extension (see `extensionPayload(...)`).
    ///   - randomHash: 16 random bytes; random when nil (tests pass fixed bytes).
    public init(identity: Identity, interfaceHash: Data, extensionPayload: Data, randomHash: Data? = nil) throws {
        let random = randomHash ?? Data((0 ..< RNSHash.truncatedLength).map { _ in UInt8.random(in: .min ... .max) })
        precondition(interfaceHash.count == 32 && random.count == RNSHash.truncatedLength)
        publicKey = identity.publicKey
        self.interfaceHash = Data(interfaceHash)
        self.randomHash = Data(random)
        self.extensionPayload = Data(extensionPayload)
        signature = try identity.sign(publicKey + self.interfaceHash + self.randomHash + self.extensionPayload)
    }

    /// The DATA packet that carries the synthesis.
    public func packet() throws -> Data {
        try Packet.data(destinationHash: Self.controlDestinationHash, destinationType: .plain, payload: payload)
    }

    // MARK: Parsing

    /// Splits a received payload into its parts, checking only the length.
    ///
    /// - Parameter data: The packet payload (untrusted).
    public init(parsing input: Data) throws(ParseError) {
        let data = Data(input)
        guard data.count >= Self.fixedLength, data.count <= Self.maximumLength else {
            throw .badLength(data.count)
        }
        var offset = 0
        publicKey = data.slice(offset, Identity.keyLength); offset += Identity.keyLength
        interfaceHash = data.slice(offset, 32); offset += 32
        randomHash = data.slice(offset, RNSHash.truncatedLength); offset += RNSHash.truncatedLength
        signature = data.slice(offset, 64); offset += 64
        extensionPayload = Data(data.dropFirst(offset))
    }

    /// Whether the signature matches the public key.
    public var signatureIsValid: Bool {
        guard let key = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKey.suffix(32)) else {
            return false
        }
        return key.isValidSignature(signature, for: signedData)
    }

    /// Checks the signature and decodes the extension the way the reference does.
    ///
    /// - Returns: What the sender says about itself.
    public func verifiedInfo() throws(ParseError) -> Info {
        guard signatureIsValid else { throw .badSignature }
        guard !extensionPayload.isEmpty else { throw .badExtension("missing") }
        guard let decoded = try? MsgPack.decode(extensionPayload), case .map = decoded else {
            throw .badExtension("not a map")
        }
        guard let implementation = decoded.mapValue(forIntKey: Self.implementationKey)?.stringValue,
              Self.sanitizedName(implementation) == implementation, !implementation.isEmpty else {
            throw .badExtension("implementation name")
        }
        guard let version = decoded.mapValue(forIntKey: Self.versionKey)?.stringValue,
              let numbers = Self.versionNumbers(version) else {
            throw .badExtension("version")
        }
        guard case .bool(let transport)? = decoded.mapValue(forIntKey: Self.transportKey) else {
            throw .badExtension("transport flag")
        }
        guard case .double(let destinationCost)? = decoded.mapValue(forIntKey: Self.destinationCostKey),
              destinationCost.isFinite else {
            throw .badExtension("destination cost")
        }
        guard case .double(let pathRequestCost)? = decoded.mapValue(forIntKey: Self.pathRequestCostKey),
              pathRequestCost.isFinite else {
            throw .badExtension("path request cost")
        }
        return Info(
            implementation: implementation, version: version, versionNumbers: numbers, transport: transport,
            destinationCost: Stamp.quantize(destinationCost), pathRequestCost: Stamp.quantize(pathRequestCost)
        )
    }

    /// The reference's `sanitize_name`: ASCII only, runs of spaces collapsed, and leading and
    /// trailing characters that are not letters or digits removed (a trailing ")" stays).
    ///
    /// - Parameter name: The name to clean.
    /// - Returns: The cleaned name.
    public static func sanitizedName(_ name: String) -> String {
        var text = String(String.UnicodeScalarView(name.unicodeScalars.filter(\.isASCII)))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        for run in [5, 3, 2] {
            text = text.replacingOccurrences(of: String(repeating: " ", count: run), with: " ")
        }
        func isAlphanumeric(_ character: Character) -> Bool {
            character.isASCII && (character.isLetter || character.isNumber)
        }
        while let first = text.first, !isAlphanumeric(first) { text.removeFirst() }
        while let last = text.last, !isAlphanumeric(last), last != ")" { text.removeLast() }
        return text
    }

    /// Splits a version string on dots and keeps the number that starts each part, stopping
    /// at the first part with no leading number (as `version_tuple` of the reference does).
    ///
    /// - Parameter version: The version string.
    /// - Returns: The numbers, or nil when there is none.
    public static func versionNumbers(_ version: String) -> [Int]? {
        var numbers: [Int] = []
        for component in version.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".", omittingEmptySubsequences: false) {
            let digits = component.prefix { $0.isASCII && $0.isNumber }
            guard !digits.isEmpty, let value = Int(digits.prefix(18)) else { break }
            numbers.append(value)
        }
        return numbers.isEmpty ? nil : numbers
    }
}
