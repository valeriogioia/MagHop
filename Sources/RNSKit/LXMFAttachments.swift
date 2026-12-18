// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// The LXMF field keys this package reads and writes (`LXMF.FIELD_*`, LXMF 1.3.2).
public enum LXMFField {
    /// A list of `[file name, bytes]` pairs (`FIELD_FILE_ATTACHMENTS`).
    public static let fileAttachments: Int64 = 0x05
    /// One image as `[format, bytes]` (`FIELD_IMAGE`).
    public static let image: Int64 = 0x06
    /// One audio clip as `[mode, bytes]` (`FIELD_AUDIO`).
    public static let audio: Int64 = 0x07
}

/// The audio modes of `FIELD_AUDIO` (`LXMF.AM_*`): Codec2 at a fixed bit rate, Opus in an Ogg
/// container or with a profile, or an application-specific format.
public enum LXMFAudioMode {
    /// Codec2 450 bit/s, pseudo-wideband (`AM_CODEC2_450PWB`).
    public static let codec2_450PWB: UInt8 = 0x01
    /// Codec2 450 bit/s (`AM_CODEC2_450`).
    public static let codec2_450: UInt8 = 0x02
    /// Codec2 700C (`AM_CODEC2_700C`).
    public static let codec2_700C: UInt8 = 0x03
    /// Codec2 1200 bit/s (`AM_CODEC2_1200`).
    public static let codec2_1200: UInt8 = 0x04
    /// Codec2 1300 bit/s (`AM_CODEC2_1300`).
    public static let codec2_1300: UInt8 = 0x05
    /// Codec2 1400 bit/s (`AM_CODEC2_1400`).
    public static let codec2_1400: UInt8 = 0x06
    /// Codec2 1600 bit/s (`AM_CODEC2_1600`).
    public static let codec2_1600: UInt8 = 0x07
    /// Codec2 2400 bit/s (`AM_CODEC2_2400`).
    public static let codec2_2400: UInt8 = 0x08
    /// Codec2 3200 bit/s (`AM_CODEC2_3200`).
    public static let codec2_3200: UInt8 = 0x09
    /// Opus in an Ogg container, as other LXMF clients record voice notes by default (`AM_OPUS_OGG`).
    public static let opusOgg: UInt8 = 0x10
    /// Opus, low bandwidth profile (`AM_OPUS_LBW`).
    public static let opusLBW: UInt8 = 0x11
    /// Opus, medium bandwidth profile (`AM_OPUS_MBW`).
    public static let opusMBW: UInt8 = 0x12
    /// Opus, push-to-talk profile (`AM_OPUS_PTT`).
    public static let opusPTT: UInt8 = 0x13
    /// Opus, real-time half duplex profile (`AM_OPUS_RT_HDX`).
    public static let opusRTHDX: UInt8 = 0x14
    /// Opus, real-time full duplex profile (`AM_OPUS_RT_FDX`).
    public static let opusRTFDX: UInt8 = 0x15
    /// Opus, standard profile (`AM_OPUS_STANDARD`).
    public static let opusStandard: UInt8 = 0x16
    /// Opus, high quality profile (`AM_OPUS_HQ`).
    public static let opusHQ: UInt8 = 0x17
    /// Opus, broadcast profile (`AM_OPUS_BROADCAST`).
    public static let opusBroadcast: UInt8 = 0x18
    /// Opus, lossless profile (`AM_OPUS_LOSSLESS`).
    public static let opusLossless: UInt8 = 0x19
    /// An application-specific format (`AM_CUSTOM`).
    public static let custom: UInt8 = 0xFF

    /// Whether `mode` is one of the Codec2 modes.
    public static func isCodec2(_ mode: UInt8) -> Bool {
        (codec2_450PWB ... codec2_3200).contains(mode)
    }

    /// Whether `mode` is one of the Opus modes.
    public static func isOpus(_ mode: UInt8) -> Bool {
        (opusOgg ... opusLossless).contains(mode)
    }

    /// A short name for the mode, for logs, Message info and the unsupported-audio reason
    /// ("Opus", "Opus LBW", "Codec2 1200").
    public static func name(_ mode: UInt8) -> String {
        switch mode {
        case codec2_450PWB: return "Codec2 450PWB"
        case codec2_450: return "Codec2 450"
        case codec2_700C: return "Codec2 700C"
        case codec2_1200: return "Codec2 1200"
        case codec2_1300: return "Codec2 1300"
        case codec2_1400: return "Codec2 1400"
        case codec2_1600: return "Codec2 1600"
        case codec2_2400: return "Codec2 2400"
        case codec2_3200: return "Codec2 3200"
        case opusOgg: return "Opus"
        case opusLBW: return "Opus LBW"
        case opusMBW: return "Opus MBW"
        case opusPTT: return "Opus PTT"
        case opusRTHDX: return "Opus RT HDX"
        case opusRTFDX: return "Opus RT FDX"
        case opusStandard: return "Opus Standard"
        case opusHQ: return "Opus HQ"
        case opusBroadcast: return "Opus Broadcast"
        case opusLossless: return "Opus Lossless"
        case custom: return "Custom audio"
        default: return "Audio mode \(mode)"
        }
    }
}

