// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

// Byte layout of an identity backup file, versions 1 and 2.
//
// Every integer is big-endian. The header is authenticated: its bytes, from the magic
// to the payload length included, are the associated data of the AEAD.
//
//     offset  size  field
//     0       8     magic "RNSIDBK" followed by 0x00
//     8       2     format version, 1 or 2 (2 when written)
//     10      1     KDF id: 1 = PBKDF2-HMAC-SHA256
//     11      4     KDF iterations, 1 ... 20 000 000 (3 000 000 when written)
//     15      1     salt length S, 16 ... 64 (32 when written)
//     16      S     salt
//     16+S    1     AEAD id: 1 = AES-256-GCM
//     17+S    12    nonce
//     29+S    4     ciphertext length C, 1 ... 64 KiB
//     33+S    C     ciphertext
//     33+S+C  16    authentication tag, which ends the file
//
// The plaintext (the payload) of version 1 is 89 bytes:
//
//     0       1     payload version, 1
//     1       64    private key: X25519 private key (32) | Ed25519 seed (32)
//     65      16    lxmf.delivery destination hash of that key, as a check
//     81      8     creation time, whole seconds since 1970-01-01 UTC, signed
//
// The payload of version 2 adds the local block list of that identity:
//
//     0       1     payload version, 2
//     1       64    private key, as in version 1
//     65      16    lxmf.delivery destination hash, as in version 1
//     81      8     creation time, as in version 1
//     89      2     number N of blocked destinations, 0 ... 2048
//     91      16·N  blocked lxmf.delivery destination hashes, in strictly ascending byte order
//                   (so without duplicates), none equal to the address at offset 65
//
// The payload version always equals the format version of the header. A payload that breaks
// any rule above, a version-2 list included, fails the whole restore as malformed: a damaged
// list never silently drops restrictions.
//
// The key is derived from the backup password (Unicode NFC, then UTF-8) and the salt.
// A file that is ever written differently gets a new format version.

/// Errors of writing and reading identity backups. Descriptions never contain secret data.
public enum IdentityBackupError: Error, Equatable, Sendable, CustomStringConvertible {
    // Reading.

    /// The data does not start with the backup magic: it is some other kind of file.
    case notABackup
    /// The file is a backup of a format version this app cannot read.
    case unsupportedVersion(UInt16)
    /// The file names a key derivation or cipher this app does not know, or KDF
    /// parameters outside the accepted range.
    case unsupportedParameters
    /// The password is wrong, or the file was changed or damaged after it was written.
    /// The two cases cannot be told apart.
    case authenticationFailed
    /// The decrypted key does not derive the delivery address stored next to it.
    case addressMismatch
    /// The file ends before the end that its header announces.
    case truncated
    /// The file is larger than `IdentityBackupFormat.maximumFileSize`.
    case tooLarge
    /// The file is structurally invalid: a field holds an impossible value, or bytes
    /// follow the authentication tag.
    case malformed
    /// The file could not be read from storage.
    case unreadable

    // Writing, and both.

    /// No identity is saved, so there is nothing to back up.
    case noIdentity
    /// The saved private key could not be read, for example before the first unlock.
    case keyUnavailable
    /// The private key is not a valid identity key.
    case invalidKey
    /// The backup password is shorter than `BackupPassword.minimumLength` characters.
    case passwordTooShort
    /// The password-based key derivation failed.
    case keyDerivationFailed
    /// The system random number generator failed.
    case randomUnavailable
    /// The encryption failed.
    case encryptionFailed

    /// A short description that never contains secret data.
    public var description: String {
        switch self {
        case .notABackup:
            return "The file is not an identity backup."
        case .unsupportedVersion(let version):
            return "The backup uses format version \(version), which this app cannot read."
        case .unsupportedParameters:
            return "The backup uses encryption settings this app cannot read."
        case .authenticationFailed:
            return "The password is wrong or the backup is damaged."
        case .addressMismatch:
            return "The key in the backup does not match its address."
        case .truncated:
            return "The backup is incomplete."
        case .tooLarge:
            return "The file is too large to be an identity backup."
        case .malformed:
            return "The backup is damaged."
        case .unreadable:
            return "The backup could not be read."
        case .noIdentity:
            return "There is no identity to back up."
        case .keyUnavailable:
            return "The identity key could not be read."
        case .invalidKey:
            return "The identity key is not valid."
        case .passwordTooShort:
            return "The backup password is too short."
        case .keyDerivationFailed:
            return "The backup key could not be derived."
        case .randomUnavailable:
            return "Secure random numbers are unavailable."
        case .encryptionFailed:
            return "The backup could not be encrypted."
        }
    }
}

