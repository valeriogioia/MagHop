// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import Observation
import RNSKit

/// The public facts of a decrypted backup that the confirmation step shows. No secret.
public struct RestoredIdentitySummary: Equatable, Sendable {
    /// The `lxmf.delivery` address: 32 lowercase hexadecimal digits.
    public let address: String
    /// When the backup was made.
    public let createdAt: Date
    /// How many blocked addresses the backup restores: zero for an earlier backup. The
    /// confirmation shows it when positive.
    public let blockedCount: Int

    /// Creates the summary of `restored`.
    public init(_ restored: RestoredIdentity) {
        address = restored.deliveryAddressHex
        createdAt = restored.createdAt
        blockedCount = restored.blockedDestinations.count
    }

    /// The last eight digits of the address, as in the deletion alert and the backup overview.
    public var addressSuffix: String {
        String(address.suffix(8))
    }
}

/// The texts of the restore flow that depend on its errors.
public enum IdentityRestoreText {
    /// The message for a backup error, at the step where it happened. Never contains secrets.
    public static func message(for error: IdentityBackupError) -> String {
        switch error {
        case .notABackup, .tooLarge:
            return "This file isn’t a MagHop identity backup. Choose the .reticulumbackup file you saved."
        case .unsupportedVersion, .unsupportedParameters:
            return "This backup was made by a newer version of MagHop. Update the app, then try again."
        case .truncated, .malformed, .addressMismatch, .invalidKey:
            return "This backup is damaged. Choose another copy if you have one."
        case .unreadable:
            return "The file couldn’t be read. Choose it again."
        case .authenticationFailed:
            return "The password is wrong, or the backup is damaged."
        case .noIdentity, .keyUnavailable, .passwordTooShort, .keyDerivationFailed, .randomUnavailable, .encryptionFailed:
            return "The backup couldn’t be opened. Try again."
        }
    }

    /// The confirmation after a restore, shown and announced on the name step: "Identity restored
    /// with 1 blocked contact." with the actual count, or "Identity restored. Choose your name."
    /// for a zero count or an earlier backup.
    public static func restoredAnnouncement(blockedCount: Int) -> String {
        switch blockedCount {
        case ...0: return "Identity restored. Choose your name."
        case 1: return "Identity restored with 1 blocked contact."
        default: return "Identity restored with \(blockedCount) blocked contacts."
        }
    }

    /// Shown when the file picker reported an error.
    public static let pickerFailed = "The file couldn’t be opened. Choose it again."

    /// The message when the restored identity could not be installed.
    public static func installMessage(for error: any Error) -> String {
        if let error = error as? IdentityStoreError, error == .identityExists {
            return "An identity is already set up on this device."
        }
        return "The identity couldn’t be saved on this device. Try again."
    }
}

/// Restoring an identity from a backup during the first-launch setup, before any identity exists:
/// choose the file, enter its password, confirm the address, install the key.
///
/// The file's header is checked as soon as it is chosen, so that another kind of file is refused
/// before the password is asked. Decryption runs off the main actor. Nothing is written until
/// `install()`, which refuses to replace an identity already saved.
@MainActor
@Observable
public final class IdentityRestore {
    /// Where the restore stands.
    public enum Step: Equatable, Sendable {
        /// Choose the backup file.
        case chooseFile
        /// Enter the password of the chosen file.
        case password
        /// Check the address of the decrypted identity.
        case confirm
        /// The identity was installed.
        case installed
    }

    /// Where the restore stands.
    public private(set) var step: Step = .chooseFile
    /// The name of the chosen file.
    public private(set) var fileName: String?
    /// The backup password, as typed. Cleared when it is no longer needed.
    public var password = ""
    /// Whether a file is being read or decrypted.
    public private(set) var isWorking = false
    /// The error to show at the current step, if any.
    public private(set) var errorMessage: String?
    /// The decrypted identity's public facts, from the confirmation on.
    public private(set) var summary: RestoredIdentitySummary?

    /// The chosen file's bytes, kept until the identity is installed or the file replaced.
    private var file: Data?
    /// The decrypted identity, kept for `install()`.
    private var restored: RestoredIdentity?
    /// Where the identity is installed.
    private let keyStore: IdentityStore
    /// Where the restored block list is written (`BlockListStore.defaultFile(in:)` of the data
    /// directory the app opens next); nil writes none.
    private let blockListFile: URL?
    /// How many blocked addresses the last install restored, for the name step's confirmation.
    public private(set) var installedBlockCount = 0
    /// Increases whenever the flow goes back, so that a late result is dropped.
    private var generation = 0

