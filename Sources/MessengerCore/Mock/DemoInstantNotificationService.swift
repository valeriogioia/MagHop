// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if DEBUG
import Foundation

/// A stand-in for the service of Instant notifications, for tests and the demo boards: it sends
/// nothing and remembers what it was asked.
public actor DemoInstantNotificationService: InstantNotificationService {
    /// Why a request of the stand-in fails.
    public enum Failure: Error {
        /// It plays a server out of reach.
        case offline
    }

    /// A request, without its removal code.
    public enum Request: Equatable, Sendable {
        /// The address was to be linked.
        case link(Data)
        /// The link of the address was to be removed.
        case remove(Data)
    }

    /// Every request, also those that failed.
    public private(set) var requests: [Request] = []
    /// The links the server knows now, by address.
    public private(set) var links: [Data: InstantNotificationLink] = [:]
    /// The device each link was last made for, by address.
    public private(set) var devices: [Data: NotificationDevice] = [:]
    /// Whether messages without an alert are named, after each change.
    public private(set) var silentChanges: [Bool] = []
    /// What the next requests fail with; nil lets them through.
    private var refusal: InstantNotificationError?
    /// Whether the server can be reached.
    private var isOnline: Bool
    /// Whether requests wait until `release()`.
    private var isHolding = false
    private var held: [CheckedContinuation<Void, Never>] = []

    /// Creates the stand-in.
    public init(isOnline: Bool = true) {
        self.isOnline = isOnline
    }

    /// Reaches the server, or loses it.
    public func setOnline(_ isOnline: Bool) {
        self.isOnline = isOnline
    }

    /// Refuses the following requests, or takes them again with nil.
    public func refuse(with refusal: InstantNotificationError?) {
        self.refusal = refusal
    }

    /// Lets the following requests wait.
    public func hold() {
        isHolding = true
    }

    /// Answers the waiting requests, and the following ones at once.
    public func release() {
        isHolding = false
        held.forEach { $0.resume() }
        held = []
    }

    /// Links the address, unless the server is out of reach.
    public func link(_ link: InstantNotificationLink, to device: NotificationDevice, through engine: (any NotifierRequesting)?) async throws {
        requests.append(.link(link.address))
        try await answer()
        links[link.address] = link
        devices[link.address] = device
    }

    /// Removes the link when the code is the one it was made with. An unknown link is done.
    public func removeLink(_ link: InstantNotificationLink, through engine: (any NotifierRequesting)?) async throws {
        requests.append(.remove(link.address))
        try await answer()
        if links[link.address]?.removalCode == link.removalCode {
            links[link.address] = nil
        }
    }

    /// Notes whether the engine names messages without an alert.
    public func setSilentMessages(_ isOn: Bool, through engine: any NotifierRequesting) async {
        silentChanges.append(isOn)
    }

    /// Waits while requests are held, then fails without a server.
    private func answer() async throws {
        if isHolding {
            await withCheckedContinuation { held.append($0) }
        }
        guard isOnline else { throw Failure.offline }
        if let refusal { throw refusal }
    }
}
#endif
