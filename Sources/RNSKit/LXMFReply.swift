// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// Replies to a specific message, in the standard LXMF fields that the reference defines for them
/// (`LXMF.FIELD_REPLY_TO` 0x30 and `LXMF.FIELD_REPLY_QUOTE` 0x31, LXMF 1.3.2).
///
/// Wire format, inside the LXMF fields map of an ordinary message:
///
///     0x30 (FIELD_REPLY_TO):    bin(32)   the full LXMF hash (message ID) of the original
///     0x31 (FIELD_REPLY_QUOTE): bin       optional: a short excerpt of the original, UTF-8
///
/// The reply's own text stays in the content, so a client that ignores the fields still shows a
/// readable message. The reference names the original only by its hash: the receiver resolves it
/// against the messages it holds in the same conversation. The quote is a courtesy for clients
/// without the original; this package bounds it (`maximumQuoteLength`) and never sends the
/// original's attachments.
///
/// Every byte is untrusted: a reference that is not a 32-byte binary is reported as malformed
/// (the message itself stays readable), and a quote that is too long or not UTF-8 is dropped.
public enum LXMFReply {
    /// `LXMF.FIELD_REPLY_TO`: the full hash of the original message.
    public static let replyToField: Int64 = 0x30
    /// `LXMF.FIELD_REPLY_QUOTE`: an excerpt of the original, UTF-8 bytes.
    public static let replyQuoteField: Int64 = 0x31
    /// Length of an LXMF message hash.
    public static let messageHashLength = 32
    /// Longest excerpt this package sends, in UTF-8 bytes (an ellipsis included).
    public static let maximumQuoteLength = 160
    /// Longest excerpt accepted from the network, in UTF-8 bytes; a longer one is dropped.
    public static let maximumReceivedQuoteLength = 1024

    /// A reference to the original of a reply.
    public struct Reference: Sendable, Equatable, Hashable {
        /// The full LXMF hash of the original message (32 bytes).
        public let messageHash: Data
        /// The excerpt the sender attached, sanitized; nil when there was none or it was unusable.
        public let quote: String?

        /// Creates a reference.
        public init(messageHash: Data, quote: String? = nil) {
            self.messageHash = Data(messageHash)
            self.quote = quote
        }
    }

    /// What the fields of a message say about a reply.
    public enum Content: Sendable, Equatable {
        /// Not a reply.
        case none
        /// A reply to the message with this hash.
        case reference(Reference)
        /// A reply field that does not match the format: the original is unavailable.
        case malformed
    }

    /// Why reply fields cannot be built.
    public enum BuildError: Error, Equatable {
        /// The hash is not 32 bytes.
        case invalidHash
    }

    /// The fields entries of a reply to the message with `messageHash`, with `quote` (prepared
    /// with `excerpt(of:)`, or nil for none). A quote over `maximumQuoteLength` is cut.
    ///
    /// - Throws: `BuildError.invalidHash` when the hash is not 32 bytes.
    public static func fields(replyingTo messageHash: Data, quote: String? = nil) throws -> [MsgPackPair] {
        guard messageHash.count == messageHashLength else { throw BuildError.invalidHash }
        var pairs = [MsgPackPair(key: .int(replyToField), value: .binary(Data(messageHash)))]
        if let quote, let prepared = excerpt(of: quote) {
            pairs.append(MsgPackPair(key: .int(replyQuoteField), value: .binary(Data(prepared.utf8))))
        }
        return pairs
    }

    /// Reads the reply reference, if any, of a message's fields (`LXMFMessage.Unpacked.fields`).
    public static func parse(fields: MsgPackValue) -> Content {
        guard case .map = fields, let value = fields.mapValue(forIntKey: replyToField) else { return .none }
        guard let hash = value.binaryValue, hash.count == messageHashLength else { return .malformed }
        let quote = fields.mapValue(forIntKey: replyQuoteField)?.bytesValue.flatMap(sanitizeReceivedQuote)
        return .reference(Reference(messageHash: Data(hash), quote: quote))
    }

    /// A short excerpt of `text` for the quote field: line breaks and tabs become spaces, unsafe
    /// characters are removed, runs of spaces collapse, and the result is cut on a character
    /// boundary to `maximumQuoteLength` UTF-8 bytes, ending with an ellipsis when cut. Nil when
    /// nothing is left.
    public static func excerpt(of text: String) -> String? {
        let clean = collapsed(LXMFPersonalStatus.removingUnsafe(LXMFPersonalStatus.normalized(text)))
        guard !clean.isEmpty else { return nil }
        guard clean.utf8.count > maximumQuoteLength else { return clean }
        let ellipsis = "…"
        var result = ""
        var length = 0
        for character in clean {
            let size = character.utf8.count
            guard length + size + ellipsis.utf8.count <= maximumQuoteLength else { break }
            result.append(character)
            length += size
        }
        result = result.trimmingCharacters(in: .whitespaces)
        return result.isEmpty ? nil : result + ellipsis
    }

    /// A quote read from the network: valid UTF-8 of at most `maximumReceivedQuoteLength` bytes,
    /// with line breaks turned into spaces and unsafe characters removed. Nil when unusable.
    public static func sanitizeReceivedQuote(_ bytes: Data) -> String? {
        guard !bytes.isEmpty, bytes.count <= maximumReceivedQuoteLength else { return nil }
        let text = String(decoding: bytes, as: UTF8.self)
        guard text.utf8.elementsEqual(bytes) else { return nil }
        let clean = collapsed(LXMFPersonalStatus.removingUnsafe(LXMFPersonalStatus.normalized(text)))
        return clean.isEmpty ? nil : clean
    }

    /// The text trimmed, with every run of spaces reduced to one.
    private static func collapsed(_ text: String) -> String {
        var result = ""
        var previousWasSpace = false
        for character in text {
            if character == " " {
                if !previousWasSpace { result.append(character) }
                previousWasSpace = true
            } else {
                result.append(character)
                previousWasSpace = false
            }
        }
        return result.trimmingCharacters(in: .whitespaces)
    }
}
