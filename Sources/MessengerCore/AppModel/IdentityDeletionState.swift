// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// Where the deletion of the current identity stands (`mvp-identity-removal` board).
public enum IdentityDeletionState: Equatable, Sendable {
    /// No deletion was asked for.
    case idle
    /// The confirmed deletion is running; further requests are ignored.
    case deleting
    /// The identity was removed from this device: the screens show "Identity deleted".
    case deleted
    /// The identity was replaced by an imported one (`replaceIdentity(with:)`): the app builds a
    /// new model for the new identity.
    case replaced
    /// The deletion failed and the identity is intact: the screens show "Couldn't delete
    /// identity" until the user goes back to Settings.
    case failed

    /// Whether the identity is still in use: nothing was deleted and no deletion is running.
    public var isIdentityActive: Bool {
        self == .idle || self == .failed
    }
}