/// The attachment fields of one LXMF message, as other LXMF clients and the LXMF reference write them:
/// at most one `FIELD_IMAGE`, a list of named files in `FIELD_FILE_ATTACHMENTS`, and at most
/// one `FIELD_AUDIO`. They travel together with the title and the content text.
public struct LXMFAttachmentFields: Sendable, Equatable {
    /// One image: its format (a file extension such as "jpg" or "webp") and its bytes.
    public struct Image: Sendable, Equatable {
        /// The image format, as a lowercase file extension without a dot.
        public var format: String
        /// The encoded image.
        public var data: Data

        /// Creates an image field.
        public init(format: String, data: Data) {
            self.format = format
            self.data = data
        }
    }

    /// One named file.
    public struct File: Sendable, Equatable {
        /// The file name the sender gave it.
        public var name: String
        /// The file's bytes, unchanged.
        public var data: Data

        /// Creates a file entry.
        public init(name: String, data: Data) {
            self.name = name
            self.data = data
        }
    }

    /// One audio clip: its `LXMFAudioMode` and its bytes.
    public struct Audio: Sendable, Equatable {
        /// The audio mode (`LXMFAudioMode`).
        public var mode: UInt8
        /// The encoded audio.
        public var data: Data

        /// Creates an audio field.
        public init(mode: UInt8, data: Data) {
            self.mode = mode
            self.data = data
        }
    }

    /// The image, if any.
    public var image: Image?
    /// The named files, in order.
    public var files: [File]
    /// The audio clip, if any.
    public var audio: Audio?

    /// Creates attachment fields.
    public init(image: Image? = nil, files: [File] = [], audio: Audio? = nil) {
        self.image = image
        self.files = files
        self.audio = audio
    }

    /// Whether there is nothing attached.
    public var isEmpty: Bool {
        image == nil && files.isEmpty && audio == nil
    }

    /// Bytes of every attachment, without the field overhead.
    public var attachmentBytes: Int {
        (image?.data.count ?? 0) + files.reduce(0) { $0 + $1.data.count } + (audio?.data.count ?? 0)
    }

    /// The fields map entries, in ascending key order, as the reference packs them: names and
    /// formats as MessagePack strings, bytes as binary, the audio mode as an integer.
    public var pairs: [MsgPackPair] {
        var pairs: [MsgPackPair] = []
        if !files.isEmpty {
            let list = files.map { MsgPackValue.array([.string($0.name), .binary($0.data)]) }
            pairs.append(MsgPackPair(key: .int(LXMFField.fileAttachments), value: .array(list)))
        }
        if let image {
            pairs.append(MsgPackPair(key: .int(LXMFField.image), value: .array([.string(image.format), .binary(image.data)])))
        }
        if let audio {
            pairs.append(MsgPackPair(key: .int(LXMFField.audio), value: .array([.int(Int64(audio.mode)), .binary(audio.data)])))
        }
        return pairs
    }

    /// The result of reading attachment fields from a received message.
    public struct Decoded: Sendable, Equatable {
        /// The usable attachments.
        public var fields: LXMFAttachmentFields
        /// Entries of the attachment fields that were present but malformed, and were dropped.
        public var droppedEntries: Int
    }

    /// Longest file name kept, in UTF-8 bytes; longer names are shortened.
    public static let maximumNameLength = 255
    /// Longest image format kept, in UTF-8 bytes; longer formats are unusable.
    public static let maximumFormatLength = 16
    /// Most file entries read from one message; the rest are dropped.
    public static let maximumFiles = 64

    /// Reads the attachment fields from a received fields map. The value is untrusted: entries
    /// of the wrong shape are dropped and counted, names are made safe with `safeFileName`,
    /// and other fields are ignored. Strings and binary values are accepted for names and
    /// formats, as Python peers may send either.
    public static func decode(_ fields: MsgPackValue) -> Decoded {
        var result = LXMFAttachmentFields()
        var dropped = 0
        guard case .map = fields else { return Decoded(fields: result, droppedEntries: 0) }
        if let value = fields.mapValue(forIntKey: LXMFField.image) {
            if let items = value.arrayValue, items.count >= 2, let data = items[1].binaryValue,
               let format = text(items[0]).map(normalizedFormat), !format.isEmpty, format.utf8.count <= maximumFormatLength {
                result.image = Image(format: format, data: data)
            } else {
                dropped += 1
            }
        }
        if let value = fields.mapValue(forIntKey: LXMFField.fileAttachments) {
            if let list = value.arrayValue {
                for (index, entry) in list.enumerated() {
                    guard index < maximumFiles, let items = entry.arrayValue, items.count >= 2,
                          let data = items[1].binaryValue, let name = text(items[0]) else {
                        dropped += 1
                        continue
                    }
                    result.files.append(File(name: safeFileName(name), data: data))
                }
            } else {
                dropped += 1
            }
        }
        if let value = fields.mapValue(forIntKey: LXMFField.audio) {
            if let items = value.arrayValue, items.count >= 2, let mode = items[0].intValue, (0 ... 255).contains(mode),
               let data = items[1].binaryValue {
                result.audio = Audio(mode: UInt8(mode), data: data)
            } else {
                dropped += 1
            }
        }
        return Decoded(fields: result, droppedEntries: dropped)
    }

