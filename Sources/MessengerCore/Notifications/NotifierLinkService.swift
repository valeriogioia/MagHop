// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// The real service of Instant notifications: `maghop.notifier` on MagHop's server, over
/// Reticulum.
///
/// Requests travel through the engine of the identity. A removal without one, after the identity
/// was deleted, gets a short connection of its own: an engine with an identity made for it, which
/// is never announced and never shown, connects to MagHop's server, asks, and stops.
public struct NotifierLinkService: InstantNotificationService {
    /// Seconds a request may take, the search for a path included.
    static let limit: TimeInterval = 30

    /// The service.
    private let service: NotifierDestination
    /// The server for a removal without an engine.
    private let server: NodeEndpoint
    /// Makes the engine for a removal without one, from its identity and configuration.
    private let makeEngine: @Sendable (Identity, EngineConfiguration) -> LXMFMessengerEngine

    /// Creates the service.
    ///
    /// - Parameters:
    ///   - service: The service, from the public key in the build.
    ///   - server: MagHop's server.
    ///   - makeEngine: Makes an engine that shares the app's record of its connections.
    public init(
        service: NotifierDestination, server: NodeEndpoint = DefaultServer.endpoint,
        makeEngine: @escaping @Sendable (Identity, EngineConfiguration) -> LXMFMessengerEngine
    ) {
        self.service = service
        self.server = server
        self.makeEngine = makeEngine
    }

    /// Links the address to the device. Only the engine of the identity can prove that the address
    /// is ours.
    public func link(_ link: InstantNotificationLink, to device: NotificationDevice, through engine: (any NotifierRequesting)?) async throws {
        guard let engine else { throw InstantNotificationError.notReady }
        let request = NotifierRequest.link(
            address: link.address, token: device.token, removalCode: link.removalCode, environment: device.environment
        )
        do {
            try Self.check(await engine.ask(request, of: service, within: Self.limit))
        } catch NotifierError.notSent {
            throw InstantNotificationError.notSent
        }
    }

    /// Removes the link, with or without an engine.
    public func removeLink(_ link: InstantNotificationLink, through engine: (any NotifierRequesting)?) async throws {
        let request = NotifierRequest.remove(address: link.address, removalCode: link.removalCode)
        if let engine {
            try Self.check(await engine.ask(request, of: service, within: Self.limit))
            return
        }
        var configuration = EngineConfiguration()
        configuration.sendsRequestsOnly = true
        let temporary = makeEngine(Identity(), configuration)
        await temporary.start(endpoint: server, displayName: "", knownPeers: [])
        let answer: Result<NotifierAnswer, any Error>
        do {
            answer = .success(try await temporary.ask(request, of: service, within: Self.limit))
        } catch {
            answer = .failure(error)
        }
        await temporary.stop()
        try Self.check(answer.get())
    }

    /// Lets the engine name our messages without an alert, or ends that.
    public func setSilentMessages(_ isOn: Bool, through engine: any NotifierRequesting) async {
        await engine.announceSilentMessages(to: isOn ? service : nil)
    }

    /// Throws unless the service did what was asked.
    private static func check(_ answer: NotifierAnswer) throws {
        switch answer {
        case .done: return
        case .tooMany(let seconds): throw InstantNotificationError.tryLater(seconds: seconds)
        case .malformed, .notIdentified, .unavailable, .unknown: throw InstantNotificationError.refused
        }
    }
}
