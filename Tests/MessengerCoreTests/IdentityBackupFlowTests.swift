// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

/// A key storage that saves something other than what it is given, so that installation
/// cannot be verified.
final class CorruptingKeychain: SecretStore, @unchecked Sendable {
    private let base = InMemoryKeychain()

    /// Reads from the in-memory storage.
    func readSecret(account: String) throws -> Data? {
        try base.readSecret(account: account)
    }

    /// Saves the secret with its first byte changed.
    func writeSecret(_ secret: Data, account: String) throws {
        var changed = secret
        if !changed.isEmpty {
            changed[changed.startIndex] ^= 0xFF
        }
        try base.writeSecret(changed, account: account)
    }

    /// Removes from the in-memory storage.
    func deleteSecret(account: String) throws {
        try base.deleteSecret(account: account)
    }
}

/// Errors thrown by the stand-in encryption and exporter of the tests.
enum StubExportError: Error {
    case encryption
    case write
}

/// A sample card for the export.
private let sampleCard = ContactCardPresentation(name: "Maya Chen", destination: Data(hex: "beee2e9c5c91c097b3d2a9e283ecabeb")!)

@MainActor
@Suite("Identity backup export")
struct IdentityBackupExportTests {
    @Test("The export starts at the overview, then shows the password form with Choose location disabled")
    func overviewThenPassword() {
        let export = IdentityBackupExport(card: sampleCard) { _ in Data([1]) }
        #expect(export.step == .overview)
        #expect(export.card.addressSuffix == "83ecabeb")
        #expect(export.card.title == "Maya Chen")
        #expect(!export.canChooseLocation)

        export.createBackup()

        #expect(export.step == .password)
        #expect(!export.canChooseLocation)
        #expect(export.mismatchMessage == nil)
        #expect(IdentityBackupText.proposedName == "MagHop identity")
        #expect(IdentityBackupText.passwordRule.contains("at least 12 characters"))
        #expect(IdentityBackupText.passwordRule.contains("cannot reset it"))
    }

    @Test("Password form states: length in user-perceived characters, mismatch beside the confirmation")
    func passwordStates() {
        let export = IdentityBackupExport(card: sampleCard) { _ in Data([1]) }
        export.createBackup()

        // Too short, nothing confirmed: no mismatch shown yet.
        export.password = "short pass"
        #expect(!export.passwordCheck.isLongEnough)
        #expect(export.passwordCheck.missingCharacters == 2)
        #expect(export.mismatchMessage == nil)
        #expect(!export.canChooseLocation)

        // Eleven characters plus one joined emoji of several scalars is twelve.
        export.password = "eleven char👩‍👩‍👧"
        #expect(export.passwordCheck.isLongEnough)
        export.confirmation = "eleven char"
        #expect(export.mismatchMessage == IdentityBackupText.mismatch)
        #expect(!export.canChooseLocation)

        export.confirmation = "eleven char👩‍👩‍👧"
        #expect(export.mismatchMessage == nil)
        #expect(export.canChooseLocation)

        // Case and spaces are kept exactly.
        export.confirmation = "Eleven char👩‍👩‍👧"
        #expect(export.mismatchMessage == IdentityBackupText.mismatch)
        #expect(!export.canChooseLocation)
    }

    @Test("Choose location encrypts with the password, then Backup saved shows the provider's file and clears secrets")
    func savedAfterWrite() async {
        let seen = PasswordRecorder()
        let export = IdentityBackupExport(card: sampleCard) { password in
            seen.record(password)
            return Data([0xAB, 0xCD])
        }
        export.createBackup()
        export.password = BackupFixture.password
        export.confirmation = BackupFixture.password

        await export.chooseLocation()

        #expect(seen.passwords == [BackupFixture.password])
        #expect(export.document == Data([0xAB, 0xCD]))
        #expect(export.isExporterPresented)
        #expect(!export.canChooseLocation)
        #expect(export.step == .password)

        let url = URL(fileURLWithPath: "/private/var/mobile/Library/Mobile Documents/com~apple~CloudDocs/MagHop identity 2.reticulumbackup")
        export.exportSucceeded(at: url)

        #expect(export.step == .saved(IdentityBackupReceipt(fileName: "MagHop identity 2.reticulumbackup", location: "iCloud Drive")))
        #expect(export.password.isEmpty)
        #expect(export.confirmation.isEmpty)
        #expect(export.document == nil)
        #expect(!export.isExporterPresented)
    }

