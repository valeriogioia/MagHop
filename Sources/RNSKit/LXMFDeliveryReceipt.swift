// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// App-level delivery receipts carried in the custom fields of LXMF messages.
///
/// LXMF proves delivery only for messages that reach the recipient directly (a packet proof).
/// A message stored on a propagation node stays unconfirmed even after the recipient downloads
/// it. RNSKit closes that gap with two hidden payloads in the LXMF custom fields
/// (`LXMF.FIELD_CUSTOM_TYPE` 0xFB and `LXMF.FIELD_CUSTOM_DATA` 0xFC), which LXMF reserves for
/// data that is not native to it and which other clients ignore:
///
/// - the **marker**: an ordinary message says that its sender accepts delivery receipts;
/// - the **receipt**: a hidden message, with empty title and content, names the hashes of the
///   messages its sender received.
///
/// Wire format, inside the LXMF fields map:
///
///     0xFB (FIELD_CUSTOM_TYPE): "rnskit.receipt.v1"   (msgpack str)
///     0xFC (FIELD_CUSTOM_DATA): bin(msgpack payload)
///
/// with the payload one of:
///
///     marker:  [0]
///     receipt: [1, [hash (bin 32), ...]]
///
/// A receipt names between 1 and `maximumHashesPerReceipt` distinct message hashes, and
/// nothing else: no time of its own (the LXMF timestamp of the receipt message is when it was
/// written, which may be long after the messages arrived). Elements
/// after the ones listed are ignored, so a later version may append more; unknown kinds are
/// ignored. Every byte is untrusted: a payload that does not match is reported as malformed,
/// never trapped on.
public enum LXMFDeliveryReceipt {
    /// `LXMF.FIELD_CUSTOM_TYPE`: the identifier of the custom payload.
    public static let customTypeField: Int64 = 0xFB
    /// `LXMF.FIELD_CUSTOM_DATA`: the custom payload.
    public static let customDataField: Int64 = 0xFC
    /// The custom type of the marker and of the receipt.
    public static let customType = "rnskit.receipt.v1"
    /// Most message hashes one receipt names.
    public static let maximumHashesPerReceipt = 32
    /// Length of an LXMF message hash.
    public static let messageHashLength = 32
    /// Largest custom data accepted: a full receipt is about 1.1 KB.
    public static let maximumDataLength = 2048

    /// Kind of payload, the first element of the payload array.
    enum Kind: Int64 {
        /// The sender accepts delivery receipts.
        case marker = 0
        /// The sender received the named messages.
        case receipt = 1
    }

    /// A delivery receipt read from a message.
    public struct Receipt: Sendable, Equatable {
        /// The hashes of the messages received, distinct, in wire order.
        public let messageHashes: [Data]

        /// Creates a receipt.
        public init(messageHashes: [Data]) {
            self.messageHashes = messageHashes
        }
    }

    /// What the fields of a message say about delivery receipts.
    public enum Content: Sendable, Equatable {
        /// Nothing: no custom type, or another application's custom type.
        case none
        /// The sender accepts delivery receipts.
        case marker
        /// A delivery receipt.
        case receipt(Receipt)
        /// Our custom type with data that does not match the format.
        case malformed
    }

    /// Why receipt fields cannot be built.
    public enum BuildError: Error, Equatable {
        /// No hash, more than `maximumHashesPerReceipt`, or a hash that is not 32 bytes.
        case invalidHashes
    }

    /// The fields entries of the marker, to append to the fields of an outgoing message.
    public static func markerFields() -> [MsgPackPair] {
        fields(data: [.int(Kind.marker.rawValue)])
    }

    /// The fields of a receipt message naming `messageHashes` (duplicates are dropped).
    ///
    /// - Throws: `BuildError` when the hashes are not valid.
    public static func receiptFields(messageHashes: [Data]) throws -> [MsgPackPair] {
        let hashes = distinct(messageHashes)
        guard !hashes.isEmpty, hashes.count <= maximumHashesPerReceipt,
              hashes.allSatisfy({ $0.count == messageHashLength }) else { throw BuildError.invalidHashes }
        return fields(data: [.int(Kind.receipt.rawValue), .array(hashes.map { .binary(Data($0)) })])
    }

    /// Reads the receipt payload, if any, of a message's fields (`LXMFMessage.Unpacked.fields`).
    public static func parse(fields: MsgPackValue) -> Content {
        guard case .map = fields, let type = fields.mapValue(forIntKey: customTypeField)?.bytesValue,
              type == Data(customType.utf8) else { return .none }
        guard let data = fields.mapValue(forIntKey: customDataField)?.binaryValue, data.count <= maximumDataLength,
              let items = (try? MsgPack.decode(data))?.arrayValue, let kindNumber = items.first?.intValue else {
            return .malformed
        }
        guard let kind = Kind(rawValue: kindNumber) else { return .none }
        switch kind {
        case .marker:
            return .marker
        case .receipt:
            guard items.count >= 2, let list = items[1].arrayValue, !list.isEmpty, list.count <= maximumHashesPerReceipt else {
                return .malformed
            }
            var hashes: [Data] = []
            for item in list {
                guard let hash = item.binaryValue, hash.count == messageHashLength else { return .malformed }
                hashes.append(Data(hash))
            }
            return .receipt(Receipt(messageHashes: distinct(hashes)))
        }
    }

    /// Whether a message's fields carry the marker.
    public static func carriesMarker(_ fields: MsgPackValue) -> Bool {
        parse(fields: fields) == .marker
    }

    /// The two fields entries for a payload array.
    private static func fields(data items: [MsgPackValue]) -> [MsgPackPair] {
        // The payload holds only integers and binaries: encoding cannot fail.
        let data = (try? MsgPack.encode(.array(items))) ?? Data()
        return [
            MsgPackPair(key: .int(customTypeField), value: .string(customType)),
            MsgPackPair(key: .int(customDataField), value: .binary(data)),
        ]
    }

    /// The hashes without repetitions, first occurrence first.
    private static func distinct(_ hashes: [Data]) -> [Data] {
        var seen = Set<Data>()
        return hashes.filter { seen.insert(Data($0)).inserted }
    }
}

extension LXMFMessage {
    /// The same message with `extra` appended to its fields map (for example
    /// `LXMFDeliveryReceipt.markerFields()`). The hash changes with the fields.
    public func addingFields(_ extra: [MsgPackPair]) -> LXMFMessage {
        LXMFMessage(copying: self, fields: fields + extra)
    }

    /// A copy of `message` with other fields.
    private init(copying message: LXMFMessage, fields: [MsgPackPair]) {
        destinationHash = message.destinationHash
        sourceHash = message.sourceHash
        timestamp = message.timestamp
        title = message.title
        content = message.content
        self.fields = fields
    }
}
