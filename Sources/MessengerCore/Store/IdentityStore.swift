// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit
import Security

/// Errors of the secret storage.
public enum KeychainError: Error, Equatable, CustomStringConvertible {
    /// The keychain returned an unexpected status code.
    case unexpectedStatus(Int32)

    /// A short description that never contains secret data.
    public var description: String {
        switch self {
        case .unexpectedStatus(let status):
            return "Keychain error \(status)"
        }
    }
}

/// Storage for small secrets, such as the identity's private key.
///
/// The app uses `SystemKeychain`; tests use `InMemoryKeychain`.
public protocol SecretStore: AnyObject, Sendable {
    /// Returns the secret saved under `account`, or nil when there is none.
    /// Throws when the storage cannot be read (for example before the first unlock).
    func readSecret(account: String) throws -> Data?
    /// Saves `secret` under `account`, replacing any previous value.
    func writeSecret(_ secret: Data, account: String) throws
    /// Removes the secret saved under `account`, if any.
    func deleteSecret(account: String) throws
}

/// The system Keychain: generic passwords, readable after the first unlock, never synced
/// or migrated to another device.
public final class SystemKeychain: SecretStore {
    /// The Keychain service the items belong to.
    public let service: String

    /// Creates access to the items of `service`.
    public init(service: String) {
        self.service = service
    }

    /// The attributes that identify the item of `account`.
    private func baseQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecUseDataProtectionKeychain as String: true,
        ]
    }

    /// Returns the secret saved under `account`, or nil when there is none.
    public func readSecret(account: String) throws -> Data? {
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            return result as? Data
        case errSecItemNotFound:
            return nil
        default:
            throw KeychainError.unexpectedStatus(status)
        }
    }

    /// Saves `secret` under `account`, replacing any previous value.
    public func writeSecret(_ secret: Data, account: String) throws {
        let query = baseQuery(account: account)
        let update: [String: Any] = [
            kSecValueData as String: secret,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        guard updateStatus == errSecItemNotFound else {
            throw KeychainError.unexpectedStatus(updateStatus)
        }
        var add = query
        add.merge(update) { _, new in new }
        let addStatus = SecItemAdd(add as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw KeychainError.unexpectedStatus(addStatus)
        }
    }

    /// Removes the secret saved under `account`, if any.
    public func deleteSecret(account: String) throws {
        let status = SecItemDelete(baseQuery(account: account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unexpectedStatus(status)
        }
    }
}

/// A secret store kept in memory, for tests and previews.
public final class InMemoryKeychain: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String: Data] = [:]
    private var writes = 0

    /// Creates an empty store.
    public init() {}

    /// How many times a secret was written.
    public var writeCount: Int {
        lock.withLock { writes }
    }

    /// Returns the secret saved under `account`, or nil when there is none.
    public func readSecret(account: String) throws -> Data? {
        lock.withLock { items[account] }
    }

    /// Saves `secret` under `account`, replacing any previous value.
    public func writeSecret(_ secret: Data, account: String) throws {
        lock.withLock {
            items[account] = secret
            writes += 1
        }
    }

    /// Removes the secret saved under `account`, if any.
    public func deleteSecret(account: String) throws {
        _ = lock.withLock { items.removeValue(forKey: account) }
    }
}

/// Errors of the identity storage.
public enum IdentityStoreError: Error, Equatable, CustomStringConvertible {
    /// The saved secret is not a valid private key. It is left untouched.
    case corruptKey
    /// The private key was still readable after it was deleted.
    case keyStillPresent
    /// An identity is already saved and the installation was not asked to replace it.
    case identityExists
    /// The key read back after the installation is not the installed one. Nothing is kept.
    case installationNotVerified

    /// A short description that never contains secret data.
    public var description: String {
        switch self {
        case .corruptKey:
            return "The saved identity key is not valid."
        case .keyStillPresent:
            return "The identity key could not be removed."
        case .identityExists:
            return "An identity is already saved on this device."
        case .installationNotVerified:
            return "The identity key could not be saved."
        }
    }
}

/// Loads the user's identity, and saves a new or restored one when the user chose it.
///
/// The app never creates an identity on its own: it uses `loadExisting()` at launch and
/// `createNew()` or `install(_:replacing:)` only after the user chose between a new identity and
/// a restored backup. The 64-byte private key lives in a `SecretStore` (the Keychain in the app) and is never logged.
public struct IdentityStore: Sendable {
    /// The Keychain account of the app's identity.
    public static let defaultAccount = "lxmf.identity.private-key"