    @Test("An encryption failure shows Couldn't save backup; Try again starts a fresh export")
    func encryptionFailure() async {
        let export = IdentityBackupExport(card: sampleCard) { _ in throw StubExportError.encryption }
        export.createBackup()
        export.password = BackupFixture.password
        export.confirmation = BackupFixture.password

        await export.chooseLocation()

        #expect(export.step == .failed)
        #expect(!export.isExporterPresented)
        #expect(export.document == nil)
        #expect(export.password.isEmpty)
        #expect(export.failure != nil)

        export.tryAgain()
        #expect(export.step == .password)
        #expect(export.password.isEmpty)
        #expect(export.confirmation.isEmpty)
        #expect(!export.canChooseLocation)
    }

    @Test("A write failure shows Couldn't save backup; cancelling the exporter clears everything")
    func writeFailureAndCancel() async {
        let export = IdentityBackupExport(card: sampleCard) { _ in Data([1, 2, 3]) }
        export.createBackup()
        export.password = BackupFixture.password
        export.confirmation = BackupFixture.password
        await export.chooseLocation()
        export.exportFailed(StubExportError.write)
        #expect(export.step == .failed)
        #expect(export.document == nil)

        export.tryAgain()
        export.password = BackupFixture.password
        export.confirmation = BackupFixture.password
        await export.chooseLocation()
        #expect(export.isExporterPresented)
        export.exportCancelled()
        #expect(export.document == nil)
        #expect(!export.isExporterPresented)
        #expect(export.password.isEmpty)
        #expect(export.confirmation.isEmpty)
    }

    @Test("Leaving during encryption drops its result")
    func leaveWhileEncrypting() async {
        // The encryption waits until the test has left the export. Both deadlines are only a
        // guard against a hang: generous, so that a loaded machine never reaches them.
        let gate = DispatchSemaphore(value: 0)
        let export = IdentityBackupExport(card: sampleCard) { _ in
            _ = gate.wait(timeout: .now() + 60)
            return Data([9])
        }
        export.createBackup()
        export.password = BackupFixture.password
        export.confirmation = BackupFixture.password
        let running = Task { await export.chooseLocation() }
        let deadline = Date().addingTimeInterval(30)
        while !export.isPreparing, Date() < deadline {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(export.isPreparing)
        export.clearSecrets()
        gate.signal()
        await running.value

        #expect(export.document == nil)
        #expect(!export.isExporterPresented)
        #expect(!export.isPreparing)
        #expect(export.step == .password)
    }

    @Test("The export reads the saved key without writing, and its file restores the same address")
    func exportFromKeyStore() async throws {
        let keychain = InMemoryKeychain()
        let store = IdentityStore(secrets: keychain)
        let identity = try store.createNew()
        let card = ContactCardPresentation(name: "Maya", destination: identity.destinationHash(for: .lxmfDelivery))
        let export = IdentityBackupExport(card: card, keyStore: store)
        export.createBackup()
        export.password = BackupFixture.password
        export.confirmation = BackupFixture.password

        await export.chooseLocation()

        let file = try #require(export.document)
        #expect(keychain.writeCount == 1)
        let restored = try IdentityBackup.restore(file, password: BackupFixture.password)
        #expect(restored.identity == identity)
        #expect(restored.deliveryAddressHex == card.address)
    }

    @Test("The export of a missing identity fails without creating one")
    func exportWithoutIdentity() async {
        let keychain = InMemoryKeychain()
        let export = IdentityBackupExport(card: sampleCard, keyStore: IdentityStore(secrets: keychain))
        export.createBackup()
        export.password = BackupFixture.password
        export.confirmation = BackupFixture.password

        await export.chooseLocation()

        #expect(export.step == .failed)
        #expect(keychain.writeCount == 0)
    }

    @Test("The receipt names the provider only when its path tells")
    func receiptLocation() {
        let local = URL(fileURLWithPath: "/private/var/mobile/Containers/Shared/AppGroup/X/File Provider Storage/Backups/MagHop identity.reticulumbackup")
        #expect(IdentityBackupReceipt(savedAt: local) == IdentityBackupReceipt(fileName: "MagHop identity.reticulumbackup", location: "On this device"))
        let cloud = URL(fileURLWithPath: "/private/var/mobile/Library/Mobile Documents/com~apple~CloudDocs/MagHop identity.reticulumbackup")
        #expect(IdentityBackupReceipt.location(of: cloud) == "iCloud Drive")
        let other = URL(fileURLWithPath: "/private/var/mobile/Containers/Data/Application/X/tmp/MagHop identity.reticulumbackup")
        #expect(IdentityBackupReceipt.location(of: other) == nil)
    }
}

/// Collects the passwords given to a stand-in encryption, from any thread.
final class PasswordRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []

