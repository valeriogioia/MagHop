// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// Private personal statuses exchanged between apps that support them, in hidden LXMF messages.
///
/// It travels exactly like a private profile photo (see
/// `LXMFProfilePhoto`): in a hidden message (empty title and content) whose custom type is
/// `rnskit.profile.v1`, with kinds that follow the photo kinds:
///
///     status:  [4, revision, text (str, 1 to 50 UTF-8 bytes)]
///              [4, revision, text, 1] when the owner's announces carry the text too
///              (`PublicStatusExtension`)
///     removal: [5, revision]
///     request: [6, revision held (0 for none)]
///
/// An app that reads statuses says so with the profile marker at version 2 or later
/// (`0xFD: { "rnskit.profile.v1": 2 }`); an app that only reads photos sends version 1 and
/// reports the status kinds as `LXMFProfilePhoto.Content.unsupported`, so it never shows them.
///
/// The revision grows with every status and removal its owner sends, in its own sequence
/// (independent of the photo revisions). A receiver keeps the highest revision it accepted from
/// each owner and ignores anything older, so a late status never comes back after a removal.
/// Elements after the ones listed are ignored. Every byte is untrusted: a payload that does not
/// match is reported as malformed, never trapped on.
public enum LXMFPersonalStatus {
    /// The custom type of status messages: the one of profile messages.
    public static let customType = LXMFProfilePhoto.customType
    /// The marker version of an app that reads statuses.
    public static let markerVersion: Int64 = 2
    /// Largest status, in UTF-8 bytes after `normalized(_:)`.
    public static let maximumLength = 50
    /// Length, in UTF-8 bytes, from which an editor shows the exact count.
    public static let counterThreshold = 40
    /// Largest revision accepted (as for profile photos).
    public static let maximumRevision = LXMFProfilePhoto.maximumRevision
    /// Largest custom data accepted: a status of the largest size and its envelope.
    public static let maximumDataLength = 128

    /// Kind of payload, the first element of the payload array.
    enum Kind: Int64 {
        /// The owner's current status.
        case status = 4
        /// The owner removed the status, or withdrew it from the receiver.
        case removal = 5
        /// The sender asks for the receiver's status.
        case request = 6
    }

    /// What the fields of a message say about personal statuses.
    public enum Content: Sendable, Equatable {
        /// Nothing: not our custom type, or one of its other kinds (a photo payload).
        case none
        /// The owner's status with its revision, sanitized (`sanitizeReceived(_:)`).
        /// `isPublic`: the owner's announces carry it too.
        case status(revision: UInt64, text: String, isPublic: Bool = false)
        /// The owner removed every status up to this revision.
        case removal(revision: UInt64)
        /// The sender asks for the status, holding this revision (0 for none).
        case request(heldRevision: UInt64)
        /// A status kind with data that does not match the format.
        case malformed
    }

    /// Why status fields cannot be built.
    public enum BuildError: Error, Equatable {
        /// A revision of 0 (or over `maximumRevision`), or a text that is empty or too long.
        case invalidPayload
    }

    /// The marker fields of an app that reads photos and statuses.
    public static func markerFields() -> [MsgPackPair] {
        [MsgPackPair(
            key: .int(LXMFProfilePhoto.customMetaField),
            value: .map([MsgPackPair(key: .string(customType), value: .int(markerVersion))])
        )]
    }

    /// Whether a message's fields carry the marker at a version that reads statuses.
    public static func carriesMarker(_ fields: MsgPackValue) -> Bool {
        guard case .map = fields, let meta = fields.mapValue(forIntKey: LXMFProfilePhoto.customMetaField)?.mapValue else {
            return false
        }
        return meta.contains { pair in
            pair.key.bytesValue == Data(customType.utf8) && (pair.value.intValue ?? 0) >= markerVersion
        }
    }

    /// The fields of a status message. The text is sent as given: prepare it with
    /// `prepareOwn(_:)` first. A status that the owner's announces carry too says so with a fourth
    /// element, which earlier versions ignore.
    ///
    /// - Throws: `BuildError` when the revision or the text is out of bounds.
    public static func statusFields(revision: UInt64, text: String, isPublic: Bool = false) throws -> [MsgPackPair] {
        guard isValid(revision), !text.isEmpty, text.utf8.count <= maximumLength else { throw BuildError.invalidPayload }
        return fields(data: [.int(Kind.status.rawValue), .int(Int64(revision)), .string(text)] + (isPublic ? [.int(1)] : []))
    }

    /// The fields of a removal message.
    ///
    /// - Throws: `BuildError` when the revision is out of bounds.
    public static func removalFields(revision: UInt64) throws -> [MsgPackPair] {
        guard isValid(revision) else { throw BuildError.invalidPayload }
        return fields(data: [.int(Kind.removal.rawValue), .int(Int64(revision))])
    }

    /// The fields of a request message, naming the revision the sender holds (0 for none).
    ///
    /// - Throws: `BuildError` when the revision is out of bounds.
    public static func requestFields(heldRevision: UInt64) throws -> [MsgPackPair] {
        guard heldRevision <= maximumRevision else { throw BuildError.invalidPayload }
        return fields(data: [.int(Kind.request.rawValue), .int(Int64(heldRevision))])
    }

