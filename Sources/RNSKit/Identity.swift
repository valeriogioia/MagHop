// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CryptoKit
import Foundation

/// A Reticulum identity held in memory: an X25519 key pair for encryption and
/// an Ed25519 key pair for signatures.
///
/// Key material uses the byte layout of the reference implementation
/// (`RNS.Identity.get_private_key` and `RNS.Identity.get_public_key`), so an
/// identity can be moved between this library and the Python tools:
///
///     private key (64) = X25519 private key (32) | Ed25519 seed (32)
///     public key  (64) = X25519 public key  (32) | Ed25519 public key (32)
///
/// The private key is what `RNS.Identity.to_file` writes and what
/// `RNS.Identity.from_bytes` reads.
public struct Identity: Sendable, Equatable {
    public enum KeyError: Error, Equatable {
        /// The private key is not 64 bytes long.
        case invalidLength
        /// The bytes are not usable as X25519 and Ed25519 private keys.
        case invalidKey
    }

    /// Length in bytes of the private key and of the public key.
    public static let keyLength = 64

    /// The private key in the reference layout. Keep it secret.
    public let privateKey: Data
    /// The public key in the reference layout, as carried by announces.
    public let publicKey: Data

    /// Hash of the identity: SHA-256 of the public key, truncated to 16 bytes.
    public var hash: Data {
        RNSHash.truncated(publicKey)
    }

    /// Creates an identity with new random keys.
    public init() {
        let encryptionKey = Curve25519.KeyAgreement.PrivateKey()
        let signingKey = Curve25519.Signing.PrivateKey()
        self.privateKey = encryptionKey.rawRepresentation + signingKey.rawRepresentation
        self.publicKey = encryptionKey.publicKey.rawRepresentation + signingKey.publicKey.rawRepresentation
    }

    /// Loads an identity from a private key in the reference layout.
    public init(privateKey: Data) throws(KeyError) {
        let bytes = Data(privateKey)
        guard bytes.count == Self.keyLength else { throw .invalidLength }
        guard let encryptionKey = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: bytes.prefix(32)),
              let signingKey = try? Curve25519.Signing.PrivateKey(rawRepresentation: bytes.suffix(32)) else {
            throw .invalidKey
        }
        self.privateKey = bytes
        self.publicKey = encryptionKey.publicKey.rawRepresentation + signingKey.publicKey.rawRepresentation
    }

    /// Signs a message with the Ed25519 key (`RNS.Identity.sign`).
    ///
    /// CryptoKit adds randomness to its Ed25519 signatures, so signing the same
    /// message twice gives two different signatures. Both verify everywhere.
    public func sign(_ message: Data) throws -> Data {
        let signingKey = try Curve25519.Signing.PrivateKey(rawRepresentation: privateKey.suffix(32))
        return try signingKey.signature(for: message)
    }

    /// Checks an Ed25519 signature against the public key of this identity (`RNS.Identity.validate`).
    public func verify(signature: Data, for message: Data) -> Bool {
        guard let signingKey = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKey.suffix(32)) else {
            return false
        }
        return signingKey.isValidSignature(signature, for: message)
    }

    /// Hash of the destination with the given full name that belongs to this
    /// identity, for example "lxmf.delivery" (`RNS.Destination.hash`).
    public func destinationHash(fullName: String) -> Data {
        RNSHash.truncated(RNSHash.nameHash(fullName) + hash)
    }

    /// Hash of the destination of a known aspect that belongs to this identity.
    public func destinationHash(for aspect: KnownAspect) -> Data {
        destinationHash(fullName: aspect.rawValue)
    }
}

extension Identity: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    /// The identity hash. The private key never appears in descriptions.
    public var description: String {
        "Identity <\(hash.hex)>"
    }

    /// The identity hash. The private key never appears in descriptions.
    public var debugDescription: String {
        description
    }

    /// A mirror that shows the identity hash only, so that `dump` and string
    /// interpolation of enclosing values do not print the private key.
    public var customMirror: Mirror {
        Mirror(self, children: ["hash": hash.hex], displayStyle: .struct)
    }
}