    /// Records one password.
    func record(_ password: String) {
        lock.withLock { values.append(password) }
    }

    /// The recorded passwords, in order.
    var passwords: [String] {
        lock.withLock { values }
    }
}

@MainActor
@Suite("Identity backup and deletion")
struct BackupDeletionIsolationTests {
    @Test("Saving, failing or cancelling a backup never deletes the identity")
    func outcomesNeverDelete() async throws {
        let fixture = try IdentityFixture()
        var settings = fixture.store.settings
        settings.connectionEnabled = true
        fixture.store.updateSettings(settings)
        let engine = MockMessengerEngine(ownDestination: Fixture.destination(0x99), maximumContentLength: 100)
        let model = MessengerModel(engine: engine, store: fixture.store)
        model.enableIdentityDeletion(fixture.removal())
        await model.launch()
        let keyStore = IdentityStore(secrets: fixture.secrets, account: IdentityFixture.account)
        let before = try fixture.snapshot()

        // Back up first → saved.
        let saved = IdentityBackupExport(card: model.contactCard) { _ in Data([1]) }
        saved.createBackup()
        saved.password = BackupFixture.password
        saved.confirmation = BackupFixture.password
        await saved.chooseLocation()
        saved.exportSucceeded(at: URL(fileURLWithPath: "/File Provider Storage/MagHop identity.reticulumbackup"))

        // Back up first → failed, then cancelled.
        let failed = IdentityBackupExport(card: model.contactCard) { _ in throw StubExportError.encryption }
        failed.createBackup()
        failed.password = BackupFixture.password
        failed.confirmation = BackupFixture.password
        await failed.chooseLocation()

        // Back up first → exporter cancelled, with the real key store.
        let cancelled = IdentityBackupExport(card: model.contactCard, keyStore: keyStore)
        cancelled.createBackup()
        cancelled.password = BackupFixture.password
        cancelled.confirmation = BackupFixture.password
        await cancelled.chooseLocation()
        cancelled.exportCancelled()

        #expect(model.identityDeletion == .idle)
        #expect(model.identityDeletion.isIdentityActive)
        #expect(model.isEngineRunning)
        #expect(try keyStore.loadExisting() == fixture.identity)
        #expect(try fixture.snapshot() == before)
        #expect(!engine.calls.contains(.stop))
    }
}

