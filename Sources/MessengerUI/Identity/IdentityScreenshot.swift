// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore

/// The identity screens a `--screen` launch argument opens in a given state, for screenshots of
/// the `mvp-identity-*` boards (debug builds only, like every `--screen`).
enum IdentityScreenshot: String, CaseIterable {
    /// My contact card.
    case card = "my-card"
    /// My contact card right after a tap on the address.
    case copied = "my-card-copied"
    /// My contact card of an identity without a public name (a fixture: the setup requires one).
    case unnamed = "my-card-unnamed"
    /// My contact card before the first announce (a fixture: the engine does not report it yet).
    case firstAnnouncePending = "my-card-pending"
    /// My contact card with the share sheet open.
    case share = "my-card-share"
    /// Settings scrolled to Identity with the deletion alert open.
    case deleteAlert = "delete-identity"
    /// Settings, then a confirmed deletion: really deletes the mock identity.
    case deleted = "identity-deleted"
    /// Settings, then a confirmed deletion whose key removal fails: the mock identity stays.
    case deleteFailed = "identity-delete-failed"
    /// The deletion alert, then Back up first, which opens the backup overview.
    case backUpFirst = "backup-first"

    /// The state named by a `--screen` value, if it is one of these.
    init?(screen: String?) {
        guard let screen, let value = IdentityScreenshot(rawValue: screen) else { return nil }
        self = value
    }

    /// Whether the state is a contact card screen.
    var opensCard: Bool {
        switch self {
        case .card, .copied, .unnamed, .firstAnnouncePending, .share: return true
        case .deleteAlert, .deleted, .deleteFailed, .backUpFirst: return false
        }
    }

    /// Whether the state runs a confirmed deletion at once.
    var deletesAtOnce: Bool {
        self == .deleted || self == .deleteFailed
    }

    /// The card to show: the model's, without its name for `unnamed`.
    func card(from card: ContactCardPresentation) -> ContactCardPresentation {
        self == .unnamed ? ContactCardPresentation(name: nil, destination: card.destination) : card
    }

    /// The announce evidence to show: pending for `firstAnnouncePending`, the model's otherwise.
    func firstAnnounce(from evidence: FirstAnnounceEvidence) -> FirstAnnounceEvidence {
        self == .firstAnnouncePending ? .pending : evidence
    }
}

/// A key storage whose deletion always fails, so that `identity-delete-failed` exercises the
/// real failure path (the data directory is put back, the key stays).
final class FailingDeletionKeychain: SecretStore {
    /// The storage that keeps the key.
    private let base: any SecretStore

    /// Wraps `base`, refusing to delete from it.
    init(base: any SecretStore) {
        self.base = base
    }

    /// Reads from the wrapped storage.
    func readSecret(account: String) throws -> Data? {
        try base.readSecret(account: account)
    }

    /// Writes to the wrapped storage.
    func writeSecret(_ secret: Data, account: String) throws {
        try base.writeSecret(secret, account: account)
    }

    /// Always fails, leaving the key in place.
    func deleteSecret(account: String) throws {
        throw KeychainError.unexpectedStatus(-25_291)
    }
}
