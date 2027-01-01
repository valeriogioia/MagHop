// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// Why the only server in use never connected: the problem that the last step of the first setup
/// shows, and that Disconnected in Chats opens again until a connection works.
public struct ConnectionIssue: Equatable, Sendable {
    /// What keeps the server away.
    public enum Kind: Equatable, Sendable {
        /// The server did not answer; the engine goes on trying.
        case unreachable
        /// The system confirmed that the app has no local network access.
        case localNetworkDenied
    }

    /// What keeps the server away.
    public let kind: Kind
    /// The server.
    public let server: ServerEntry
    /// Whether an attempt runs now.
    public let isTrying: Bool
    /// The connection phase the issue stands for.
    private let phase: ConnectionPhase

    /// The issue of a server in a phase; nil when the phase is not one of the two. A server that a
    /// guard pauses or blocks did not fail to answer.
    ///
    /// - Parameters:
    ///   - phase: The server's connection phase.
    ///   - server: The server.
    public init?(phase: ConnectionPhase, server: ServerEntry) {
        switch phase {
        case .unreachable(let retryAt, let reason):
            guard !phase.isGuardWait, !reason.hasPrefix(ConnectionStatus.publicHubsRefusedReason) else { return nil }
            kind = .unreachable
            isTrying = retryAt == nil
        case .localNetworkDenied:
            kind = .localNetworkDenied
            isTrying = false
        case .off, .connecting, .delayed, .connected, .lost:
            return nil
        }
        self.server = server
        self.phase = phase
    }

    /// "Server unreachable" or "Local access off".
    public var title: String { phase.label }

    /// What to do about it, in a sentence.
    public var message: String {
        kind == .unreachable ? ConnectionPhase.unreachableNotice : ConnectionPhase.localNetworkNotice
    }

    /// When the engine tries again, for example `Retrying in 10 min`; nil without local network
    /// access, which only the user can give.
    ///
    /// - Parameter now: The time the countdown is measured from.
    public func retryDetail(now: Date) -> String? {
        ServerStatus.connection(phase).retryDetail(now: now)
    }
}

extension MessengerModel {
    /// The problem of the only server in use, while it never connected and nothing else reaches the
    /// network; nil otherwise. With several servers, or a radio, Connection shows all of them.
    public var connectionIssue: ConnectionIssue? {
        let used = engineServers
        guard settings.connectionEnabled, used.count == 1, radio?.configuration == nil, overallPhase == connectionPhase,
              let server = settings.servers.server(used[0].id) else { return nil }
        return ConnectionIssue(phase: connectionPhase, server: server)
    }

    /// The server that Edit server and Choose another server change: the first one that never
    /// connected, or without local network access when that is the problem shown; else the primary,
    /// which has no address when no server is saved.
    public var serverToRepair: ServerEntry {
        let list = settings.servers
        let failing = engineServers.filter { server in
            switch connectionPhase(of: server.id) {
            case .localNetworkDenied: true
            case .unreachable: connectionPhase != .localNetworkDenied
            case .off, .connecting, .delayed, .connected, .lost: false
            }
        }
        return failing.first.flatMap { list.server($0.id) } ?? list.primary
    }
}