    /// Reads the status payload, if any, of a message's fields (`LXMFMessage.Unpacked.fields`).
    /// Payloads of the photo kinds, and unknown kinds, are `.none`: `LXMFProfilePhoto.parse`
    /// reads them.
    public static func parse(fields: MsgPackValue) -> Content {
        guard case .map = fields, let type = fields.mapValue(forIntKey: LXMFProfilePhoto.customTypeField)?.bytesValue,
              type == Data(customType.utf8),
              let data = fields.mapValue(forIntKey: LXMFProfilePhoto.customDataField)?.binaryValue,
              data.count <= LXMFProfilePhoto.maximumDataLength,
              let items = (try? MsgPack.decode(data))?.arrayValue, let kindNumber = items.first?.intValue,
              let kind = Kind(rawValue: kindNumber) else { return .none }
        guard data.count <= maximumDataLength, items.count >= 2, let number = items[1].intValue, number >= 0,
              UInt64(number) <= maximumRevision else { return .malformed }
        let revision = UInt64(number)
        switch kind {
        case .status:
            guard revision > 0, items.count >= 3, let raw = items[2].stringValue,
                  case .text(let text) = sanitizeReceived(Data(raw.utf8)) else { return .malformed }
            return .status(revision: revision, text: text, isPublic: items.count > 3 && items[3] == .int(1))
        case .removal:
            guard revision > 0 else { return .malformed }
            return .removal(revision: revision)
        case .request:
            return .request(heldRevision: revision)
        }
    }

    // MARK: - Text

    /// A status text read from the network, after `sanitizeReceived(_:)`.
    public enum ReceivedText: Sendable, Equatable {
        /// Nothing left: the status is cleared.
        case cleared
        /// The text to show.
        case text(String)
    }

    /// The text with every line break and tab replaced by one space: CRLF, CR, LF, NEL, the
    /// Unicode line and paragraph separators, vertical tab, form feed and tab. CRLF counts as one
    /// break. This is the text whose UTF-8 bytes are counted against `maximumLength`.
    public static func normalized(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.utf8.count)
        for character in text {
            if character.unicodeScalars.allSatisfy(isBreak) {
                result.append(" ")
            } else {
                result.append(character)
            }
        }
        return result
    }

    /// The UTF-8 length of `normalized(text)`.
    public static func byteCount(_ text: String) -> Int {
        text.reduce(0) { $0 + normalizedLength($1) }
    }

    /// Whether an editor shows the exact count for `text`: from `counterThreshold` bytes.
    public static func showsCounter(_ text: String) -> Bool {
        byteCount(text) >= counterThreshold
    }

    /// The smallest number of complete trailing extended grapheme clusters (characters as the
    /// user sees them, an emoji with its modifiers counting as one) to remove from `text` so
    /// that it fits `maximumLength`; 0 when it already fits.
    public static func trailingCharactersToRemove(_ text: String) -> Int {
        var excess = byteCount(text) - maximumLength
        guard excess > 0 else { return 0 }
        var count = 0
        for character in text.reversed() {
            excess -= normalizedLength(character)
            count += 1
            if excess <= 0 { break }
        }
        return count
    }

    /// The owner's text as it is saved and sent: normalized, without unsafe characters, trimmed.
    /// Returns nil when it is over `maximumLength` (the draft is then kept as it is), and an empty
    /// string when nothing is left, which saves a removal.
    public static func prepareOwn(_ text: String) -> String? {
        guard byteCount(text) <= maximumLength else { return nil }
        return removingUnsafe(normalized(text)).trimmingCharacters(in: .whitespaces)
    }

    /// Sanitizes a status read from the network: removes NUL, turns CR, LF and tab into spaces,
    /// trims, and rejects anything over `maximumLength` bytes.
    /// It then also removes the characters that could disrupt a user interface (other control
    /// characters, bidirectional controls, line separators). Returns nil when the bytes are not
    /// UTF-8 or the text is too long.
    public static func sanitizeReceived(_ bytes: Data) -> ReceivedText? {
        // Bound the work before decoding: stripping and trimming only shrink the text.
        guard bytes.count <= maximumLength * 8 else { return nil }
        let text = String(decoding: bytes, as: UTF8.self)
        guard text.utf8.elementsEqual(bytes) else { return nil }
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0: continue
            case 0x0A, 0x0D, 0x09: scalars.append(" ")
            default: scalars.append(scalar)
            }
        }
        let trimmed = String(scalars).trimmingCharacters(in: .whitespaces)
        guard trimmed.utf8.count <= maximumLength else { return nil }
        let clean = removingUnsafe(normalized(trimmed)).trimmingCharacters(in: .whitespaces)
        return clean.isEmpty ? .cleared : .text(clean)
    }

    /// The text without control characters, line separators, unassigned code points, and
    /// bidirectional embeddings, overrides, isolates and marks.
    static func removingUnsafe(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator, .surrogate, .unassigned:
                continue
            default:
                break
            }
            switch scalar.value {
            case 0x202A...0x202E, 0x2066...0x2069, 0x200E, 0x200F, 0x061C, 0xFEFF:
                continue
            default:
                scalars.append(scalar)
            }
        }
        return String(scalars)
    }

    /// Whether a scalar is a line break or a tab, replaced by a space before counting.
    private static func isBreak(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x85, 0x2028, 0x2029: return true
        default: return false
        }
    }

    /// The UTF-8 length of one character once normalized.
    private static func normalizedLength(_ character: Character) -> Int {
        character.unicodeScalars.allSatisfy(isBreak) ? 1 : character.utf8.count
    }

    /// Whether a revision can be sent.
    private static func isValid(_ revision: UInt64) -> Bool {
        revision > 0 && revision <= maximumRevision
    }

    /// The two fields entries for a payload array.
    private static func fields(data items: [MsgPackValue]) -> [MsgPackPair] {
        // The payload holds only integers and a short string: encoding cannot fail.
        let data = (try? MsgPack.encode(.array(items))) ?? Data()
        return [
            MsgPackPair(key: .int(LXMFProfilePhoto.customTypeField), value: .string(customType)),
            MsgPackPair(key: .int(LXMFProfilePhoto.customDataField), value: .binary(data)),
        ]
    }
}
