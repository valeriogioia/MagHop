// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// The personal status a new identity starts with.
///
/// Only an identity that this app creates gets it: never an imported or restored one, and never
/// one from before this version. A note in the data directory names the new identity from before
/// its key is saved until its status is, so an app that ends in between neither loses the status
/// nor sets it twice. Without the note, nothing is set.
public struct StartingStatus: Sendable {
    /// The text.
    public static let text = "Hello! I’m using MagHop"
    /// Who may receive it: everyone, once the setup says so (`StatusAudience.offersEveryone`). All
    /// others keep the audience they saved, or that of `OwnPersonalStatus` when they never did.
    public static let audience: StatusAudience = StatusAudience.offersEveryone ? .everyone : .contacts
    /// Name of the note. It is hidden, so a directory that holds nothing else still counts as new
    /// (`MessengerStore`, `DeviceBackupLocations.holdsEarlierData`).
    static let noteName = ".new-identity"

    /// The note: the `lxmf.delivery` address of the new identity.
    private let note: URL

    /// The starting status of the identity whose data is in `directory`.
    public init(directory: URL) {
        note = directory.appendingPathComponent(Self.noteName)
    }

    /// Notes that `identity` is new. Call it before its key is saved.
    func expect(for identity: Identity) throws {
        try FileManager.default.createDirectory(at: note.deletingLastPathComponent(), withIntermediateDirectories: true)
        try identity.destinationHash(for: .lxmfDelivery).write(to: note, options: .atomic)
    }

    /// Forgets the note.
    func cancel() {
        try? FileManager.default.removeItem(at: note)
    }

    /// Saves the status in `store` when the identity with the address `destination` is the noted
    /// one and never saved a status, then forgets the note. A note for another identity is only
    /// forgotten. Call it before the model is made.
    ///
    /// - Returns: Whether the status was set.
    @discardableResult
    public func apply(to store: MessengerStore, destination: Data, now: Date = Date()) -> Bool {
        guard let expected = try? Data(contentsOf: note) else { return false }
        guard expected == destination, store.setStartingStatus(at: now) else {
            cancel()
            return false
        }
        // When it cannot be written, the note stays for the next launch.
        if (try? store.flush()) != nil { cancel() }
        return true
    }
}

extension MessengerStore {
    /// Sets the status of a new identity (`StartingStatus`), unless one was ever saved or cleared.
    ///
    /// - Returns: Whether it was set.
    func setStartingStatus(at time: Date, audience: StatusAudience = StartingStatus.audience) -> Bool {
        guard statusLedger.own.updatedAt == nil, !statusLedger.own.hasText, statusLedger.ownVersion == 0 else { return false }
        return mutateStatuses { ledger in
            ledger.ownVersion = 1
            ledger.own = OwnPersonalStatus(text: StartingStatus.text, audience: audience, updatedAt: time)
            ledger.noteOwnStatus()
        }
    }
}
