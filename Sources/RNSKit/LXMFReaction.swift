// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// Emoji reactions to a specific message.
///
/// A reaction travels as a small LXMF message of its own, signed by its author. Adding or
/// changing a reaction uses the standard field the LXMF reference defines for it
/// (`LXMF.FIELD_REACTION` 0x40, LXMF 1.3.2), a map with integer keys:
///
///     0x40 (FIELD_REACTION): { 0x00 (REACTION_TO):      bin(32)  full LXMF hash of the original,
///                              0x01 (REACTION_CONTENT): bin      the emoji, UTF-8 }
///
/// The reference defines no way to withdraw a reaction. A removal is therefore an extension of
/// this package, in the LXMF custom fields, which other clients ignore:
///
///     0xFB (FIELD_CUSTOM_TYPE): "rnskit.reaction.v1"   (msgpack str; a bin is accepted too)
///     0xFC (FIELD_CUSTOM_DATA): bin(msgpack [1, original hash (bin 32)])
///
/// Each reaction message also carries a short fallback text in its content ("Reacted ❤️ to a
/// message.", "Changed reaction to 👍.", "Removed a reaction."), so a client that understands
/// neither field shows a readable line; a client that understands them shows only the reaction.
/// The LXMF timestamp orders the changes of one author: a receiver keeps the newest.
///
/// Every byte is untrusted: a reaction that names no 32-byte hash, or whose content is not one
/// emoji (`isSingleEmoji(_:)`), is reported as malformed, never trapped on.
public enum LXMFReaction {
    /// `LXMF.FIELD_REACTION`: the reaction map.
    public static let reactionField: Int64 = 0x40
    /// `LXMF.REACTION_TO`: the key of the original's hash in the reaction map.
    public static let targetKey: Int64 = 0x00
    /// `LXMF.REACTION_CONTENT`: the key of the emoji in the reaction map.
    public static let contentKey: Int64 = 0x01
    /// `LXMF.FIELD_CUSTOM_TYPE`, which names the removal extension.
    public static let customTypeField: Int64 = 0xFB
    /// `LXMF.FIELD_CUSTOM_DATA`, which holds the removal payload.
    public static let customDataField: Int64 = 0xFC
    /// The custom type of a removal.
    public static let customType = "rnskit.reaction.v1"
    /// Length of an LXMF message hash.
    public static let messageHashLength = 32
    /// Longest emoji accepted, in UTF-8 bytes (long enough for joined family and flag sequences).
    public static let maximumEmojiLength = 64
    /// Largest custom data accepted for a removal.
    public static let maximumDataLength = 256

    /// Kind of a removal payload, the first element of the custom data array.
    enum Kind: Int64 {
        /// The author withdrew its reaction to the named message.
        case removal = 1
    }

    /// What the fields of a message say about reactions.
    public enum Content: Sendable, Equatable {
        /// Not a reaction.
        case none
        /// The author reacts with `emoji` to the message with hash `target` (a new reaction or a
        /// change of an earlier one).
        case reaction(target: Data, emoji: String)
        /// The author withdrew its reaction to the message with hash `target`.
        case removal(target: Data)
        /// A reaction field, or our removal type, with data that does not match the format.
        case malformed
    }

    /// Why reaction fields cannot be built.
    public enum BuildError: Error, Equatable {
        /// The hash is not 32 bytes.
        case invalidHash
        /// The text is not exactly one emoji.
        case invalidEmoji
    }

    /// The fields of a message that adds or changes a reaction.
    ///
    /// - Throws: `BuildError` when the hash or the emoji is not valid.
    public static func reactionFields(target: Data, emoji: String) throws -> [MsgPackPair] {
        guard target.count == messageHashLength else { throw BuildError.invalidHash }
        guard isSingleEmoji(emoji) else { throw BuildError.invalidEmoji }
        return [MsgPackPair(key: .int(reactionField), value: .map([
            MsgPackPair(key: .int(targetKey), value: .binary(Data(target))),
            MsgPackPair(key: .int(contentKey), value: .binary(Data(emoji.utf8))),
        ]))]
    }

    /// The fields of a message that withdraws a reaction.
    ///
    /// - Throws: `BuildError.invalidHash` when the hash is not 32 bytes.
    public static func removalFields(target: Data) throws -> [MsgPackPair] {
        guard target.count == messageHashLength else { throw BuildError.invalidHash }
        // Only an integer and a binary: encoding cannot fail.
        let data = (try? MsgPack.encode(.array([.int(Kind.removal.rawValue), .binary(Data(target))]))) ?? Data()
        return [
            MsgPackPair(key: .int(customTypeField), value: .string(customType)),
            MsgPackPair(key: .int(customDataField), value: .binary(data)),
        ]
    }

    /// Reads the reaction, if any, of a message's fields (`LXMFMessage.Unpacked.fields`). The
    /// standard field wins over the removal extension when both are present.
    public static func parse(fields: MsgPackValue) -> Content {
        guard case .map = fields else { return .none }
        if let value = fields.mapValue(forIntKey: reactionField) {
            guard case .map = value,
                  let target = value.mapValue(forIntKey: targetKey)?.binaryValue, target.count == messageHashLength,
                  let bytes = value.mapValue(forIntKey: contentKey)?.bytesValue, bytes.count <= maximumEmojiLength,
                  let emoji = String(data: bytes, encoding: .utf8), isSingleEmoji(emoji) else { return .malformed }
            return .reaction(target: Data(target), emoji: emoji)
        }
        guard let type = fields.mapValue(forIntKey: customTypeField)?.bytesValue, type == Data(customType.utf8) else {
            return .none
        }
        guard let data = fields.mapValue(forIntKey: customDataField)?.binaryValue, data.count <= maximumDataLength,
              let items = (try? MsgPack.decode(data))?.arrayValue, let kindNumber = items.first?.intValue else {
            return .malformed
        }
        guard let kind = Kind(rawValue: kindNumber) else { return .none }
        switch kind {
        case .removal:
            guard items.count >= 2, let target = items[1].binaryValue, target.count == messageHashLength else {
                return .malformed
            }
            return .removal(target: Data(target))
        }
    }

    /// Whether `text` is exactly one emoji: one extended grapheme cluster of at most
    /// `maximumEmojiLength` UTF-8 bytes that starts with an emoji shown as such (by default, or
    /// followed by a variation selector, a keycap, a skin tone or a joined sequence), without
    /// control or bidirectional characters.
    public static func isSingleEmoji(_ text: String) -> Bool {
        guard !text.isEmpty, text.utf8.count <= maximumEmojiLength, text.count == 1,
              let first = text.unicodeScalars.first else { return false }
        for scalar in text.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator, .surrogate, .unassigned, .privateUse, .spaceSeparator:
                return false
            default:
                break
            }
            switch scalar.value {
            case 0x202A...0x202E, 0x2066...0x2069, 0x200E, 0x200F, 0x061C, 0xFEFF:
                return false
            default:
                break
            }
        }
        if first.properties.isEmojiPresentation { return true }
        return first.properties.isEmoji && text.unicodeScalars.count > 1
    }

    /// The fallback text for a reaction `emoji` that is new (no earlier reaction of the author to
    /// the message): "Reacted ❤️ to a message."
    public static func addedFallback(_ emoji: String) -> String {
        "Reacted \(emoji) to a message."
    }

    /// The fallback text for a reaction that replaces an earlier one: "Changed reaction to 👍."
    public static func changedFallback(_ emoji: String) -> String {
        "Changed reaction to \(emoji)."
    }

    /// The fallback text for a removal.
    public static let removedFallback = "Removed a reaction."
}
