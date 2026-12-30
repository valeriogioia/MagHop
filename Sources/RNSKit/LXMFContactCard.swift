// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// Contact cards: the address of a third person, shared inside a chat.
///
/// LXMF defines no field for a contact. The card therefore is an extension of this package, an
/// entry of the map in `LXMF.FIELD_CUSTOM_META` (0xFD), next to the profile marker:
///
///     0xFD (FIELD_CUSTOM_META): { "rnskit.contact.v1": [ address (bin 16), name (str) ],
///                                 "rnskit.profile.v1": 2 }
///
/// - `address` is the person's `lxmf.delivery` destination hash.
/// - `name` is the name the person announces, 1 to `maximumNameLength` UTF-8 bytes; it is left
///   out when unknown. Nothing else about the person travels.
///
/// The custom type and data fields (0xFB, 0xFC) stay free for the delivery receipt marker, which
/// a card carries like any other message.
///
/// The content of the message is a readable text with the name and the complete address
/// (`fallbackText(destination:name:)`), for clients that do not know the card. The wording is part
/// of the format: a reader compares the content with it to find text the sender added.
///
/// Every byte is untrusted. A card with an address of another length, a name of the wrong type or
/// over the limit, or a repeated entry is reported as malformed, and the message stays an
/// ordinary text. Control and bidirectional characters are removed from the name. Elements after
/// the ones listed are ignored, so a later version may append more.
public enum LXMFContactCard {
    /// The key of the card in the custom meta map.
    public static let metaKey = "rnskit.contact.v1"
    /// Length of an `lxmf.delivery` destination hash.
    public static let addressLength = 16
    /// Largest name, in UTF-8 bytes. Names are also cut to `Announce.maxDisplayNameLength`
    /// characters, like announced ones.
    public static let maximumNameLength = 256
    /// Most elements accepted in the card array, the ones of later versions included.
    public static let maximumElements = 8

    /// A contact card read from a message.
    public struct Card: Sendable, Equatable, Hashable {
        /// The person's `lxmf.delivery` destination hash (16 bytes).
        public let destination: Data
        /// The person's public name, sanitized; nil when the sender did not know one.
        public let name: String?

        /// Creates a card.
        public init(destination: Data, name: String? = nil) {
            self.destination = Data(destination)
            self.name = name
        }
    }

    /// What the fields of a message say about a contact card.
    public enum Content: Sendable, Equatable {
        /// No card.
        case none
        /// A card.
        case card(Card)
        /// A card entry that does not match the format.
        case malformed
    }

    /// Why card fields cannot be built.
    public enum BuildError: Error, Equatable {
        /// The address is not 16 bytes.
        case invalidAddress
    }

    /// The fields of a card. The name is prepared with `publicName(_:)`.
    ///
    /// Add the profile marker with `LXMFMessage.addingMeta(_:)`: a second 0xFD entry would make the
    /// map unreadable for the reference.
    ///
    /// - Throws: `BuildError.invalidAddress` when the address is not 16 bytes.
    public static func fields(destination: Data, name: String?) throws -> [MsgPackPair] {
        guard destination.count == addressLength else { throw BuildError.invalidAddress }
        var items: [MsgPackValue] = [.binary(Data(destination))]
        if let name = name.flatMap(publicName) {
            items.append(.string(name))
        }
        return [MsgPackPair(
            key: .int(LXMFProfilePhoto.customMetaField), value: .map([MsgPackPair(key: .string(metaKey), value: .array(items))])
        )]
    }

    /// Reads the card, if any, of a message's fields (`LXMFMessage.Unpacked.fields`).
    public static func parse(fields: MsgPackValue) -> Content {
        guard let pairs = fields.mapValue else { return .none }
        let metas = pairs.filter { $0.key == .int(LXMFProfilePhoto.customMetaField) }
        let entries = metas.compactMap(\.value.mapValue).joined().filter { $0.key.bytesValue == Data(metaKey.utf8) }
        guard let entry = entries.first else { return .none }
        guard metas.count == 1, entries.count == 1, let items = entry.value.arrayValue, (1...maximumElements).contains(items.count),
              let address = items[0].binaryValue, address.count == addressLength else { return .malformed }
        guard items.count > 1 else { return .card(Card(destination: address)) }
        guard let name = items[1].stringValue, name.utf8.count <= maximumNameLength else { return .malformed }
        return .card(Card(destination: address, name: publicName(name)))
    }

    /// `name` as a card carries it: without control and bidirectional characters, on one line, with
    /// single spaces, and cut on a character boundary to the limits. Nil when nothing of it can be
    /// seen.
    public static func publicName(_ name: String) -> String? {
        // Breaks become spaces first: removing them would join two words.
        guard let clean = Announce.sanitize(LXMFPersonalStatus.normalized(String(name.prefix(maximumNameLength)))) else {
            return nil
        }
        var result = ""
        var length = 0
        for character in LXMFReply.collapsed(clean) {
            length += character.utf8.count
            guard length <= maximumNameLength else { break }
            result.append(character)
        }
        result = result.trimmingCharacters(in: .whitespaces)
        let isVisible = result.unicodeScalars.contains {
            !$0.properties.isDefaultIgnorableCodePoint && !$0.properties.isWhitespace
        }
        return isVisible ? result : nil
    }

    /// The content of a card message, which clients that do not know the card show:
    ///
    ///     Contact: Eli Brooks
    ///     LXMF address: 21c45d3883d3cc96d2102278c1ffa8dc
    ///
    /// or, without a name, `LXMF contact: 21c45d3883d3cc96d2102278c1ffa8dc`.
    public static func fallbackText(destination: Data, name: String?) -> String {
        guard let name else { return "LXMF contact: \(destination.hex)" }
        return "Contact: \(name)\nLXMF address: \(destination.hex)"
    }

    /// Whether `text` says only what the card says: it is the fallback text, apart from
    /// surrounding space and characters that cannot be seen.
    public static func isFallbackText(_ text: String, destination: Data, name: String?) -> Bool {
        let expected = fallbackText(destination: destination, name: name)
        // Bound the work on hostile input: more than this is text of its own.
        guard text.utf8.count <= expected.utf8.count * 4 else { return false }
        return comparable(text) == comparable(expected)
    }

    /// A text in the form `isFallbackText` compares.
    private static func comparable(_ text: String) -> String {
        LXMFReply.collapsed(LXMFPersonalStatus.removingUnsafe(LXMFPersonalStatus.normalized(text)))
    }
}

extension LXMFMessage {
    /// The same message with the entries of `meta`, the fields of a marker in
    /// `LXMF.FIELD_CUSTOM_META`, added to the map the message already has in that field, or as a
    /// new field when it has none. A MessagePack map with the same key twice is refused by the
    /// reference.
    public func addingMeta(_ meta: [MsgPackPair]) -> LXMFMessage {
        let key = MsgPackValue.int(LXMFProfilePhoto.customMetaField)
        guard let index = fields.firstIndex(where: { $0.key == key }), let existing = fields[index].value.mapValue else {
            return addingFields(meta)
        }
        var merged = fields
        merged[index] = MsgPackPair(key: key, value: .map(existing + meta.filter { $0.key == key }.flatMap { $0.value.mapValue ?? [] }))
        return LXMFMessage(copying: self, fields: merged + meta.filter { $0.key != key })
    }
}