/// Constants and the binary encoding of identity backup files.
public enum IdentityBackupFormat {
    /// The first eight bytes of every backup file: "RNSIDBK" and a zero byte.
    public static let magic = Data([0x52, 0x4E, 0x53, 0x49, 0x44, 0x42, 0x4B, 0x00])
    /// The format version this app writes.
    public static let currentVersion: UInt16 = 2
    /// The format versions this app reads: version 1 (key only) and version 2 (key and block list).
    public static let readableVersions: ClosedRange<UInt16> = 1...2
    /// The most blocked destinations a backup holds (32 KiB of hashes).
    public static let maximumBlockedDestinations = 2048
    /// The largest file the reader accepts. Real backups are under 200 bytes.
    public static let maximumFileSize = 64 * 1024

    /// The iteration count of the PBKDF2 key derivation written into new backups.
    ///
    /// Measured on an Apple M1 (the Firestorm cores of the A14): 3 000 000 iterations of
    /// PBKDF2-HMAC-SHA256 through CommonCrypto take about 0.63 s, so about 0.6 to 1 s on
    /// the iPhones that run iOS 26. OWASP recommends at least 600 000.
    public static let defaultIterations: UInt32 = 3_000_000
    /// The largest iteration count the reader accepts, so that a crafted file cannot
    /// keep the device busy for minutes. About 4 s on an Apple M1.
    public static let maximumIterations: UInt32 = 20_000_000
    /// The salt length written into new backups.
    public static let defaultSaltLength = 32
    /// The accepted salt lengths.
    public static let saltLengths = 16...64
    /// The nonce length of AES-GCM.
    public static let nonceLength = 12
    /// The tag length of AES-GCM.
    public static let tagLength = 16
    /// The length of the key derived from the password: AES-256.
    public static let derivedKeyLength = 32

    /// Password-based key derivations a backup can name.
    public enum KDF: UInt8, Sendable, Equatable {
        /// PBKDF2 with HMAC-SHA256, a 32-byte output, and the header's iteration count.
        case pbkdf2SHA256 = 1
    }

    /// Authenticated ciphers a backup can name.
    public enum AEAD: UInt8, Sendable, Equatable {
        /// AES-256-GCM with a 12-byte nonce and a 16-byte tag.
        case aes256GCM = 1
    }

    /// The authenticated, unencrypted header of a backup file. It holds no secret.
    public struct Header: Sendable, Equatable {
        /// The format version.
        public var version: UInt16
        /// The password-based key derivation.
        public var kdf: KDF
        /// The iteration count of the key derivation.
        public var iterations: UInt32
        /// The random salt of the key derivation.
        public var salt: Data
        /// The cipher.
        public var aead: AEAD
        /// The random nonce of the cipher.
        public var nonce: Data
        /// The length of the ciphertext, without the tag.
        public var ciphertextLength: UInt32

        /// The encoded header: the bytes that start the file and that the AEAD authenticates.
        public var encoded: Data {
            var out = IdentityBackupFormat.magic
            out.appendBigEndian(version)
            out.append(kdf.rawValue)
            out.appendBigEndian(iterations)
            out.append(UInt8(truncatingIfNeeded: salt.count))
            out.append(salt)
            out.append(aead.rawValue)
            out.append(nonce)
            out.appendBigEndian(ciphertextLength)
            return out
        }
    }

    /// A parsed backup file whose authentication is not checked yet.
    struct SealedFile {
        /// The header.
        var header: Header
        /// The exact header bytes of the file, used as associated data.
        var headerBytes: Data
        /// The ciphertext.
        var ciphertext: Data
        /// The authentication tag.
        var tag: Data
    }

