// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// Private profile photos exchanged between apps that support them, in the custom fields of
/// LXMF messages.
///
/// Nothing about a photo ever goes into an announce. Two apps recognize each other through a
/// **marker** on their ordinary messages, then exchange hidden messages (empty title and
/// content) that carry the photo, its withdrawal, or a request for it. The marker lives in
/// `LXMF.FIELD_CUSTOM_META` (0xFD), so that a message can carry it next to the delivery receipt
/// marker, which takes `FIELD_CUSTOM_TYPE` and `FIELD_CUSTOM_DATA`:
///
///     marker, on ordinary messages:
///         0xFD (FIELD_CUSTOM_META): map { "rnskit.profile.v1": 1 }
///
///     profile messages, hidden:
///         0xFB (FIELD_CUSTOM_TYPE): "rnskit.profile.v1"   (msgpack str)
///         0xFC (FIELD_CUSTOM_DATA): bin(msgpack payload)
///
/// with the payload one of:
///
///     photo:        [1, revision, image (bin, 1 to 32768 bytes)]
///     invalidation: [2, revision]
///     request:      [3, revision held (0 for none)]
///
/// The revision is a positive integer that grows with every photo and invalidation its owner
/// sends: a receiver keeps the highest one it accepted from each owner and ignores anything
/// older, so a late photo never replaces a newer one or comes back after an invalidation.
/// The image is a small square JPEG (HEIC and PNG are accepted) without metadata; the app
/// decodes it with bounded sizes. Elements after the ones listed are ignored, so a later
/// version may append more; unknown kinds are reported as `.unsupported`. Every byte is
/// untrusted: a payload that does not match is reported as malformed, never trapped on.
public enum LXMFProfilePhoto {
    /// `LXMF.FIELD_CUSTOM_TYPE`: the identifier of the custom payload.
    public static let customTypeField: Int64 = 0xFB
    /// `LXMF.FIELD_CUSTOM_DATA`: the custom payload.
    public static let customDataField: Int64 = 0xFC
    /// `LXMF.FIELD_CUSTOM_META`: the map that carries the marker.
    public static let customMetaField: Int64 = 0xFD
    /// The custom type of profile messages, and the marker's key.
    public static let customType = "rnskit.profile.v1"
    /// The marker's value: the payload version the sender reads.
    public static let markerVersion: Int64 = 1
    /// Largest image accepted, in bytes.
    public static let maximumImageLength = 32 * 1024
    /// Largest custom data accepted: an image of the largest size and its envelope.
    public static let maximumDataLength = maximumImageLength + 64
    /// Largest revision accepted (2^53, which every JSON and msgpack reader keeps exact).
    public static let maximumRevision: UInt64 = 1 << 53

    /// Kind of payload, the first element of the payload array.
    enum Kind: Int64 {
        /// The owner's current photo.
        case photo = 1
        /// The owner withdrew the photo from the receiver.
        case invalidation = 2
        /// The sender asks for the receiver's photo.
        case request = 3
    }

    /// What the fields of a message say about profile photos.
    public enum Content: Sendable, Equatable {
        /// Nothing: no custom type, or another application's custom type.
        case none
        /// The owner's photo with its revision.
        case photo(revision: UInt64, image: Data)
        /// The owner withdrew every photo up to this revision.
        case invalidation(revision: UInt64)
        /// The sender asks for the photo, holding this revision (0 for none).
        case request(heldRevision: UInt64)
        /// Our custom type with a kind this version does not know.
        case unsupported
        /// Our custom type with data that does not match the format.
        case malformed
    }

    /// Why profile fields cannot be built.
    public enum BuildError: Error, Equatable {
        /// A revision of 0 (or over `maximumRevision`), or an image that is empty or too large.
        case invalidPayload
    }

    /// The fields entry of the marker, to append to the fields of an outgoing message.
    public static func markerFields() -> [MsgPackPair] {
        [MsgPackPair(key: .int(customMetaField), value: .map([MsgPackPair(key: .string(customType), value: .int(markerVersion))]))]
    }

    /// Whether a message's fields carry the marker.
    public static func carriesMarker(_ fields: MsgPackValue) -> Bool {
        guard case .map = fields, let meta = fields.mapValue(forIntKey: customMetaField)?.mapValue else { return false }
        return meta.contains { pair in
            pair.key.bytesValue == Data(customType.utf8) && (pair.value.intValue ?? 0) >= 1
        }
    }

    /// The fields of a photo message.
    ///
    /// - Throws: `BuildError` when the revision or the image is out of bounds.
    public static func photoFields(revision: UInt64, image: Data) throws -> [MsgPackPair] {
        guard isValid(revision), !image.isEmpty, image.count <= maximumImageLength else { throw BuildError.invalidPayload }
        return fields(data: [.int(Kind.photo.rawValue), .int(Int64(revision)), .binary(Data(image))])
    }

    /// The fields of an invalidation message.
    ///
    /// - Throws: `BuildError` when the revision is out of bounds.
    public static func invalidationFields(revision: UInt64) throws -> [MsgPackPair] {
        guard isValid(revision) else { throw BuildError.invalidPayload }
        return fields(data: [.int(Kind.invalidation.rawValue), .int(Int64(revision))])
    }

    /// The fields of a request message, naming the revision the sender holds (0 for none).
    ///
    /// - Throws: `BuildError` when the revision is out of bounds.
    public static func requestFields(heldRevision: UInt64) throws -> [MsgPackPair] {
        guard heldRevision <= maximumRevision else { throw BuildError.invalidPayload }
        return fields(data: [.int(Kind.request.rawValue), .int(Int64(heldRevision))])
    }

    /// Reads the profile payload, if any, of a message's fields (`LXMFMessage.Unpacked.fields`).
    public static func parse(fields: MsgPackValue) -> Content {
        guard case .map = fields, let type = fields.mapValue(forIntKey: customTypeField)?.bytesValue,
              type == Data(customType.utf8) else { return .none }
        guard let data = fields.mapValue(forIntKey: customDataField)?.binaryValue, data.count <= maximumDataLength,
              let items = (try? MsgPack.decode(data))?.arrayValue, let kindNumber = items.first?.intValue else {
            return .malformed
        }
        guard let kind = Kind(rawValue: kindNumber) else { return .unsupported }
        guard items.count >= 2, let number = items[1].intValue, number >= 0, UInt64(number) <= maximumRevision else {
            return .malformed
        }
        let revision = UInt64(number)
        switch kind {
        case .photo:
            guard revision > 0, items.count >= 3, let image = items[2].binaryValue, !image.isEmpty,
                  image.count <= maximumImageLength else { return .malformed }
            return .photo(revision: revision, image: Data(image))
        case .invalidation:
            guard revision > 0 else { return .malformed }
            return .invalidation(revision: revision)
        case .request:
            return .request(heldRevision: revision)
        }
    }

    /// Whether a revision can be sent.
    private static func isValid(_ revision: UInt64) -> Bool {
        revision > 0 && revision <= maximumRevision
    }

    /// The two fields entries for a payload array.
    private static func fields(data items: [MsgPackValue]) -> [MsgPackPair] {
        // The payload holds only integers and binaries within bounds: encoding cannot fail.
        let data = (try? MsgPack.encode(.array(items))) ?? Data()
        return [
            MsgPackPair(key: .int(customTypeField), value: .string(customType)),
            MsgPackPair(key: .int(customDataField), value: .binary(data)),
        ]
    }
}
