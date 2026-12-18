// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing
import UniformTypeIdentifiers

/// Builders shared by the identity backup tests.
enum BackupFixture {
    /// A password that meets the length rule.
    static let password = "orbit lantern 42 ☀️"
    /// A low iteration count that keeps tests fast. Real backups use the default.
    static let fastIterations: UInt32 = 1_000
    /// A fixed creation time.
    static let createdAt = Date(timeIntervalSince1970: 1_800_000_000)

    /// A backup of `identity` sealed with fixed randomness and `fastIterations`.
    static func fastBackup(
        of identity: Identity,
        password: String = BackupFixture.password,
        payload: IdentityBackupPayload? = nil
    ) throws -> Data {
        try IdentityBackup.seal(
            payload: payload ?? IdentityBackup.payload(of: identity, createdAt: createdAt),
            password: password,
            iterations: fastIterations,
            salt: Data(repeating: 0x5A, count: 32),
            nonce: Data(repeating: 0xC3, count: 12)
        )
    }
}

@Suite("Identity backup")
struct IdentityBackupTests {
    @Test("A backup made with the default parameters restores the same identity")
    func roundTrip() throws {
        let identity = Identity()
        let file = try IdentityBackup.makeBackup(of: identity, password: BackupFixture.password, createdAt: BackupFixture.createdAt)
        let header = try IdentityBackup.inspect(file)
        #expect(header.version == 2)
        #expect(header.kdf == .pbkdf2SHA256)
        #expect(header.iterations == IdentityBackupFormat.defaultIterations)
        #expect(header.salt.count == 32)
        #expect(header.aead == .aes256GCM)
        #expect(header.ciphertextLength == UInt32(IdentityBackupPayload.baseLengthV2))
        #expect(file.count == header.encoded.count + IdentityBackupPayload.baseLengthV2 + 16)

        let restored = try IdentityBackup.restore(file, password: BackupFixture.password)
        #expect(restored.identity == identity)
        #expect(restored.identity.privateKey == identity.privateKey)
        #expect(restored.identity.privateKey.prefix(32) == identity.privateKey.prefix(32))
        #expect(restored.identity.privateKey.suffix(32) == identity.privateKey.suffix(32))
        #expect(restored.deliveryAddress == identity.destinationHash(for: .lxmfDelivery))
        #expect(restored.deliveryAddressHex.count == 32)
        #expect(restored.createdAt == BackupFixture.createdAt)
    }

