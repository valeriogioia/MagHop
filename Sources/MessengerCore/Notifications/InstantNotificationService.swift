// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// The link between an address and this device, as MagHop's server knows it.
///
/// The app makes the removal code itself and saves it before the server hears about the link. So
/// it can take the link back at any time, also after the identity and its private key are gone,
/// and also when the answer to the link request was lost. The code is a secret: descriptions
/// and dumps of a link leave it out.
public struct InstantNotificationLink: Codable, Equatable, Sendable, CustomStringConvertible, CustomReflectable {
    /// The length of a removal code: 256 random bits.
    public static let removalCodeLength = 32

    /// The address (the `lxmf.delivery` destination) that is linked to this device.
    public let address: Data
    /// The random code that allows this device, and nobody else, to remove the link.
    public let removalCode: Data

    /// Creates a link for `address` with a new code from the system's random generator.
    public init(address: Data) {
        self.address = address
        var generator = SystemRandomNumberGenerator()
        removalCode = Data((0..<Self.removalCodeLength).map { _ in
            UInt8.random(in: .min ... .max, using: &generator)
        })
    }

    /// The type only, without the address and the code.
    public var description: String { "InstantNotificationLink" }

    /// Nothing for `dump` and string interpolation of values that hold a link.
    public var customMirror: Mirror { Mirror(self, children: []) }
}

/// The service that links an address to this device, so that MagHop's server can alert it, and
/// removes the link. A build without a service has no Instant notifications at all.
///
/// Both requests may be repeated: linking twice leaves one link, and removing a link that the
/// server does not know succeeds. Both end within the service's own time limit, honor
/// cancellation, and throw when the server did not confirm.
public protocol InstantNotificationService: Sendable {
    /// Links the address to this device.
    func link(_ link: InstantNotificationLink) async throws
    /// Removes the link between the address and this device. The identity of the address may no
    /// longer exist: the removal code is the only proof.
    func removeLink(_ link: InstantNotificationLink) async throws
}

/// The system's answer to whether the app may show notifications.
public enum NotificationPermission: Equatable, Sendable {
    /// Never asked.
    case undecided
    /// Refused, or turned off in the Settings app.
    case denied
    /// Allowed, also quietly.
    case allowed
}

/// How the app reads the system's notification permission and asks for it.
public struct NotificationPermissionAccess: Sendable {
    /// Reads the current permission; nil when it cannot be read now.
    public let current: @Sendable () async -> NotificationPermission?
    /// Shows the system question and returns once it was answered.
    public let ask: @Sendable () async -> Void

    /// Creates the access from its two operations.
    public init(
        current: @escaping @Sendable () async -> NotificationPermission?,
        ask: @escaping @Sendable () async -> Void
    ) {
        self.current = current
        self.ask = ask
    }
}
