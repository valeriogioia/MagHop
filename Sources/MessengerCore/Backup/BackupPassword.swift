// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// Rules and helpers for the dedicated backup password.
///
/// The password cannot be reset: it is the only way to open a backup. Lengths count
/// user-perceived characters (Unicode extended grapheme clusters), so an emoji with
/// modifiers or a letter with combining marks counts once.
public enum BackupPassword {
    /// The smallest accepted length, in user-perceived characters.
    public static let minimumLength = 12

    /// The length of `password` in user-perceived characters.
    public static func length(of password: String) -> Int {
        password.count
    }

    /// Whether `password` has at least `minimumLength` user-perceived characters.
    public static func isLongEnough(_ password: String) -> Bool {
        // Stops counting at the minimum, so a pasted megabyte is not walked in full.
        password.prefix(minimumLength).count >= minimumLength
    }

    /// Whether `confirmation` is the same password as `password`.
    ///
    /// Canonically equivalent strings match (for example "é" typed as one code point or as
    /// "e" plus a combining accent), because both derive the same key after the NFC
    /// normalization that `keyMaterial(for:)` applies. Nothing else is folded: case,
    /// spaces and every other character must match exactly.
    public static func matches(_ password: String, confirmation: String) -> Bool {
        password == confirmation
    }

    /// Checks a password and its confirmation together, for the backup form.
    public static func check(password: String, confirmation: String) -> BackupPasswordCheck {
        BackupPasswordCheck(
            length: password.prefix(minimumLength).count,
            confirmationMatches: matches(password, confirmation: confirmation),
            confirmationIsEmpty: confirmation.isEmpty
        )
    }

    /// The bytes the key derivation uses for `password`: its Unicode NFC form in UTF-8.
    ///
    /// The password is not trimmed or case-folded. The caller owns the array and must
    /// zero it with `secureZero()` when done.
    static func keyMaterial(for password: String) -> [UInt8] {
        Array(password.precomposedStringWithCanonicalMapping.utf8)
    }
}

/// The state of the backup password form.
public struct BackupPasswordCheck: Sendable, Equatable {
    /// The password length in user-perceived characters, counted up to `BackupPassword.minimumLength`.
    public let length: Int
    /// Whether the confirmation is the same password.
    public let confirmationMatches: Bool
    /// Whether the confirmation field is still empty.
    public let confirmationIsEmpty: Bool

    /// Whether the password is long enough.
    public var isLongEnough: Bool {
        length >= BackupPassword.minimumLength
    }

    /// How many more characters the password needs, or 0.
    public var missingCharacters: Int {
        max(0, BackupPassword.minimumLength - length)
    }

    /// Whether to show the mismatch beside the confirmation field: the user typed a
    /// confirmation that differs.
    public var showsMismatch: Bool {
        !confirmationIsEmpty && !confirmationMatches
    }

    /// Whether the form may continue to Choose location.
    public var canContinue: Bool {
        isLongEnough && confirmationMatches
    }
}