    /// Parses the structure of a backup file without decrypting it.
    ///
    /// Every length is checked before it is used, so malformed input throws an
    /// `IdentityBackupError` and never traps.
    static func parse(_ data: Data) throws(IdentityBackupError) -> SealedFile {
        guard data.count <= maximumFileSize else { throw .tooLarge }
        var reader = ByteReader(Array(data))

        // A short file that is still a prefix of the magic was cut off; anything else
        // that does not start with the magic is another kind of file.
        guard let start = reader.read(magic.count) else {
            if magic.starts(with: reader.remaining) { throw .truncated }
            throw .notABackup
        }
        guard Data(start) == magic else { throw .notABackup }
        guard let version = reader.readUInt16() else { throw .truncated }
        guard readableVersions.contains(version) else { throw .unsupportedVersion(version) }

        guard let kdfID = reader.readUInt8(), let iterations = reader.readUInt32() else { throw .truncated }
        guard let kdf = KDF(rawValue: kdfID), (1...maximumIterations).contains(iterations) else {
            throw .unsupportedParameters
        }
        guard let saltLength = reader.readUInt8() else { throw .truncated }
        guard saltLengths.contains(Int(saltLength)) else { throw .malformed }
        guard let salt = reader.read(Int(saltLength)), let aeadID = reader.readUInt8() else { throw .truncated }
        guard let aead = AEAD(rawValue: aeadID) else { throw .unsupportedParameters }
        guard let nonce = reader.read(nonceLength), let ciphertextLength = reader.readUInt32() else {
            throw .truncated
        }
        guard ciphertextLength >= 1, ciphertextLength <= UInt32(maximumFileSize) else { throw .malformed }
        let headerLength = reader.offset

        let bodyLength = Int(ciphertextLength) + tagLength
        guard reader.remaining.count >= bodyLength else { throw .truncated }
        guard reader.remaining.count == bodyLength else { throw .malformed }
        guard let ciphertext = reader.read(Int(ciphertextLength)), let tag = reader.read(tagLength) else {
            throw .truncated
        }

        let header = Header(
            version: version,
            kdf: kdf,
            iterations: iterations,
            salt: Data(salt),
            aead: aead,
            nonce: Data(nonce),
            ciphertextLength: ciphertextLength
        )
        return SealedFile(
            header: header,
            headerBytes: Data(data.prefix(headerLength)),
            ciphertext: Data(ciphertext),
            tag: Data(tag)
        )
    }
}

/// The decrypted content of a backup.
struct IdentityBackupPayload {
    /// The payload version this app writes.
    static let currentVersion: UInt8 = 2
    /// The length of an encoded payload of version 1.
    static let encodedLength = 1 + 64 + 16 + 8
    /// The length of an encoded payload of version 2 without blocked destinations.
    static let baseLengthV2 = encodedLength + 2
    /// Length of one blocked destination hash.
    static let destinationLength = 16

    /// The payload version.
    var version: UInt8 = IdentityBackupPayload.currentVersion
    /// The 64-byte private key in the reference layout. Secret.
    var privateKey: Data
    /// The lxmf.delivery destination hash that the key derives.
    var deliveryAddress: Data
    /// When the backup was made, in whole seconds since 1970.
    var createdAtSeconds: Int64
    /// The blocked lxmf.delivery destinations, in strictly ascending byte order. Always empty
    /// in version 1.
    var blockedDestinations: [Data] = []

    /// The length of the encoded payload.
    var encodedCount: Int {
        version == 1 ? Self.encodedLength : Self.baseLengthV2 + Self.destinationLength * blockedDestinations.count
    }

    /// Encodes the payload. The caller owns the result and must zero it.
    func encoded() -> Data {
        var out = Data(capacity: encodedCount)
        out.append(version)
        out.append(privateKey)
        out.append(deliveryAddress)
        out.appendBigEndian(UInt64(bitPattern: createdAtSeconds))
        if version >= 2 {
            out.appendBigEndian(UInt16(truncatingIfNeeded: blockedDestinations.count))
            for destination in blockedDestinations {
                out.append(destination)
            }
        }
        return out
    }

    /// The blocked destinations a payload stores: 16-byte hashes only, without `ownAddress`,
    /// deduplicated and sorted in ascending byte order.
    static func normalizedBlockList(_ destinations: some Sequence<Data>, ownAddress: Data) -> [Data] {
        let unique = Set(destinations.filter { $0.count == destinationLength && $0 != ownAddress }.map { Data($0) })
        return unique.sorted { $0.lexicographicallyPrecedes($1) }
    }

