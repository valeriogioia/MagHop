// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CommonCrypto
import CryptoKit
import Foundation
import RNSKit
import Security
import UniformTypeIdentifiers

/// An identity read back from a backup, ready to install. Nothing is installed yet.
///
/// The private key never appears in descriptions.
public struct RestoredIdentity: Sendable, Equatable, CustomStringConvertible {
    /// The identity, with both key components of the original.
    public let identity: Identity
    /// The lxmf.delivery destination hash of the identity, checked against the backup.
    public let deliveryAddress: Data
    /// When the backup was made, to the second.
    public let createdAt: Date
    /// The blocked lxmf.delivery destinations the backup holds, in ascending byte order. Empty
    /// for a version-1 backup, which predates blocking.
    public let blockedDestinations: [Data]
    /// The format version of the backup file.
    public let formatVersion: UInt16

    /// Creates a restored identity.
    public init(identity: Identity, deliveryAddress: Data, createdAt: Date, blockedDestinations: [Data] = [], formatVersion: UInt16 = IdentityBackupFormat.currentVersion) {
        self.identity = identity
        self.deliveryAddress = deliveryAddress
        self.createdAt = createdAt
        self.blockedDestinations = blockedDestinations
        self.formatVersion = formatVersion
    }

    /// The delivery address as the 32 lowercase hexadecimal digits that the app shows.
    public var deliveryAddressHex: String {
        deliveryAddress.hex
    }

    /// The delivery address only.
    public var description: String {
        "RestoredIdentity <\(deliveryAddress.hex)>"
    }
}

/// Encrypted, authenticated and versioned backups of the user's identity.
///
/// A backup holds the 64-byte private key (X25519 private key and Ed25519 seed, in the
/// order of `Identity.privateKey`), the lxmf.delivery address that key derives, the
/// creation time and, from format version 2, the identity's blocked destinations (addresses
/// only: no names, report drafts or messages). Chats, contacts, settings and the public name
/// are not in the file. Version 1 files remain readable and restore an empty block list.
/// See `IdentityBackupFormat` for the byte layout.
///
/// Design choices:
/// - **KDF.** CryptoKit has no password-based KDF, so the key comes from
///   PBKDF2-HMAC-SHA256 in CommonCrypto (`CCKeyDerivationPBKDF`), with a fresh 32-byte
///   salt per backup and `IdentityBackupFormat.defaultIterations` iterations. The KDF id,
///   iteration count and salt are in the header, so later versions can change them.
/// - **AEAD.** AES-256-GCM from CryptoKit, with a fresh random 12-byte nonce. Every
///   backup gets a new salt and therefore a new key, so a nonce is never reused with a
///   key. The whole header is the associated data: changing any header byte fails
///   authentication.
/// - **Check.** After decryption the key must derive the stored address.
///
/// Key derivation takes most of a second by design: call these functions off the main actor.
public enum IdentityBackup {
    /// The file name extension of backups.
    public static let fileExtension = "reticulumbackup"
    /// The file name to propose when saving a backup.
    public static let suggestedFileName = "MagHop identity.reticulumbackup"
    /// The uniform type identifier of backups. The app's Info.plist must export it.
    public static let typeIdentifier = "com.valeriogioia.maghop.identity-backup"

    // MARK: Writing

    /// Makes a backup file of `identity` and its blocked destinations, encrypted with `password`.
    ///
    /// The block list is deduplicated, sorted and stripped of the identity's own address; at most
    /// `IdentityBackupFormat.maximumBlockedDestinations` entries fit, more throw `.malformed`.
    /// Throws `IdentityBackupError.passwordTooShort` when the password has fewer than
    /// `BackupPassword.minimumLength` user-perceived characters. Each call uses a fresh
    /// salt and nonce, so two backups of the same identity differ.
    public static func makeBackup(
        of identity: Identity,
        password: String,
        blockedDestinations: [Data] = [],
        createdAt: Date = Date()
    ) throws(IdentityBackupError) -> Data {
        guard BackupPassword.isLongEnough(password) else { throw .passwordTooShort }
        let salt = try randomBytes(count: IdentityBackupFormat.defaultSaltLength)
        let nonce = try randomBytes(count: IdentityBackupFormat.nonceLength)
        return try seal(
            payload: payload(of: identity, blockedDestinations: blockedDestinations, createdAt: createdAt),
            password: password,
            iterations: IdentityBackupFormat.defaultIterations,
            salt: salt,
            nonce: nonce
        )
    }

