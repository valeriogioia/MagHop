// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// A Reticulum packet decoded from its wire format.
public struct Packet: Sendable, Equatable {
    public enum PacketType: UInt8, Sendable {
        case data = 0
        case announce = 1
        case linkRequest = 2
        case proof = 3
    }

    public enum DestinationType: UInt8, Sendable {
        case single = 0
        case group = 1
        case plain = 2
        case link = 3
    }

    public enum HeaderType: Sendable {
        /// One address: the destination.
        case header1
        /// Two addresses: the transport node and the destination.
        case header2
    }

    public enum TransportType: Sendable {
        case broadcast
        case transport
    }

    public enum ParseError: Error, Equatable {
        case tooShort
        /// The packet is protected by an interface access code (IFAC),
        /// which this version does not handle.
        case ifacProtected
    }

    public let headerType: HeaderType
    public let contextFlag: Bool
    public let transportType: TransportType
    public let destinationType: DestinationType
    public let packetType: PacketType
    public let hops: Int
    public let transportID: Data?
    public let destinationHash: Data
    public let context: UInt8
    public let data: Data
    public let raw: Data

    /// Parses a packet from the bytes of one de-framed frame.
    ///
    /// Throws `ParseError.ifacProtected` when the IFAC flag is set and
    /// `ParseError.tooShort` when the header is incomplete.
    public init(raw input: Data) throws(ParseError) {
        let raw = Data(input)
        guard raw.count >= 2 else { throw .tooShort }
        let flags = raw[0]
        guard flags & 0x80 == 0 else { throw .ifacProtected }

        let hashLength = RNSHash.truncatedLength
        let headerType: HeaderType = flags & 0x40 != 0 ? .header2 : .header1
        let addressBytes = headerType == .header2 ? hashLength * 2 : hashLength
        guard raw.count >= 2 + addressBytes + 1 else { throw .tooShort }

        self.headerType = headerType
        self.contextFlag = flags & 0x20 != 0
        self.transportType = flags & 0x10 != 0 ? .transport : .broadcast
        self.destinationType = DestinationType(rawValue: (flags & 0x0C) >> 2)!
        self.packetType = PacketType(rawValue: flags & 0x03)!
        self.hops = Int(raw[1])

        var offset = 2
        if headerType == .header2 {
            self.transportID = raw.slice(offset, hashLength)
            offset += hashLength
        } else {
            self.transportID = nil
        }
        self.destinationHash = raw.slice(offset, hashLength)
        offset += hashLength
        self.context = raw[offset]
        offset += 1
        self.data = raw.suffix(from: offset)
        self.raw = raw
    }
}