    @Test("A wrong password fails authentication")
    func wrongPassword() throws {
        let file = try BackupFixture.fastBackup(of: Identity())
        #expect(throws: IdentityBackupError.authenticationFailed) {
            try IdentityBackup.restore(file, password: BackupFixture.password + "x")
        }
        #expect(throws: IdentityBackupError.authenticationFailed) {
            try IdentityBackup.restore(file, password: BackupFixture.password.uppercased())
        }
        #expect(throws: IdentityBackupError.authenticationFailed) {
            try IdentityBackup.restore(file, password: "")
        }
    }

    @Test("Canonically equivalent passwords open the same backup")
    func normalizedPassword() throws {
        let identity = Identity()
        let file = try BackupFixture.fastBackup(of: identity, password: "cafe\u{301} cafe\u{301} 2026")
        let restored = try IdentityBackup.restore(file, password: "caf\u{E9} caf\u{E9} 2026")
        #expect(restored.identity == identity)
    }

    @Test("Each backup uses a fresh salt and nonce")
    func freshRandomness() throws {
        let identity = Identity()
        let first = try IdentityBackup.inspect(IdentityBackup.makeBackup(of: identity, password: BackupFixture.password))
        let second = try IdentityBackup.inspect(IdentityBackup.makeBackup(of: identity, password: BackupFixture.password))
        #expect(first.salt != second.salt)
        #expect(first.nonce != second.nonce)
    }

    @Test("A password shorter than 12 characters is refused when writing")
    func shortPasswordRefused() {
        #expect(throws: IdentityBackupError.passwordTooShort) {
            try IdentityBackup.makeBackup(of: Identity(), password: "👨‍👩‍👧‍👦👨‍👩‍👧‍👦👨‍👩‍👧‍👦👨‍👩‍👧‍👦👨‍👩‍👧‍👦👨‍👩‍👧‍👦👨‍👩‍👧‍👦👨‍👩‍👧‍👦👨‍👩‍👧‍👦👨‍👩‍👧‍👦👨‍👩‍👧‍👦")
        }
    }

    @Test("A key that does not derive the stored address is rejected")
    func addressMismatch() throws {
        let identity = Identity()
        var payload = IdentityBackup.payload(of: identity, createdAt: BackupFixture.createdAt)
        payload.deliveryAddress = Identity().destinationHash(for: .lxmfDelivery)
        let file = try BackupFixture.fastBackup(of: identity, payload: payload)
        #expect(throws: IdentityBackupError.addressMismatch) {
            try IdentityBackup.restore(file, password: BackupFixture.password)
        }

        // The address of another aspect of the same identity is not the delivery address.
        payload.deliveryAddress = identity.destinationHash(for: .lxmfPropagation)
        let otherAspect = try BackupFixture.fastBackup(of: identity, payload: payload)
        #expect(throws: IdentityBackupError.addressMismatch) {
            try IdentityBackup.restore(otherAspect, password: BackupFixture.password)
        }
    }

    @Test("An authenticated payload with the wrong shape or version is rejected")
    func badPayload() throws {
        let identity = Identity()
        var payload = IdentityBackup.payload(of: identity, createdAt: BackupFixture.createdAt)
        payload.version = 3
        let newer = try BackupFixture.fastBackup(of: identity, payload: payload)
        #expect(throws: IdentityBackupError.unsupportedVersion(3)) {
            try IdentityBackup.restore(newer, password: BackupFixture.password)
        }

        payload.version = IdentityBackupPayload.currentVersion
        payload.privateKey = identity.privateKey.prefix(63)
        let short = try BackupFixture.fastBackup(of: identity, payload: payload)
        #expect(throws: IdentityBackupError.malformed) {
            try IdentityBackup.restore(short, password: BackupFixture.password)
        }
    }

    @Test("Restoring into a fresh install gives the same 32-digit delivery address")
    func restoreIntoFreshStore() throws {
        // The old phone: the app created its identity on first launch.
        let oldKeychain = InMemoryKeychain()
        let original = try IdentityStore(secrets: oldKeychain).loadOrCreate()
        let originalAddress = original.destinationHash(for: .lxmfDelivery).hex
        let file = try IdentityBackup.makeBackup(fromKeyIn: oldKeychain, password: BackupFixture.password)
        #expect(oldKeychain.writeCount == 1)

        let directory = try TemporaryDirectory()
        let url = directory.url.appendingPathComponent(IdentityBackup.suggestedFileName)
        try file.write(to: url)

        // A fresh install: an empty Keychain. Install the restored key before the store
        // would create a new identity, as onboarding will.
        let newKeychain = InMemoryKeychain()
        let restored = try IdentityBackup.restore(contentsOf: url, password: BackupFixture.password)
        #expect(try newKeychain.readSecret(account: IdentityStore.defaultAccount) == nil)
        try newKeychain.writeSecret(restored.identity.privateKey, account: IdentityStore.defaultAccount)
        let reloaded = try IdentityStore(secrets: newKeychain).loadOrCreate()

        #expect(newKeychain.writeCount == 1)
        #expect(reloaded == original)
        #expect(restored.deliveryAddressHex == originalAddress)
        #expect(reloaded.destinationHash(for: .lxmfDelivery).hex == originalAddress)
        #expect(originalAddress.count == 32)
    }

    @Test("Backing up from the Keychain never creates an identity")
    func exportReadsOnly() throws {
        let keychain = InMemoryKeychain()
        #expect(throws: IdentityBackupError.noIdentity) {
            try IdentityBackup.makeBackup(fromKeyIn: keychain, password: BackupFixture.password)
        }
        #expect(keychain.writeCount == 0)
        #expect(try keychain.readSecret(account: IdentityStore.defaultAccount) == nil)

        try keychain.writeSecret(Data(repeating: 1, count: 63), account: IdentityStore.defaultAccount)
        #expect(throws: IdentityBackupError.invalidKey) {
            try IdentityBackup.makeBackup(fromKeyIn: keychain, password: BackupFixture.password)
        }

        #expect(throws: IdentityBackupError.keyUnavailable) {
            try IdentityBackup.makeBackup(fromKeyIn: FailingSecretStore(), password: BackupFixture.password)
        }
    }

    @Test("Files are read up to the size cap")
    func readFileLimits() throws {
        let directory = try TemporaryDirectory()
        let large = directory.url.appendingPathComponent("large.reticulumbackup")
        try (IdentityBackupFormat.magic + Data(count: IdentityBackupFormat.maximumFileSize)).write(to: large)
        #expect(throws: IdentityBackupError.tooLarge) {
            try IdentityBackup.readFile(at: large)
        }
        #expect(throws: IdentityBackupError.tooLarge) {
            try IdentityBackup.restore(contentsOf: large, password: BackupFixture.password)
        }

        let missing = directory.url.appendingPathComponent("missing.reticulumbackup")
        #expect(throws: IdentityBackupError.unreadable) {
            try IdentityBackup.readFile(at: missing)
        }

        let exact = directory.url.appendingPathComponent("exact.reticulumbackup")
        try Data(count: IdentityBackupFormat.maximumFileSize).write(to: exact)
        #expect(try IdentityBackup.readFile(at: exact).count == IdentityBackupFormat.maximumFileSize)
    }

    @Test("Descriptions never contain the private key")
    func descriptionsHideKey() throws {
        let identity = Identity()
        let restored = try IdentityBackup.restore(BackupFixture.fastBackup(of: identity), password: BackupFixture.password)
        let texts = [restored.description, String(describing: restored), String(reflecting: restored)]
        for text in texts {
            #expect(!text.contains(identity.privateKey.hex))
            #expect(!text.contains(identity.privateKey.prefix(16).hex))
        }
        for error in [IdentityBackupError.authenticationFailed, .addressMismatch, .unsupportedVersion(9)] {
            #expect(!error.description.isEmpty)
        }
    }

    @Test("The file type and name are defined")
    func fileType() {
        #expect(IdentityBackup.suggestedFileName == "MagHop identity.reticulumbackup")
        #expect(IdentityBackup.suggestedFileName.hasSuffix("." + IdentityBackup.fileExtension))
        #expect(UTType.reticulumIdentityBackup.identifier == IdentityBackup.typeIdentifier)
        // Conformance to public.data comes from the app's Info.plist declaration, absent in tests.
    }
}

/// A secret store whose reads always fail, like a locked Keychain.
private final class FailingSecretStore: SecretStore, @unchecked Sendable {
    /// Always throws.
    func readSecret(account: String) throws -> Data? {
        throw KeychainError.unexpectedStatus(-25308)
    }

    /// Always throws.
    func writeSecret(_ secret: Data, account: String) throws {
        throw KeychainError.unexpectedStatus(-25308)
    }

    /// Always throws.
    func deleteSecret(account: String) throws {
        throw KeychainError.unexpectedStatus(-25308)
    }
}
