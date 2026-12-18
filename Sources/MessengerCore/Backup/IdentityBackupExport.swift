// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import Observation

/// Where a saved backup went, as the file provider reported it (`mvp-identity-backup` board,
/// "Backup saved").
public struct IdentityBackupReceipt: Equatable, Sendable {
    /// The file name the provider used, which may differ from the proposed one.
    public let fileName: String
    /// The place to show under the name ("On this device", "iCloud Drive"), or nil when the
    /// provider's URL does not tell it.
    public let location: String?

    /// Creates a receipt from its parts.
    public init(fileName: String, location: String?) {
        self.fileName = fileName
        self.location = location
    }

    /// Creates the receipt of a file written at `url`.
    public init(savedAt url: URL) {
        self.init(fileName: url.lastPathComponent, location: Self.location(of: url))
    }

    /// The location of a file written at `url`, as the Files app names it, when the path tells:
    /// iCloud Drive for the ubiquity containers, "On this device" for the local providers.
    /// Unknown providers give nil, so the receipt omits the location rather than guess.
    public static func location(of url: URL) -> String? {
        let path = url.standardizedFileURL.path
        if path.contains("/Mobile Documents/") {
            return "iCloud Drive"
        }
        if path.contains("/File Provider Storage/") || path.contains("/LocalStorage/") {
            return "On this device"
        }
        return nil
    }
}

/// The texts of the backup export that the tests check.
public enum IdentityBackupText {
    /// Shown beside Confirm password while the two passwords differ.
    public static let mismatch = "The passwords don’t match."
    /// The rule under the password fields.
    public static let passwordRule = "Use at least \(BackupPassword.minimumLength) characters. Keep the password in a safe place. MagHop cannot reset it."
    /// The file name proposed to the Files exporter, without the extension the type adds.
    public static var proposedName: String {
        String(IdentityBackup.suggestedFileName.dropLast(IdentityBackup.fileExtension.count + 1))
    }
}

/// The export of an encrypted identity backup (`mvp-identity-backup` and `mvp-backup-recovery`
/// boards): overview, password, Files exporter, then "Backup saved" or "Couldn't save backup".
///
/// The export only reads the saved key; it never creates, replaces or deletes an identity, and it
/// knows nothing of the deletion flow, so no outcome of it can authorize a deletion. The password
/// strings and the encrypted bytes are cleared when the export ends, fails or is cancelled.
@MainActor
@Observable
public final class IdentityBackupExport {
    /// Where the export stands.
    public enum Step: Equatable, Sendable {
        /// What the file contains, before Create backup.
        case overview
        /// The password form, and the Files exporter over it.
        case password
        /// The provider reported a successful write.
        case saved(IdentityBackupReceipt)
        /// The encryption or the write failed; the identity is untouched.
        case failed
    }

    /// The public profile the overview shows: name and address suffix.
    public let card: ContactCardPresentation
    /// The backup password, as typed. Cleared when the export ends.
    public var password = ""
    /// The confirmation of the password, as typed. Cleared when the export ends.
    public var confirmation = ""
    /// Whether the Files exporter is on screen.
    public var isExporterPresented = false
    /// Where the export stands.
    public private(set) var step: Step = .overview
    /// Whether the backup is being encrypted (about a second).
    public private(set) var isPreparing = false
    /// The encrypted backup handed to the exporter; nil outside the exporter.
    public private(set) var document: Data?
    /// Why the last attempt failed, for diagnostics; never shown with secret data.
    public private(set) var failure: String?

    /// Encrypts the saved identity with a password; runs off the main actor.
    private let encrypt: @Sendable (String) throws -> Data
    /// Increases whenever secrets are cleared, so that a late encryption result is dropped.
    private var generation = 0

    /// Creates the export of the identity saved in `keyStore`, shown with `card`, with the
    /// identity's blocked destinations at the time the view is created (see
    /// `MessengerModel.blockedDestinationsForBackup`).
    public convenience init(card: ContactCardPresentation, keyStore: IdentityStore, blockedDestinations: [Data] = []) {
        self.init(card: card) { password in
            try keyStore.makeBackup(password: password, blockedDestinations: blockedDestinations)
        }
    }

    /// Creates the export with its encryption, which tests replace.
    public init(card: ContactCardPresentation, encrypt: @escaping @Sendable (String) throws -> Data) {
        self.card = card
        self.encrypt = encrypt
    }

    /// The state of the password form.
    public var passwordCheck: BackupPasswordCheck {
        BackupPassword.check(password: password, confirmation: confirmation)
    }

    /// The message beside Confirm password, or nil while it is empty or matches.
    public var mismatchMessage: String? {
        passwordCheck.showsMismatch ? IdentityBackupText.mismatch : nil
    }

    /// Whether Choose location is enabled: the passwords are valid and nothing is running.
    public var canChooseLocation: Bool {
        step == .password && passwordCheck.canContinue && !isPreparing && !isExporterPresented
    }

    /// Create backup: opens the password form.
    public func createBackup() {
        step = .password
    }

    /// Choose location: encrypts the backup off the main actor, then presents the exporter with
    /// the bytes. A failure shows "Couldn't save backup".
    public func chooseLocation() async {
        guard canChooseLocation else { return }
        isPreparing = true
        let encrypt = encrypt
        let password = password
        let started = generation
        let result = await Task.detached(priority: .userInitiated) {
            Result { try encrypt(password) }
        }.value
        guard started == generation else { return }
        isPreparing = false
        switch result {
        case .success(let data):
            document = data
            isExporterPresented = true
        case .failure(let error):
            fail(error)
        }
    }

    /// The exporter wrote the file at `url`: shows "Backup saved".
    public func exportSucceeded(at url: URL) {
        clearSecrets()
        step = .saved(IdentityBackupReceipt(savedAt: url))
    }

    /// The exporter reported an error: shows "Couldn't save backup".
    public func exportFailed(_ error: any Error) {
        fail(error)
    }

    /// The user cancelled the exporter: the screens return to Identity.
    public func exportCancelled() {
        clearSecrets()
    }

    /// Try again after a failure: a fresh export from the password form.
    public func tryAgain() {
        clearSecrets()
        step = .password
    }

    /// Clears the passwords and the encrypted bytes, and drops a running encryption's result.
    public func clearSecrets() {
        generation += 1
        password = ""
        confirmation = ""
        // Zeroes the buffer in place when the exporter no longer holds a copy of it.
        document?.secureZero()
        document = nil
        isExporterPresented = false
        isPreparing = false
    }

    /// Records a failure and clears the secrets.
    private func fail(_ error: any Error) {
        clearSecrets()
        failure = String(describing: error)
        step = .failed
    }
}