    /// Decodes a payload, checking its version against the header's `formatVersion` and every
    /// length, and, in version 2, the count, order and content of the block list.
    ///
    /// The fields are copied straight out of `bytes`, which the caller zeros afterwards;
    /// no other copy of the private key is left behind.
    static func decode(_ bytes: Data, formatVersion: UInt16 = 1) throws(IdentityBackupError) -> IdentityBackupPayload {
        guard let version = bytes.first else { throw .malformed }
        guard version == 1 || version == 2 else { throw .unsupportedVersion(UInt16(version)) }
        guard UInt16(version) == formatVersion else { throw .malformed }
        let base = bytes.startIndex
        let keyRange = (base + 1)..<(base + 65)
        let addressRange = keyRange.upperBound..<(keyRange.upperBound + 16)
        let timeRange = addressRange.upperBound..<(addressRange.upperBound + 8)
        var blocked: [Data] = []
        if version == 1 {
            guard bytes.count == encodedLength else { throw .malformed }
        } else {
            guard bytes.count >= baseLengthV2 else { throw .malformed }
            let countIndex = timeRange.upperBound
            let count = Int(bytes[countIndex]) << 8 | Int(bytes[countIndex + 1])
            guard count <= IdentityBackupFormat.maximumBlockedDestinations,
                  bytes.count == baseLengthV2 + destinationLength * count else { throw .malformed }
            let address = bytes.subdata(in: addressRange)
            var previous: Data?
            blocked.reserveCapacity(count)
            for index in 0..<count {
                let start = base + baseLengthV2 + index * destinationLength
                let destination = bytes.subdata(in: start..<(start + destinationLength))
                if let previous, !previous.lexicographicallyPrecedes(destination) { throw .malformed }
                guard destination != address else { throw .malformed }
                blocked.append(destination)
                previous = destination
            }
        }
        let seconds = bytes[timeRange].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        return IdentityBackupPayload(
            version: version,
            privateKey: bytes.subdata(in: keyRange),
            deliveryAddress: bytes.subdata(in: addressRange),
            createdAtSeconds: Int64(bitPattern: seconds),
            blockedDestinations: blocked
        )
    }

    /// Converts a date to whole seconds since 1970, clamped so that the conversion never traps.
    static func seconds(from date: Date) -> Int64 {
        let interval = date.timeIntervalSince1970
        guard interval.isFinite else { return 0 }
        let limit = 1e15
        return Int64(min(max(interval, -limit), limit).rounded(.down))
    }
}

/// Reads fields from a byte array, returning nil instead of reading past its end.
struct ByteReader {
    /// The bytes being read.
    private let bytes: [UInt8]
    /// The position of the next byte to read.
    private(set) var offset = 0

    /// Creates a reader positioned at the first byte.
    init(_ bytes: [UInt8]) {
        self.bytes = bytes
    }

    /// The bytes not read yet.
    var remaining: ArraySlice<UInt8> {
        bytes[offset...]
    }

    /// Reads `count` bytes, or returns nil without moving when fewer remain.
    mutating func read(_ count: Int) -> ArraySlice<UInt8>? {
        guard count >= 0, bytes.count - offset >= count else { return nil }
        defer { offset += count }
        return bytes[offset..<(offset + count)]
    }

    /// Reads one byte.
    mutating func readUInt8() -> UInt8? {
        read(1)?.first
    }

    /// Reads a big-endian 16-bit integer.
    mutating func readUInt16() -> UInt16? {
        read(2).map { $0.reduce(0) { $0 << 8 | UInt16($1) } }
    }

    /// Reads a big-endian 32-bit integer.
    mutating func readUInt32() -> UInt32? {
        read(4).map { $0.reduce(0) { $0 << 8 | UInt32($1) } }
    }

}

extension Data {
    /// Appends `value` in big-endian byte order.
    mutating func appendBigEndian<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) }
    }

    /// Overwrites the bytes with zeros in place, in a way the compiler does not remove.
    ///
    /// Only this buffer is cleared: copies made earlier by the system are out of reach.
    mutating func secureZero() {
        let count = self.count
        guard count > 0 else { return }
        withUnsafeMutableBytes { buffer in
            guard let base = buffer.baseAddress else { return }
            _ = memset_s(base, count, 0, count)
        }
    }
}

extension Array where Element == UInt8 {
    /// Overwrites the bytes with zeros in place, in a way the compiler does not remove.
    mutating func secureZero() {
        let count = self.count
        guard count > 0 else { return }
        withUnsafeMutableBytes { buffer in
            guard let base = buffer.baseAddress else { return }
            _ = memset_s(base, count, 0, count)
        }
    }
}