    /// A file name that is safe to show and to use as the last component of a path: path
    /// separators, control and bidirectional override characters are replaced, leading dots
    /// removed, and the name shortened to `maximumNameLength` bytes, keeping its extension.
    /// An empty result becomes "Attachment".
    public static func safeFileName(_ name: String) -> String {
        let forbidden: Set<Unicode.Scalar> = ["/", "\\", ":", "\u{0}"]
        var scalars = String.UnicodeScalarView()
        for scalar in name.unicodeScalars {
            let isControl = scalar.properties.generalCategory == .control || scalar.properties.generalCategory == .format
            scalars.append(forbidden.contains(scalar) || isControl ? "_" : scalar)
        }
        var cleaned = String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.hasPrefix(".") {
            cleaned.removeFirst()
        }
        if cleaned.utf8.count > maximumNameLength {
            var stem = cleaned
            var ext = ""
            if let dot = cleaned.lastIndex(of: "."), cleaned[dot...].utf8.count <= 16 {
                stem = String(cleaned[..<dot])
                ext = String(cleaned[dot...])
            }
            while stem.utf8.count + ext.utf8.count > maximumNameLength, !stem.isEmpty {
                stem.removeLast()
            }
            cleaned = stem + ext
        }
        return cleaned.isEmpty ? "Attachment" : cleaned
    }

    /// The text of a string or of valid UTF-8 binary.
    private static func text(_ value: MsgPackValue) -> String? {
        switch value {
        case .string(let text): return text
        case .binary(let data): return String(data: data, encoding: .utf8)
        default: return nil
        }
    }

    /// An image format as a lowercase extension: "image/webp", ".JPG" and "jpeg" become "webp",
    /// "jpg" and "jpg".
    private static func normalizedFormat(_ format: String) -> String {
        var value = format.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.hasPrefix("image/") { value.removeFirst("image/".count) }
        if value.hasPrefix(".") { value.removeFirst() }
        return value == "jpeg" ? "jpg" : value
    }
}

extension LXMFMessage {
    /// Creates a message with text and attachment fields.
    public init(
        destinationHash: Data,
        sourceHash: Data,
        timestamp: Double = Date().timeIntervalSince1970,
        title: String = "",
        content: String,
        attachments: LXMFAttachmentFields
    ) {
        self.init(
            destinationHash: destinationHash, sourceHash: sourceHash, timestamp: timestamp,
            title: title, content: content, fields: attachments.pairs
        )
    }

    /// Length of the packed message in bytes (`len(LXMessage.packed)`): the two hashes, the
    /// signature, and the payload, with a stamp when `withStamp` is true. It does not depend on
    /// the keys or the timestamp value, so it is exact before the message is signed.
    public func packedLength(withStamp: Bool = false) throws -> Int {
        let payload = try packedPayload().count
        // A 32-byte stamp adds one binary element (2 header bytes) to the payload array.
        let stamp = withStamp ? Self.stampLength + 2 : 0
        return 2 * Self.hashLength + Self.signatureLength + payload + stamp
    }

    /// Reads the attachment fields of a received message.
    public static func attachments(of message: Unpacked) -> LXMFAttachmentFields.Decoded {
        LXMFAttachmentFields.decode(message.fields)
    }
}

extension LXMFPropagatedMessage {
    /// Length of the stamped `lxmf_data` a propagation node checks against its limits
    /// (`LXMFPropagationNodeInfo.accepts(messageSize:)`) for a packed message of
    /// `packedLength` bytes: the destination hash, the encryption token of the packed message
    /// without its destination hash (ephemeral key, IV, PKCS#7-padded ciphertext, HMAC), and
    /// the propagation stamp. Exact, because only the padding depends on the length.
    public static func stampedLength(packedLength: Int) -> Int {
        let body = max(0, packedLength - LXMFMessage.hashLength)
        let ciphertext = (body / 16 + 1) * 16
        let token = 32 + 16 + ciphertext + 32
        return LXMFMessage.hashLength + token + LXMFPropagationStamp.length
    }
}