@MainActor
@Suite("Identity restore")
struct IdentityRestoreTests {
    @Test("A file that is not a backup is refused before the password, without writing")
    func wrongFile() {
        let keychain = InMemoryKeychain()
        let restore = IdentityRestore(keyStore: IdentityStore(secrets: keychain))

        #expect(!restore.openFile(Data("Groceries: rice".utf8), named: "Notes.txt"))

        #expect(restore.step == .chooseFile)
        #expect(restore.fileName == nil)
        #expect(restore.errorMessage == IdentityRestoreText.message(for: .notABackup))
        #expect(keychain.writeCount == 0)
    }

    @Test("Damaged and newer backups are refused with their own messages")
    func damagedOrNewer() throws {
        let restore = IdentityRestore(keyStore: IdentityStore(secrets: InMemoryKeychain()))
        let file = try BackupFixture.fastBackup(of: Identity())

        #expect(!restore.openFile(file.prefix(40), named: "cut.reticulumbackup"))
        #expect(restore.errorMessage == IdentityRestoreText.message(for: .truncated))

        var newer = file
        newer[newer.startIndex + 9] = 3
        #expect(!restore.openFile(newer, named: "new.reticulumbackup"))
        #expect(restore.errorMessage?.contains("newer version") == true)
    }

    @Test("A wrong password keeps the password step and writes nothing")
    func wrongPassword() async throws {
        let keychain = InMemoryKeychain()
        let restore = IdentityRestore(keyStore: IdentityStore(secrets: keychain))
        #expect(restore.openFile(try BackupFixture.fastBackup(of: Identity()), named: IdentityBackup.suggestedFileName))
        #expect(restore.step == .password)
        #expect(!restore.canUnlock)

        restore.password = "not the password"
        #expect(await restore.unlock() == false)

        #expect(restore.step == .password)
        #expect(restore.errorMessage == IdentityRestoreText.message(for: .authenticationFailed))
        #expect(restore.summary == nil)
        #expect(keychain.writeCount == 0)
    }

    @Test("A backup saved before the rename to MagHop, under its earlier name, still opens")
    func earlierFileNameOpens() async throws {
        let directory = try TemporaryDirectory()
        let url = directory.url.appendingPathComponent("Reticulum identity.reticulumbackup")
        try BackupFixture.fastBackup(of: Identity()).write(to: url)

        let restore = IdentityRestore(keyStore: IdentityStore(secrets: InMemoryKeychain()))
        #expect(await restore.openFile(at: url))
        #expect(restore.step == .password)
        #expect(restore.fileName == "Reticulum identity.reticulumbackup")
    }

    @Test("Restoring into a fresh store installs the same 32-digit address, read from a file")
    func restoreIntoFreshStore() async throws {
        let original = Identity()
        let address = original.destinationHash(for: .lxmfDelivery).hex
        let directory = try TemporaryDirectory()
        let url = directory.url.appendingPathComponent(IdentityBackup.suggestedFileName)
        try BackupFixture.fastBackup(of: original).write(to: url)

        let keychain = InMemoryKeychain()
        let store = IdentityStore(secrets: keychain)
        let restore = IdentityRestore(keyStore: store)
        #expect(await restore.openFile(at: url))
        #expect(restore.fileName == IdentityBackup.suggestedFileName)
        restore.password = BackupFixture.password
        #expect(await restore.unlock())

        #expect(restore.step == .confirm)
        #expect(restore.summary?.address == address)
        #expect(restore.summary?.addressSuffix == String(address.suffix(8)))
        #expect(restore.summary?.createdAt == BackupFixture.createdAt)
        #expect(restore.password.isEmpty)
        #expect(keychain.writeCount == 0)
        #expect(try store.loadExisting() == nil)

        let installed = try #require(restore.install())

        #expect(installed == original)
        #expect(restore.step == .installed)
        #expect(keychain.writeCount == 1)
        let reloaded = try #require(try store.loadExisting())
        #expect(reloaded.destinationHash(for: .lxmfDelivery).hex == address)
        #expect(reloaded.privateKey == original.privateKey)
    }