    /// Makes a backup file of the private key saved in `secrets` under `account`, which
    /// is where `IdentityStore` keeps the app's identity.
    ///
    /// The key is only read: when none is saved this throws `IdentityBackupError.noIdentity`
    /// and never creates a replacement. A Keychain failure throws `.keyUnavailable`, and a
    /// saved key that is not valid throws `.invalidKey`.
    public static func makeBackup(
        fromKeyIn secrets: any SecretStore,
        account: String = IdentityStore.defaultAccount,
        password: String,
        blockedDestinations: [Data] = [],
        createdAt: Date = Date()
    ) throws(IdentityBackupError) -> Data {
        guard BackupPassword.isLongEnough(password) else { throw .passwordTooShort }
        let saved: Data?
        do {
            saved = try secrets.readSecret(account: account)
        } catch {
            throw .keyUnavailable
        }
        guard let saved else { throw .noIdentity }
        let identity: Identity
        do {
            identity = try Identity(privateKey: saved)
        } catch {
            throw .invalidKey
        }
        return try makeBackup(of: identity, password: password, blockedDestinations: blockedDestinations, createdAt: createdAt)
    }

    // MARK: Reading

    /// Reads the unencrypted header of a backup without a password.
    ///
    /// Use it to reject a file that is not a backup, too new, cut off or too large
    /// before asking for the password. It does not check authentication.
    public static func inspect(_ data: Data) throws(IdentityBackupError) -> IdentityBackupFormat.Header {
        try IdentityBackupFormat.parse(data).header
    }

    /// Decrypts a backup and returns the identity it holds, without installing it.
    ///
    /// The structure is checked first, then the password and the file's integrity
    /// (`.authenticationFailed` covers both), then the key and its address.
    public static func restore(_ data: Data, password: String) throws(IdentityBackupError) -> RestoredIdentity {
        let file = try IdentityBackupFormat.parse(data)
        // Every backup is written with a non-empty password.
        guard !password.isEmpty else { throw .authenticationFailed }
        let key = try deriveKey(password: password, salt: file.header.salt, iterations: file.header.iterations)
        var plaintext: Data
        do {
            let box = try AES.GCM.SealedBox(
                nonce: AES.GCM.Nonce(data: file.header.nonce),
                ciphertext: file.ciphertext,
                tag: file.tag
            )
            plaintext = try AES.GCM.open(box, using: key, authenticating: file.headerBytes)
        } catch {
            throw .authenticationFailed
        }
        defer { plaintext.secureZero() }

        var payload = try IdentityBackupPayload.decode(plaintext, formatVersion: file.header.version)
        let identity: Identity
        do {
            identity = try Identity(privateKey: payload.privateKey)
        } catch {
            payload.privateKey.secureZero()
            throw .invalidKey
        }
        let address = identity.destinationHash(for: .lxmfDelivery)
        guard address == payload.deliveryAddress else { throw .addressMismatch }
        return RestoredIdentity(
            identity: identity,
            deliveryAddress: address,
            createdAt: Date(timeIntervalSince1970: TimeInterval(payload.createdAtSeconds)),
            blockedDestinations: payload.blockedDestinations,
            formatVersion: file.header.version
        )
    }

    /// Reads a backup file and decrypts it, without installing the identity.
    public static func restore(contentsOf url: URL, password: String) throws(IdentityBackupError) -> RestoredIdentity {
        try restore(readFile(at: url), password: password)
    }

