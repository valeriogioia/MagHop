// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CryptoKit
import Foundation

/// Encryption to a Reticulum identity, as `RNS.Identity.encrypt` and
/// `RNS.Identity.decrypt` do it.
///
/// A fresh ephemeral X25519 key agrees a secret with the X25519 key of the
/// recipient, or with a ratchet key the recipient announced. HKDF-SHA256
/// (salt: the identity hash of the recipient, no context) turns the secret
/// into the 64-byte key of a `Token`. The result is:
///
///     ephemeral public key (32) | token (iv | ciphertext | hmac)
public enum IdentityEncryption {
    public enum Error: Swift.Error, Equatable {
        /// The public key of the recipient is not 64 bytes, or its X25519 half is not usable.
        case invalidPublicKey
        /// The ratchet public key is not a usable 32-byte X25519 key.
        case invalidRatchet
        /// The ephemeral private key is not a usable 32-byte X25519 key.
        case invalidEphemeralKey
        /// Key agreement failed, for example on a low-order public key.
        case keyAgreementFailed
    }

    /// Length in bytes of an X25519 public or private key, and of a ratchet.
    public static let x25519KeyLength = 32
    /// Length in bytes of the key derived for the token (`RNS.Identity.DERIVED_KEY_LENGTH`).
    public static let derivedKeyLength = 64

    /// Encrypts `plaintext` for the identity with the given public key, or for
    /// its ratchet when `ratchet` is given, with a random ephemeral key and IV.
    ///
    /// - Parameters:
    ///   - plaintext: The bytes to encrypt.
    ///   - recipientPublicKey: The 64-byte public key of the recipient identity.
    ///   - ratchet: The 32-byte ratchet public key from the latest announce of the
    ///     destination, or nil to encrypt to the identity key itself.
    public static func encrypt(_ plaintext: Data, recipientPublicKey: Data, ratchet: Data? = nil) throws -> Data {
        let ephemeral = Curve25519.KeyAgreement.PrivateKey()
        var generator = SystemRandomNumberGenerator()
        let iv = Data((0 ..< Token.ivLength).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
        return try encrypt(
            plaintext, recipientPublicKey: recipientPublicKey, ratchet: ratchet,
            ephemeralPrivateKey: ephemeral.rawRepresentation, iv: iv
        )
    }

    /// Deterministic variant for test vectors: the ephemeral private key and
    /// the IV are given instead of drawn at random. Never reuse them for real traffic.
    public static func encrypt(
        _ plaintext: Data,
        recipientPublicKey: Data,
        ratchet: Data?,
        ephemeralPrivateKey: Data,
        iv: Data
    ) throws -> Data {
        let publicKey = Data(recipientPublicKey)
        guard publicKey.count == Identity.keyLength else { throw Error.invalidPublicKey }
        let target: Curve25519.KeyAgreement.PublicKey
        if let ratchet {
            guard ratchet.count == x25519KeyLength,
                  let key = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: Data(ratchet)) else {
                throw Error.invalidRatchet
            }
            target = key
        } else {
            guard let key = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: publicKey.prefix(x25519KeyLength)) else {
                throw Error.invalidPublicKey
            }
            target = key
        }
        guard ephemeralPrivateKey.count == x25519KeyLength,
              let ephemeral = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: Data(ephemeralPrivateKey)) else {
            throw Error.invalidEphemeralKey
        }
        let key = try derivedKey(ephemeral, target, salt: RNSHash.truncated(publicKey))
        let token = try Token(key: key)
        return ephemeral.publicKey.rawRepresentation + token.encrypt(Data(plaintext), iv: Data(iv))
    }

    /// Decrypts a token made for `identity`, trying the given ratchet private
    /// keys first and then the identity key, as the reference does.
    ///
    /// The token is untrusted. Returns nil when it is too short, when no key
    /// opens it, or when `enforceRatchets` is true and no ratchet opens it.
    public static func decrypt(
        _ token: Data,
        identity: Identity,
        ratchetPrivateKeys: [Data] = [],
        enforceRatchets: Bool = false
    ) -> Data? {
        let bytes = Data(token)
        guard bytes.count > x25519KeyLength,
              let peer = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: bytes.prefix(x25519KeyLength)) else {
            return nil
        }
        let body = Data(bytes.dropFirst(x25519KeyLength))
        let salt = identity.hash
        for ratchet in ratchetPrivateKeys {
            guard let key = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: Data(ratchet)),
                  let derived = try? derivedKey(key, peer, salt: salt),
                  let plaintext = try? Token(key: derived).decrypt(body) else { continue }
            return plaintext
        }
        guard !enforceRatchets,
              let key = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: identity.privateKey.prefix(x25519KeyLength)),
              let derived = try? derivedKey(key, peer, salt: salt) else {
            return nil
        }
        return try? Token(key: derived).decrypt(body)
    }

    /// Identifier of a ratchet: the first 10 bytes of the SHA-256 of its public
    /// key (`RNS.Identity._get_ratchet_id`).
    public static func ratchetID(_ ratchetPublicKey: Data) -> Data {
        Data(RNSHash.full(Data(ratchetPublicKey)).prefix(RNSHash.nameHashLength))
    }

    /// The 64-byte token key: HKDF-SHA256 of the X25519 shared secret with the
    /// identity hash as salt and no context (`RNS.Cryptography.hkdf`).
    private static func derivedKey(
        _ privateKey: Curve25519.KeyAgreement.PrivateKey,
        _ publicKey: Curve25519.KeyAgreement.PublicKey,
        salt: Data
    ) throws -> Data {
        guard let secret = try? privateKey.sharedSecretFromKeyAgreement(with: publicKey) else {
            throw Error.keyAgreementFailed
        }
        let key = secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: salt, sharedInfo: Data(), outputByteCount: derivedKeyLength)
        return key.withUnsafeBytes { Data($0) }
    }
}