    private let secrets: any SecretStore
    private let account: String

    /// Creates an identity store over `secrets`, using the item `account`.
    public init(secrets: any SecretStore, account: String = IdentityStore.defaultAccount) {
        self.secrets = secrets
        self.account = account
    }

    /// Returns the saved identity, creating and saving a new one when none exists.
    ///
    /// A read error or an invalid saved key is thrown instead of replacing the identity,
    /// so that a temporary Keychain failure never changes the user's address.
    public func loadOrCreate() throws -> Identity {
        if let key = try secrets.readSecret(account: account) {
            do {
                return try Identity(privateKey: key)
            } catch {
                throw IdentityStoreError.corruptKey
            }
        }
        let identity = Identity()
        try secrets.writeSecret(identity.privateKey, account: account)
        return identity
    }

    /// Returns the saved identity, or nil when none is saved. Never creates one.
    ///
    /// A read error or an invalid saved key is thrown, so that a temporary Keychain failure is
    /// never mistaken for a missing identity.
    public func loadExisting() throws -> Identity? {
        guard let key = try secrets.readSecret(account: account) else { return nil }
        do {
            return try Identity(privateKey: key)
        } catch {
            throw IdentityStoreError.corruptKey
        }
    }

    /// Saves `identity` as the app's identity, then reads it back to make sure the saved key
    /// derives the same `lxmf.delivery` address.
    ///
    /// - Parameters:
    ///   - identity: The identity to install: a new one, or one restored from a backup.
    ///   - replacing: Whether an identity already saved may be replaced. When false and one is
    ///     saved, this throws `IdentityStoreError.identityExists` and changes nothing.
    /// - Throws: `IdentityStoreError.installationNotVerified` when the key read back differs; a
    ///   key that was not there before is then removed again. Or the storage's error.
    public func install(_ identity: Identity, replacing: Bool = false) throws {
        let previous = try secrets.readSecret(account: account)
        if previous != nil, !replacing {
            throw IdentityStoreError.identityExists
        }
        try secrets.writeSecret(identity.privateKey, account: account)
        let expected = identity.destinationHash(for: .lxmfDelivery)
        let saved = try? secrets.readSecret(account: account)
        let verified = saved.flatMap { try? Identity(privateKey: $0) }?.destinationHash(for: .lxmfDelivery) == expected
        guard verified else {
            if let previous {
                try? secrets.writeSecret(previous, account: account)
            } else {
                try? secrets.deleteSecret(account: account)
            }
            throw IdentityStoreError.installationNotVerified
        }
    }

    /// Makes an encrypted backup of the saved identity and its blocked destinations with
    /// `password`, reading the key only.
    ///
    /// Key derivation takes most of a second: call it off the main actor. Throws
    /// `IdentityBackupError.noIdentity` when no identity is saved; never creates one.
    public func makeBackup(password: String, blockedDestinations: [Data] = [], createdAt: Date = Date()) throws(IdentityBackupError) -> Data {
        try IdentityBackup.makeBackup(
            fromKeyIn: secrets, account: account, password: password, blockedDestinations: blockedDestinations, createdAt: createdAt
        )
    }

    /// Creates a new identity and saves it, refusing when one is already saved.
    ///
    /// Call it only after the user chose a new identity over restoring a backup.
    ///
    /// - Parameter startingStatus: Where to note that the identity is new, so that it starts with a
    ///   personal status; nil for none. An identity whose note cannot be written starts without.
    public func createNew(startingStatus: StartingStatus? = nil) throws -> Identity {
        guard try !hasKey() else { throw IdentityStoreError.identityExists }
        let identity = Identity()
        try? startingStatus?.expect(for: identity)
        do {
            try install(identity, replacing: false)
        } catch {
            startingStatus?.cancel()
            throw error
        }
        return identity
    }

    /// Whether a private key is saved. Throws when the storage cannot be read.
    public func hasKey() throws -> Bool {
        try secrets.readSecret(account: account) != nil
    }

    /// Removes the saved private key, then reads it back to make sure it is gone.
    ///
    /// Removing a key that does not exist succeeds. Throws `IdentityStoreError.keyStillPresent`
    /// when the key can still be read afterwards, or the storage's error.
    public func deleteKey() throws {
        try secrets.deleteSecret(account: account)
        if try secrets.readSecret(account: account) != nil {
            throw IdentityStoreError.keyStillPresent
        }
    }
}
