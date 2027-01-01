// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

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

/// How Apple reaches MagHop on this device: the token that iOS gave the app, and which of Apple's
/// two push services it belongs to. The token stays out of descriptions and dumps.
public struct NotificationDevice: Equatable, Sendable, CustomStringConvertible, CustomReflectable {
    /// The token, as iOS gives it. Its length can change.
    public let token: Data
    /// The push service the token works in.
    public let environment: NotifierRequest.Environment

    /// Creates the device from what iOS reported.
    public init(token: Data, environment: NotifierRequest.Environment) {
        self.token = token
        self.environment = environment
    }

    /// What is saved to notice a new token later, without the token itself.
    var fingerprint: Data {
        RNSHash.full(token + [UInt8(environment.rawValue)])
    }

    /// The type only, without the token.
    public var description: String { "NotificationDevice" }

    /// Nothing for `dump` and string interpolation of values that hold a device.
    public var customMirror: Mirror { Mirror(self, children: []) }
}

/// Why the service did not do what was asked.
public enum InstantNotificationError: Error, Equatable, Sendable {
    /// Something is still missing on this side, as the engine right after the start. It shows no
    /// trouble, since nothing was tried.
    case notReady
    /// The server was not reached, so it learned nothing from this request.
    case notSent
    /// Too many requests: not again before these seconds have passed.
    case tryLater(seconds: TimeInterval)
    /// The service refused the request.
    case refused
}

/// The service that links an address to this device, so that MagHop's server can alert it, and
/// removes the link. A build without a service has no Instant notifications at all.
///
/// Both requests may be repeated: linking twice leaves one link, and removing a link that the
/// server does not know succeeds. Both end within the service's own time limit, honor
/// cancellation, and throw when the server did not confirm.
public protocol InstantNotificationService: Sendable {
    /// Links the address to this device, through the engine of its identity.
    func link(_ link: InstantNotificationLink, to device: NotificationDevice, through engine: (any NotifierRequesting)?) async throws
    /// Removes the link between the address and this device. The identity of the address may no
    /// longer exist, and there may be no engine: the removal code is the only proof.
    func removeLink(_ link: InstantNotificationLink, through engine: (any NotifierRequesting)?) async throws
    /// Whether the engine tells the server which of our messages need no alert.
    func setSilentMessages(_ isOn: Bool, through engine: any NotifierRequesting) async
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