    /// Creates the restore into `keyStore`, writing the backup's block list to `blockListFile`.
    public init(keyStore: IdentityStore, blockListFile: URL? = nil) {
        self.keyStore = keyStore
        self.blockListFile = blockListFile
    }

    /// Whether the password step may unlock: a password is typed and nothing is running.
    public var canUnlock: Bool {
        step == .password && !password.isEmpty && !isWorking
    }

    /// Reads the file the picker returned and checks its header off the main actor.
    ///
    /// - Returns: Whether the file is a readable backup; the step is then `.password`.
    @discardableResult
    public func openFile(at url: URL) async -> Bool {
        isWorking = true
        errorMessage = nil
        let started = generation
        let result = await Task.detached(priority: .userInitiated) { () -> Result<Data, IdentityBackupError> in
            do throws(IdentityBackupError) {
                return .success(try IdentityBackup.readFile(at: url))
            } catch {
                return .failure(error)
            }
        }.value
        guard started == generation else { return false }
        isWorking = false
        switch result {
        case .success(let data):
            return openFile(data, named: url.lastPathComponent)
        case .failure(let error):
            errorMessage = IdentityRestoreText.message(for: error)
            return false
        }
    }

    /// Checks the header of a backup's bytes, refusing other files before the password.
    ///
    /// - Returns: Whether the bytes are a readable backup; the step is then `.password`.
    @discardableResult
    public func openFile(_ data: Data, named name: String) -> Bool {
        clearDecrypted()
        password = ""
        do {
            _ = try IdentityBackup.inspect(data)
        } catch {
            file = nil
            fileName = nil
            errorMessage = IdentityRestoreText.message(for: error)
            step = .chooseFile
            return false
        }
        file = data
        fileName = name
        errorMessage = nil
        step = .password
        return true
    }

    /// The file picker failed.
    public func filePickerFailed() {
        errorMessage = IdentityRestoreText.pickerFailed
    }

    /// Decrypts the chosen file with the password off the main actor (about a second).
    ///
    /// - Returns: Whether the backup opened; the step is then `.confirm`. A wrong password keeps
    ///   the password step with its message.
    @discardableResult
    public func unlock() async -> Bool {
        guard canUnlock, let file else { return false }
        isWorking = true
        errorMessage = nil
        let password = password
        let started = generation
        let result = await Task.detached(priority: .userInitiated) { () -> Result<RestoredIdentity, IdentityBackupError> in
            do throws(IdentityBackupError) {
                return .success(try IdentityBackup.restore(file, password: password))
            } catch {
                return .failure(error)
            }
        }.value
        guard started == generation else { return false }
        isWorking = false
        switch result {
        case .success(let identity):
            self.password = ""
            restored = identity
            summary = RestoredIdentitySummary(identity)
            step = .confirm
            return true
        case .failure(let error):
            errorMessage = IdentityRestoreText.message(for: error)
            return false
        }
    }

    /// Installs the decrypted identity, never replacing one that is already saved.
    ///
    /// - Returns: The installed identity, or nil with a message when it could not be saved.
    public func install() -> Identity? {
        guard step == .confirm, let restored else { return nil }
        // The block list goes first, so it is in place before the model and the engine of the new
        // identity start. A failed key install removes it again.
        if let blockListFile {
            do {
                try BlockListStore.install(
                    restored.blockedDestinations, owner: restored.deliveryAddress, in: blockListFile, at: Date()
                )
            } catch {
                errorMessage = IdentityRestoreText.installMessage(for: error)
                return nil
            }
        }
        do {
            try keyStore.install(restored.identity, replacing: false)
        } catch {
            if let blockListFile {
                try? FileManager.default.removeItem(at: blockListFile)
            }
            errorMessage = IdentityRestoreText.installMessage(for: error)
            return nil
        }
        installedBlockCount = restored.blockedDestinations.count
        let identity = restored.identity
        clearSecrets()
        step = .installed
        return identity
    }

    /// Goes back to `step` (the user left a later screen): clears what that screen produced.
    public func goBack(to step: Step) {
        guard step != .installed else { return }
        generation += 1
        isWorking = false
        errorMessage = nil
        switch step {
        case .chooseFile:
            clearSecrets()
        case .password:
            clearDecrypted()
        case .confirm, .installed:
            break
        }
        self.step = step
    }

    /// Forgets the file, the password and the decrypted identity.
    public func clearSecrets() {
        generation += 1
        password = ""
        file = nil
        fileName = nil
        isWorking = false
        clearDecrypted()
    }

    /// Forgets the decrypted identity.
    private func clearDecrypted() {
        restored = nil
        summary = nil
    }
}
