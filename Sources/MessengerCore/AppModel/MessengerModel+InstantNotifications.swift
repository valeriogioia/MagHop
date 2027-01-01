// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

extension MessengerModel {
    /// Connects Instant notifications to this model: the address of its identity is the one to
    /// link, a connection that returns tries again what failed, and an identity that was
    /// deleted or replaced loses its link. The engine carries the requests to the server.
    public func enableInstantNotifications(_ instantNotifications: InstantNotifications) {
        guard identityDeletion.isIdentityActive else { return }
        self.instantNotifications = instantNotifications
        if connection != .connected { instantNotifications.connectionLost() }
        instantNotifications.useIdentity(ownDestination, engine: engine as? any NotifierRequesting)
    }

    /// Whether MagHop's server is being asked to remove a link, also that of an identity that was just
    /// deleted here.
    public var isRemovingNotificationLink: Bool { instantNotifications?.isRemovingLink == true }

    /// Whether MagHop's server is in the server list, also turned off. It is known by its
    /// address: its name can be changed.
    public var hasMagHopServer: Bool {
        settings.servers.contains(host: DefaultServer.endpoint.host, port: DefaultServer.endpoint.port)
    }
}

extension ServersModel {
    /// Adds MagHop's server after the others, which stay as they are and in their order (Add
    /// MagHop server). The choice of the offline inbox does not change.
    public func addMagHopServer() async -> ServerChangeResult {
        await add(DefaultServer.draft)
    }
}
