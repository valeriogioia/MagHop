// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CryptoKit
import Foundation

/// Why a key file could not be imported. Descriptions never contain key material.
public enum IdentityKeyImportError: Error, Equatable, Sendable, CustomStringConvertible {
    /// The file is empty, or holds only whitespace.
    case empty
    /// The file is larger than `IdentityKeyImport.maximumFileSize`. Carries its length.
    case tooLarge(Int)
    /// The file is not text and does not hold exactly 64 bytes. Carries its length.
    case invalidLength(Int)
    /// The file is text, but not a 64-byte key in hexadecimal, Base32 or Base64.
    case unrecognizedFormat
    /// The text has the length of an encoded key but does not decode cleanly: mixed alphabets,
    /// misplaced padding or nonzero unused bits.
    case invalidEncoding
    /// One half of the key is all zeros: a publicly known key, never a real identity.
    case weakKey
    /// The bytes do not give usable X25519 and Ed25519 keys.
    case derivationFailed
    /// The file cannot be read.
    case unreadable

    /// A short description for logs and the command line.
    public var description: String {
        switch self {
        case .empty:
            return "the key file is empty"
        case .tooLarge(let length):
            return "the key file holds \(length) bytes or more, too many for a Reticulum identity key"
        case .invalidLength(let length):
            return "the key file holds \(length) bytes, not a 64-byte Reticulum identity key"
        case .unrecognizedFormat:
            return "the key file is not a 64-byte key in binary, hexadecimal, Base32 or Base64"
        case .invalidEncoding:
            return "the encoded key in the file is damaged"
        case .weakKey:
            return "the key file holds an all-zero key"
        case .derivationFailed:
            return "the key file does not hold usable X25519 and Ed25519 keys"
        case .unreadable:
            return "the key file cannot be read"
        }
    }
}

/// How the key was written in an imported file.
public enum IdentityKeyEncoding: String, Sendable, Equatable {
    /// The 64 raw bytes, as written by `RNS.Identity.to_file`.
    case binary
    /// 128 hexadecimal digits, in either case.
    case hexadecimal
    /// RFC 4648 Base32 (103 characters, or 104 with padding), in either case.
    case base32
    /// RFC 4648 Base64, standard or URL-safe (86 characters, or 88 with padding).
    case base64
}

/// A key read from a file, validated and ready to install.
public struct ImportedIdentityKey: Sendable, Equatable, CustomStringConvertible {
    /// The identity the key gives.
    public let identity: Identity
    /// How the key was written in the file.
    public let encoding: IdentityKeyEncoding

    /// The identity hash only; the key never appears in descriptions.
    public var description: String {
        "ImportedIdentityKey <\(identity.hash.hex), \(encoding.rawValue)>"
    }
}

/// Reads a Reticulum identity from a key file made by another app (another LXMF client, the
/// Python tools): the 64-byte private key of `RNS.Identity.to_file` (X25519 private key, then
/// Ed25519 seed), or the same bytes as hexadecimal, Base32 or Base64 text.
///
/// Every input is untrusted. The size is bounded before anything is decoded, decoding is
/// strict, and the key is accepted only after both key pairs were derived and exercised.
public enum IdentityKeyImport {
    /// The largest file accepted, in bytes: room for an encoded key with generous whitespace.
    public static let maximumFileSize = 4096

    /// Parses and validates the contents of a key file.
    ///
    /// - Throws: `IdentityKeyImportError` describing the first problem found.
    public static func parse(_ data: Data) throws(IdentityKeyImportError) -> ImportedIdentityKey {
        let bytes = [UInt8](data)
        guard !bytes.isEmpty else { throw .empty }
        guard bytes.count <= maximumFileSize else { throw .tooLarge(bytes.count) }
        // An encoded 64-byte key is at least 86 characters, so 64 bytes are always the raw key.
        if bytes.count == Identity.keyLength {
            return ImportedIdentityKey(identity: try validate(Data(bytes)), encoding: .binary)
        }
        guard let text = String(bytes: bytes, encoding: .utf8) else {
            throw .invalidLength(bytes.count)
        }
        let (key, encoding) = try decodeText(text)
        return ImportedIdentityKey(identity: try validate(key), encoding: encoding)
    }

    /// Reads at most `maximumFileSize + 1` bytes of the file at `url` and parses them.
    ///
    /// Opens security-scoped URLs, such as those of the Files picker, for the duration of the read.
    public static func read(contentsOf url: URL) throws(IdentityKeyImportError) -> ImportedIdentityKey {
        try parse(try readFile(at: url))
    }

