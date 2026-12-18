// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CommonCrypto
import CryptoKit
import Foundation

/// RNS token (RNS/Cryptography/Token.py): AES-256-CBC + PKCS7, HMAC-SHA256.
///
/// A modified Fernet token without the version byte and the timestamp:
///
///     iv (16) | ciphertext (multiple of 16) | HMAC-SHA256(signingKey, iv | ciphertext) (32)
///
/// The key is split as the reference splits it: the first half is the HMAC
/// signing key, the second half the AES encryption key. A 64-byte key selects
/// AES-256-CBC, the mode that identities and links use. Like the reference,
/// a 32-byte key is also accepted and selects AES-128-CBC.
public struct Token: Sendable {
    public enum Error: Swift.Error, Equatable {
        /// The key is neither 64 nor 32 bytes long.
        case invalidKey
        /// The token is too short, its ciphertext is not a whole number of
        /// blocks, or its padding is not valid.
        case invalidToken
        /// The HMAC does not match: the token was not made with this key or was altered.
        case authenticationFailed
    }

    /// Length in bytes of the initialization vector.
    public static let ivLength = 16
    /// Length in bytes of the HMAC at the end of a token.
    public static let hmacLength = 32
    /// Bytes a token adds besides the padded plaintext (`Token.TOKEN_OVERHEAD`).
    public static let overhead = ivLength + hmacLength
    /// AES block size, also the PKCS7 block size.
    static let blockSize = kCCBlockSizeAES128

    private let signingKey: SymmetricKey
    private let encryptionKey: Data

    /// Creates a token for a 64-byte key (AES-256-CBC) or a 32-byte key (AES-128-CBC).
    /// - Throws: `Error.invalidKey` for any other length.
    public init(key: Data) throws {
        let bytes = Data(key)
        guard bytes.count == 64 || bytes.count == 32 else { throw Error.invalidKey }
        let half = bytes.count / 2
        signingKey = SymmetricKey(data: bytes.prefix(half))
        encryptionKey = Data(bytes.suffix(half))
    }

    /// Encrypts `plaintext` with a random initialization vector.
    public func encrypt(_ plaintext: Data) -> Data {
        var generator = SystemRandomNumberGenerator()
        let iv = Data((0 ..< Self.ivLength).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
        return encrypt(plaintext, iv: iv)
    }

    /// Deterministic variant for test vectors.
    ///
    /// - Precondition: `iv` is `ivLength` bytes long. A wrong length is a
    ///   programming error, not a property of received data.
    public func encrypt(_ plaintext: Data, iv: Data) -> Data {
        precondition(iv.count == Self.ivLength, "The initialization vector must be 16 bytes long")
        let iv = Data(iv)
        guard let ciphertext = Self.aesCBC(CCOperation(kCCEncrypt), Self.pad(Data(plaintext)), key: encryptionKey, iv: iv) else {
            // CBC without padding cannot fail on a whole number of blocks with a valid key and IV.
            preconditionFailure("AES-CBC encryption failed")
        }
        let signedParts = iv + ciphertext
        return signedParts + Data(HMAC<SHA256>.authenticationCode(for: signedParts, using: signingKey))
    }

    /// Checks the HMAC of `token`, then decrypts it and removes the padding.
    ///
    /// The token is untrusted: every length is checked before it is read.
    /// - Throws: `Error.invalidToken` or `Error.authenticationFailed`.
    public func decrypt(_ token: Data) throws -> Data {
        let bytes = Data(token)
        // The reference refuses tokens of 32 bytes or less before checking the HMAC.
        guard bytes.count > Self.hmacLength else { throw Error.invalidToken }
        let signedParts = bytes.prefix(bytes.count - Self.hmacLength)
        let received = bytes.suffix(Self.hmacLength)
        guard HMAC<SHA256>.isValidAuthenticationCode(received, authenticating: signedParts, using: signingKey) else {
            throw Error.authenticationFailed
        }
        guard signedParts.count > Self.ivLength else { throw Error.invalidToken }
        let iv = Data(signedParts.prefix(Self.ivLength))
        let ciphertext = Data(signedParts.dropFirst(Self.ivLength))
        guard !ciphertext.isEmpty, ciphertext.count % Self.blockSize == 0,
              let padded = Self.aesCBC(CCOperation(kCCDecrypt), ciphertext, key: encryptionKey, iv: iv) else {
            throw Error.invalidToken
        }
        return try Self.unpad(padded)
    }

    /// PKCS7 padding to the AES block size (`PKCS7.pad`): always adds 1 to 16 bytes.
    static func pad(_ data: Data) -> Data {
        let count = blockSize - data.count % blockSize
        return data + Data(repeating: UInt8(count), count: count)
    }

    /// Removes PKCS7 padding the way the reference does (`PKCS7.unpad`): only
    /// the last byte is read, and a value above the block size is refused.
    static func unpad(_ data: Data) throws -> Data {
        guard let last = data.last else { throw Error.invalidToken }
        let count = Int(last)
        guard count <= blockSize, count <= data.count else { throw Error.invalidToken }
        return Data(data.prefix(data.count - count))
    }

    /// Runs AES-CBC without padding over a whole number of blocks. Returns nil on failure.
    private static func aesCBC(_ operation: CCOperation, _ input: Data, key: Data, iv: Data) -> Data? {
        guard input.count % blockSize == 0, iv.count == ivLength,
              key.count == kCCKeySizeAES256 || key.count == kCCKeySizeAES128 else { return nil }
        var output = Data(count: input.count)
        var moved = 0
        let status = output.withUnsafeMutableBytes { outputBuffer in
            input.withUnsafeBytes { inputBuffer in
                key.withUnsafeBytes { keyBuffer in
                    iv.withUnsafeBytes { ivBuffer in
                        CCCrypt(
                            operation,
                            CCAlgorithm(kCCAlgorithmAES),
                            CCOptions(0),
                            keyBuffer.baseAddress, key.count,
                            ivBuffer.baseAddress,
                            inputBuffer.baseAddress, input.count,
                            outputBuffer.baseAddress, input.count,
                            &moved
                        )
                    }
                }
            }
        }
        guard status == CCCryptorStatus(kCCSuccess), moved == input.count else { return nil }
        return output
    }
}