    /// Reads at most `IdentityBackupFormat.maximumFileSize` bytes of a file, throwing
    /// `.tooLarge` for a larger one and `.unreadable` when it cannot be read.
    ///
    /// Opens security-scoped URLs, such as those of the Files picker, for the duration of the read.
    public static func readFile(at url: URL) throws(IdentityBackupError) -> Data {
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
            data = try handle.read(upToCount: IdentityBackupFormat.maximumFileSize + 1) ?? Data()
        } catch {
            throw .unreadable
        }
        guard data.count <= IdentityBackupFormat.maximumFileSize else { throw .tooLarge }
        return data
    }

    // MARK: Internals

    /// The payload of the current version that backs up `identity` and its block list.
    static func payload(of identity: Identity, blockedDestinations: [Data] = [], createdAt: Date) -> IdentityBackupPayload {
        let address = identity.destinationHash(for: .lxmfDelivery)
        return IdentityBackupPayload(
            privateKey: identity.privateKey,
            deliveryAddress: address,
            createdAtSeconds: IdentityBackupPayload.seconds(from: createdAt),
            blockedDestinations: IdentityBackupPayload.normalizedBlockList(blockedDestinations, ownAddress: address)
        )
    }

    /// A version-1 payload (key only), for tests of the files earlier versions wrote.
    static func legacyPayload(of identity: Identity, createdAt: Date) -> IdentityBackupPayload {
        IdentityBackupPayload(
            version: 1,
            privateKey: identity.privateKey,
            deliveryAddress: identity.destinationHash(for: .lxmfDelivery),
            createdAtSeconds: IdentityBackupPayload.seconds(from: createdAt)
        )
    }

    /// Encrypts `payload` into a backup file with the given salt, nonce and iteration count. The
    /// header carries the payload's version.
    ///
    /// Deterministic, for test vectors; `makeBackup` supplies fresh randomness.
    static func seal(
        payload: IdentityBackupPayload,
        password: String,
        iterations: UInt32,
        salt: Data,
        nonce: Data
    ) throws(IdentityBackupError) -> Data {
        guard payload.blockedDestinations.count <= IdentityBackupFormat.maximumBlockedDestinations,
              payload.version != 1 || payload.blockedDestinations.isEmpty else { throw .malformed }
        var plaintext = payload.encoded()
        defer { plaintext.secureZero() }
        let key = try deriveKey(password: password, salt: salt, iterations: iterations)
        let header = IdentityBackupFormat.Header(
            version: UInt16(payload.version),
            kdf: .pbkdf2SHA256,
            iterations: iterations,
            salt: salt,
            aead: .aes256GCM,
            nonce: nonce,
            ciphertextLength: UInt32(plaintext.count)
        )
        let associatedData = header.encoded
        do {
            let box = try AES.GCM.seal(
                plaintext,
                using: key,
                nonce: AES.GCM.Nonce(data: nonce),
                authenticating: associatedData
            )
            return associatedData + box.ciphertext + box.tag
        } catch {
            throw .encryptionFailed
        }
    }

    /// Derives the AES-256 key of a backup from `password` with PBKDF2-HMAC-SHA256.
    ///
    /// The password bytes and the raw derived key are zeroed before returning;
    /// `SymmetricKey` keeps its own copy in memory that CryptoKit clears on release.
    static func deriveKey(password: String, salt: Data, iterations: UInt32) throws(IdentityBackupError) -> SymmetricKey {
        var passwordBytes = BackupPassword.keyMaterial(for: password)
        var derived = [UInt8](repeating: 0, count: IdentityBackupFormat.derivedKeyLength)
        defer {
            passwordBytes.secureZero()
            derived.secureZero()
        }
        guard !passwordBytes.isEmpty, !salt.isEmpty, iterations > 0 else { throw .keyDerivationFailed }
        let status = passwordBytes.withUnsafeBytes { passwordBuffer in
            salt.withUnsafeBytes { saltBuffer in
                derived.withUnsafeMutableBufferPointer { output in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        passwordBuffer.baseAddress?.assumingMemoryBound(to: CChar.self),
                        passwordBuffer.count,
                        saltBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self),
                        saltBuffer.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        iterations,
                        output.baseAddress,
                        output.count
                    )
                }
            }
        }
        guard status == Int32(kCCSuccess) else { throw .keyDerivationFailed }
        return SymmetricKey(data: derived)
    }

    /// Returns `count` bytes from the system's secure random number generator.
    static func randomBytes(count: Int) throws(IdentityBackupError) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        guard status == errSecSuccess else { throw .randomUnavailable }
        return Data(bytes)
    }
}

extension UTType {
    /// An encrypted Reticulum identity backup (`.reticulumbackup`).
    ///
    /// The app's Info.plist must declare it under `UTExportedTypeDeclarations`.
    public static let reticulumIdentityBackup = UTType(exportedAs: IdentityBackup.typeIdentifier, conformingTo: .data)
}