    /// Reads at most `maximumFileSize + 1` bytes of the file at `url`, throwing `.tooLarge`
    /// for a larger one and `.unreadable` when it cannot be read.
    public static func readFile(at url: URL) throws(IdentityKeyImportError) -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped {
                url.stopAccessingSecurityScopedResource()
            }
        }
        let data: Data
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            data = try handle.read(upToCount: maximumFileSize + 1) ?? Data()
        } catch {
            throw .unreadable
        }
        guard data.count <= maximumFileSize else { throw .tooLarge(data.count) }
        return data
    }

    /// The longest pasted text accepted, in UTF-8 bytes: room for a key with generous whitespace.
    public static let maximumPastedLength = 1024

    /// Parses and validates a private key pasted as text, after an explicit Paste action.
    ///
    /// Stricter than a key file: only 128 hexadecimal digits, or standard RFC 4648 Base64 (with
    /// or without its padding) that decodes to exactly 64 bytes. Whitespace and line breaks are
    /// ignored. Base32, URL-safe Base64 and public addresses are refused.
    ///
    /// - Throws: `IdentityKeyImportError` describing the first problem found.
    public static func parsePasted(_ text: String) throws(IdentityKeyImportError) -> ImportedIdentityKey {
        guard text.utf8.count <= maximumPastedLength else { throw .tooLarge(text.utf8.count) }
        let (key, encoding) = try decodePastedText(text)
        return ImportedIdentityKey(identity: try validate(key), encoding: encoding)
    }

    /// Decodes pasted text: 128 hexadecimal digits or standard Base64 of 64 bytes.
    ///
    /// - Returns: The 64 decoded bytes, not yet validated as keys, and the encoding found.
    public static func decodePastedText(_ text: String) throws(IdentityKeyImportError) -> (Data, IdentityKeyEncoding) {
        let characters = Array(text.unicodeScalars.filter {
            !CharacterSet.whitespacesAndNewlines.contains($0) && $0 != "\u{FEFF}"
        })
        guard !characters.isEmpty else { throw .empty }
        guard characters.allSatisfy({ $0.value > 0x20 && $0.value < 0x7F }) else { throw .unrecognizedFormat }
        let ascii = characters.map { UInt8($0.value) }
        let unpadded = ascii.prefix { $0 != UInt8(ascii: "=") }
        let padding = ascii.count - unpadded.count
        guard ascii[unpadded.count...].allSatisfy({ $0 == UInt8(ascii: "=") }) else { throw .invalidEncoding }

        switch (unpadded.count, padding) {
        case (128, 0):
            return (try decodeHex(Array(unpadded)), .hexadecimal)
        case (86, 0), (86, 2):
            // Standard alphabet only: a pasted key with "-" or "_" is not standard Base64.
            guard !unpadded.contains(where: { $0 == UInt8(ascii: "-") || $0 == UInt8(ascii: "_") }) else {
                throw .unrecognizedFormat
            }
            return (try decodeBase64(Array(unpadded)), .base64)
        default:
            throw .unrecognizedFormat
        }
    }

    /// Decodes a key written as text: whitespace anywhere (line breaks, spaces) and a leading
    /// byte order mark are ignored; the encoding is chosen by the exact length of a 64-byte key.
    ///
    /// - Returns: The 64 decoded bytes, not yet validated as keys, and the encoding found.
    public static func decodeText(_ text: String) throws(IdentityKeyImportError) -> (Data, IdentityKeyEncoding) {
        let characters = Array(text.unicodeScalars.filter {
            !CharacterSet.whitespacesAndNewlines.contains($0) && $0 != "\u{FEFF}"
        })
        guard !characters.isEmpty else { throw .empty }
        // Anything outside printable ASCII is no encoding of a key.
        guard characters.allSatisfy({ $0.value > 0x20 && $0.value < 0x7F }) else { throw .unrecognizedFormat }
        let ascii = characters.map { UInt8($0.value) }
        let unpadded = ascii.prefix { $0 != UInt8(ascii: "=") }
        let padding = ascii.count - unpadded.count
        // Padding may only close the text.
        guard ascii[unpadded.count...].allSatisfy({ $0 == UInt8(ascii: "=") }) else { throw .invalidEncoding }

        switch (unpadded.count, padding) {
        case (128, 0):
            return (try decodeHex(Array(unpadded)), .hexadecimal)
        case (103, 0), (103, 1):
            return (try decodeBase32(Array(unpadded)), .base32)
        case (86, 0), (86, 2):
            return (try decodeBase64(Array(unpadded)), .base64)
        default:
            throw .unrecognizedFormat
        }
    }

    /// Checks that `key` is a usable 64-byte private key and returns its identity.
    ///
    /// Beyond the length, refuses halves that are all zeros, derives both public keys, and
    /// exercises them: an Ed25519 signature must verify against the derived public key, and an
    /// X25519 agreement with a fresh ephemeral key must give the same secret on both sides.
    public static func validate(_ key: Data) throws(IdentityKeyImportError) -> Identity {
        guard key.count == Identity.keyLength else { throw .invalidLength(key.count) }
        let encryptionPart = key.prefix(32)
        let signingPart = key.suffix(32)
        guard encryptionPart.contains(where: { $0 != 0 }), signingPart.contains(where: { $0 != 0 }) else {
            throw .weakKey
        }
        let identity: Identity
        do {
            identity = try Identity(privateKey: key)
        } catch {
            throw .derivationFailed
        }
        guard identity.privateKey == key, identity.publicKey.count == Identity.keyLength else {
            throw .derivationFailed
        }

        // Signing: the derived Ed25519 public key must verify a signature of the seed.
        let probe = Data("rnskit identity import probe".utf8)
        guard let signature = try? identity.sign(probe), identity.verify(signature: signature, for: probe) else {
            throw .derivationFailed
        }

        // Encryption: the derived X25519 public key must agree with the private key.
        do {
            let privateKey = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: encryptionPart)
            let publicKey = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: identity.publicKey.prefix(32))
            let ephemeral = Curve25519.KeyAgreement.PrivateKey()
            let ours = try privateKey.sharedSecretFromKeyAgreement(with: ephemeral.publicKey)
            let theirs = try ephemeral.sharedSecretFromKeyAgreement(with: publicKey)
            let oursBytes = ours.withUnsafeBytes { Data($0) }
            let theirsBytes = theirs.withUnsafeBytes { Data($0) }
            guard oursBytes == theirsBytes, oursBytes.contains(where: { $0 != 0 }) else {
                throw IdentityKeyImportError.derivationFailed
            }
        } catch {
            throw .derivationFailed
        }
        return identity
    }

    // MARK: Decoders

    /// Decodes hexadecimal digits in either case.
    static func decodeHex(_ digits: [UInt8]) throws(IdentityKeyImportError) -> Data {
        guard digits.count.isMultiple(of: 2) else { throw .invalidEncoding }
        var out = Data(capacity: digits.count / 2)
        var index = 0
        while index < digits.count {
            guard let high = hexValue(digits[index]), let low = hexValue(digits[index + 1]) else {
                throw .unrecognizedFormat
            }
            out.append(high << 4 | low)
            index += 2
        }
        return out
    }

    /// The value of one hexadecimal digit.
    private static func hexValue(_ digit: UInt8) -> UInt8? {
        switch digit {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): return digit - UInt8(ascii: "0")
        case UInt8(ascii: "a")...UInt8(ascii: "f"): return digit - UInt8(ascii: "a") + 10
        case UInt8(ascii: "A")...UInt8(ascii: "F"): return digit - UInt8(ascii: "A") + 10
        default: return nil
        }
    }

    /// Decodes unpadded RFC 4648 Base32 in either case. The unused bits must be zero.
    static func decodeBase32(_ characters: [UInt8]) throws(IdentityKeyImportError) -> Data {
        try decodeBits(characters, bitsPerCharacter: 5) { character in
            switch character {
            case UInt8(ascii: "A")...UInt8(ascii: "Z"): return character - UInt8(ascii: "A")
            case UInt8(ascii: "a")...UInt8(ascii: "z"): return character - UInt8(ascii: "a")
            case UInt8(ascii: "2")...UInt8(ascii: "7"): return character - UInt8(ascii: "2") + 26
            default: return nil
            }
        }
    }

    /// Decodes unpadded RFC 4648 Base64, standard or URL-safe but not both mixed. The unused
    /// bits must be zero.
    static func decodeBase64(_ characters: [UInt8]) throws(IdentityKeyImportError) -> Data {
        let standard = characters.contains { $0 == UInt8(ascii: "+") || $0 == UInt8(ascii: "/") }
        let urlSafe = characters.contains { $0 == UInt8(ascii: "-") || $0 == UInt8(ascii: "_") }
        guard !(standard && urlSafe) else { throw .invalidEncoding }
        return try decodeBits(characters, bitsPerCharacter: 6) { character in
            switch character {
            case UInt8(ascii: "A")...UInt8(ascii: "Z"): return character - UInt8(ascii: "A")
            case UInt8(ascii: "a")...UInt8(ascii: "z"): return character - UInt8(ascii: "a") + 26
            case UInt8(ascii: "0")...UInt8(ascii: "9"): return character - UInt8(ascii: "0") + 52
            case UInt8(ascii: "+"), UInt8(ascii: "-"): return 62
            case UInt8(ascii: "/"), UInt8(ascii: "_"): return 63
            default: return nil
            }
        }
    }

    /// Packs `bitsPerCharacter` bits per character into bytes, refusing unknown characters and
    /// leftover bits that are not zero (a canonical encoding has none).
    private static func decodeBits(
        _ characters: [UInt8],
        bitsPerCharacter: Int,
        value: (UInt8) -> UInt8?
    ) throws(IdentityKeyImportError) -> Data {
        var out = Data(capacity: characters.count * bitsPerCharacter / 8)
        var buffer: UInt32 = 0
        var bits = 0
        for character in characters {
            guard let digit = value(character) else { throw .unrecognizedFormat }
            buffer = (buffer << UInt32(bitsPerCharacter)) | UInt32(digit)
            bits += bitsPerCharacter
            if bits >= 8 {
                bits -= 8
                out.append(UInt8(truncatingIfNeeded: buffer >> UInt32(bits)))
                buffer &= (1 << UInt32(bits)) - 1
            }
        }
        guard buffer == 0 else { throw .invalidEncoding }
        return out
    }
}