    @Test("Restore never replaces an identity that is already saved")
    func refusesExisting() async throws {
        let keychain = InMemoryKeychain()
        let store = IdentityStore(secrets: keychain)
        let existing = try store.createNew()
        let restore = IdentityRestore(keyStore: store)
        #expect(restore.openFile(try BackupFixture.fastBackup(of: Identity()), named: "b.reticulumbackup"))
        restore.password = BackupFixture.password
        #expect(await restore.unlock())

        #expect(restore.install() == nil)

        #expect(restore.errorMessage == IdentityRestoreText.installMessage(for: IdentityStoreError.identityExists))
        #expect(restore.step == .confirm)
        #expect(try store.loadExisting() == existing)
        #expect(keychain.writeCount == 1)
    }

    @Test("Going back forgets the password, the file and the decrypted identity")
    func goingBack() async throws {
        let restore = IdentityRestore(keyStore: IdentityStore(secrets: InMemoryKeychain()))
        #expect(restore.openFile(try BackupFixture.fastBackup(of: Identity()), named: "b.reticulumbackup"))
        restore.password = BackupFixture.password
        #expect(await restore.unlock())

        restore.goBack(to: .password)
        #expect(restore.step == .password)
        #expect(restore.summary == nil)
        #expect(restore.install() == nil)

        restore.password = "typed again"
        restore.goBack(to: .chooseFile)
        #expect(restore.step == .chooseFile)
        #expect(restore.password.isEmpty)
        #expect(restore.fileName == nil)
        #expect(!restore.canUnlock)
    }
}

@MainActor
@Suite("Identity store installation")
struct IdentityStoreInstallTests {
    @Test("No identity is created before the choice: loading and checking never write")
    func nothingBeforeChoice() async throws {
        let keychain = InMemoryKeychain()
        let store = IdentityStore(secrets: keychain)

        #expect(try store.loadExisting() == nil)
        #expect(try store.hasKey() == false)
        #expect(throws: IdentityBackupError.noIdentity) {
            try store.makeBackup(password: BackupFixture.password)
        }
        // The restore path up to its confirmation writes nothing either.
        let restore = IdentityRestore(keyStore: store)
        #expect(restore.openFile(try BackupFixture.fastBackup(of: Identity()), named: "b.reticulumbackup"))
        restore.password = BackupFixture.password
        #expect(await restore.unlock())
        #expect(keychain.writeCount == 0)
        #expect(try keychain.readSecret(account: IdentityStore.defaultAccount) == nil)

        // Only the choice writes: a new identity, once.
        let created = try store.createNew()
        #expect(keychain.writeCount == 1)
        #expect(try store.loadExisting() == created)
        #expect(throws: IdentityStoreError.identityExists) {
            try store.createNew()
        }
        #expect(keychain.writeCount == 1)
    }

    @Test("Install refuses an existing identity unless replacing, and reads back the address")
    func installRules() throws {
        let keychain = InMemoryKeychain()
        let store = IdentityStore(secrets: keychain)
        let first = Identity()
        try store.install(first)
        #expect(try store.loadExisting() == first)

        let second = Identity()
        #expect(throws: IdentityStoreError.identityExists) {
            try store.install(second)
        }
        #expect(try store.loadExisting() == first)

        try store.install(second, replacing: true)
        #expect(try store.loadExisting() == second)
    }

    @Test("A key that reads back differently is not kept")
    func unverifiedInstall() throws {
        let keychain = CorruptingKeychain()
        let store = IdentityStore(secrets: keychain)
        #expect(throws: IdentityStoreError.installationNotVerified) {
            try store.install(Identity())
        }
        #expect(try keychain.readSecret(account: IdentityStore.defaultAccount) == nil)
    }

    @Test("A key that cannot be read is an error, not a missing identity")
    func corruptKey() throws {
        let keychain = InMemoryKeychain()
        try keychain.writeSecret(Data(repeating: 1, count: 10), account: IdentityStore.defaultAccount)
        #expect(throws: IdentityStoreError.corruptKey) {
            try IdentityStore(secrets: keychain).loadExisting()
        }
    }
}
