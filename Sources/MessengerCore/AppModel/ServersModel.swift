// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// The state of one server as the server screens show it.
public enum ServerStatus: Equatable, Sendable {
    /// The live connection state, for a server the engine is connected to or connecting to.
    case connection(ConnectionPhase)
    /// The server is turned off, or the app is disconnected.
    case disconnected

    /// The status line next to the colored dot, at the current time.
    public var label: String {
        label(now: Date())
    }

    /// The status line next to the colored dot, with the countdown of a delayed public hub
    /// ("Connecting in 25 s") measured from `now`.
    ///
    /// - Parameter now: The time the countdown is measured from.
    public func label(now: Date) -> String {
        switch self {
        case .connection(let phase): return phase.label(now: now)
        case .disconnected: return "Disconnected"
        }
    }

    /// Whether the server is turned on and the app tries to reach it.
    public var isActive: Bool {
        switch self {
        case .connection: return true
        case .disconnected: return false
        }
    }

    /// Whether the app tries to reach the server and failed, or lost it.
    public var hasFailed: Bool {
        if case .connection(let phase) = self { phase.isProblem } else { false }
    }

    /// Whether the server is connected now; only then does a row show its active peers.
    public var isConnected: Bool {
        self == .connection(.connected)
    }

    /// The retry schedule shown after the status of a server that is waiting to reconnect:
    /// `Retrying in 8 s`, `Retrying now…`, or `Waiting to retry` while the server keeps closing
    /// the connection (its back-off can last minutes, so the row gives no countdown). Nil when
    /// the server is not waiting for a retry.
    ///
    /// - Parameter now: The time the countdown is measured from.
    public func retryDetail(now: Date) -> String? {
        switch self {
        case .connection(let phase) where phase.isGuardWait:
            // The status itself says until when ("Paused until 21:40").
            return nil
        case .connection(.lost(let retryAt, let reason)), .connection(.unreachable(let retryAt, let reason)):
            if reason.hasPrefix(ConnectionStatus.publicHubsRefusedReason) {
                return "Off in the simulator"
            }
            if ConnectionStatus.isRefusedReason(reason) {
                return "Waiting to retry"
            }
            return ConnectionPhase.retryCountdown(retryAt: retryAt, now: now)
        case .connection, .disconnected:
            return nil
        }
    }

    /// Whether the server details offer "Retry now": the server is on and failing, paused,
    /// blocked by the hub, or a public hub that waits before it connects (the retry skips the
    /// wait). Not for local network access, which a retry cannot fix, nor for a public hub the
    /// simulator build refuses.
    public var offersRetry: Bool {
        switch self {
        case .connection(.delayed):
            return true
        case .connection(.lost(_, let reason)), .connection(.unreachable(_, let reason)):
            return !reason.hasPrefix(ConnectionStatus.publicHubsRefusedReason)
        case .connection, .disconnected:
            return false
        }
    }

    /// The text after the status in a server row: the retry schedule, or the active peers of a
    /// connected server (`3 active peers`). Nil when there is nothing to add.
    ///
    /// - Parameters:
    ///   - activePeerCount: The peers heard through the server within the active window.
    ///   - now: The time the retry countdown is measured from.
    public func rowDetail(activePeerCount: Int, now: Date) -> String? {
        if isConnected {
            return ServerStatus.peerCountText(activePeerCount)
        }
        return retryDetail(now: now)
    }

    /// The number of active peers in words, for example `1 active peer` or `3 active peers`.
    public static func peerCountText(_ count: Int) -> String {
        count == 1 ? "1 active peer" : "\(count) active peers"
    }
}

/// A connection problem of one server, as the Connection screen shows it in a notice.
public struct ServerNotice: Equatable, Sendable, Identifiable {
    /// The kind of problem, which picks the notice's symbol and tone.
    public enum Kind: Equatable, Sendable {
        /// A working connection dropped and the engine retries.
        case retry
        /// The server was never reached in this run.
        case unreachable
        /// iOS blocks local network access for the app.
        case localNetworkDenied
    }

    /// The id of the server the notice is about.
    public let id: UUID
    /// The kind of problem.
    public let kind: Kind
    /// The sentence of the notice, starting with the server's name when the list has several.
    public let text: String

    /// Creates a notice.
    public init(id: UUID, kind: Kind, text: String) {
        self.id = id
        self.kind = kind
        self.text = text
    }

    /// The notice of a server in a failure phase, or nil when the phase is not a problem.
    ///
    /// - Parameters:
    ///   - phase: The server's connection phase.
    ///   - server: The server, whose id the notice carries.
    ///   - namesServer: Whether to start the text with the server's name, because the list has
    ///     several servers.
    ///   - now: The time the retry countdown is measured from.
    public static func notice(for phase: ConnectionPhase, server: ServerEntry, namesServer: Bool, now: Date) -> ServerNotice? {
        let kind: Kind
        let text: String
        switch phase {
        case .delayed(_, let reason):
            // A wait on purpose: the status counts down, the notice says why.
            kind = .retry
            text = ConnectionPhase.shortReason(reason)
        case .lost(let retryAt, let reason):
            kind = .retry
            text = ConnectionPhase.retryText(reason: reason, retryAt: retryAt, now: now)
        case .unreachable(let retryAt, let reason)
            where phase.isGuardWait || reason.hasPrefix(ConnectionStatus.publicHubsRefusedReason):
            // A pause, a block or a refusal is not a server that did not respond.
            kind = .retry
            text = ConnectionPhase.retryText(reason: reason, retryAt: retryAt, now: now)
        case .unreachable:
            kind = .unreachable
            text = ConnectionPhase.unreachableNotice
        case .localNetworkDenied:
            kind = .localNetworkDenied
            text = ConnectionPhase.localNetworkNotice
        case .off, .connecting, .connected:
            return nil
        }
        return ServerNotice(id: server.id, kind: kind, text: namesServer ? "\(server.label): \(text)" : text)
    }
}

/// What a change to the server list ended with.
public enum ServerChangeResult: Equatable, Sendable {
    /// The list was saved; carries the saved server when there is one.
    case saved(ServerEntry?)
    /// Nothing was saved; carries a plain sentence for the user.
    case failed(String)

    /// Whether the change was saved.
    public var isSaved: Bool {
        if case .saved = self { return true }
        return false
    }
}

/// The view model of the server screens (Settings → Connection → Servers): reads and writes
/// the server list and tells each server's status.
///
/// The list is saved through `MessengerModel.updateServers(_:)`, which brings the running
/// engine in line without a restart: the engine connects to every server that is on at once,
/// and reports a status, and the announces heard, per server.
@MainActor
@Observable
public final class ServersModel {
    /// The app model, which owns the settings and the engine.
    @ObservationIgnored public let model: MessengerModel

    /// Creates the view model.
    public init(model: MessengerModel) {
        self.model = model
    }

    // MARK: - Reading

    /// The saved list.
    public var list: ServerList {
        model.settings.servers
    }

    /// The servers, in the order the user added them.
    public var servers: [ServerEntry] {
        list.servers
    }

    /// The servers in the order the lists show them (see `ServerDisplayOrder`).
    public var displayedServers: [ServerEntry] {
        model.settings.serverOrder.servers(of: list)
    }

    /// Whether the rows can be moved: the list has at least two servers.
    public var canReorder: Bool {
        servers.count > 1
    }

    /// The server with this id, if it is still in the list.
    public func server(_ id: UUID) -> ServerEntry? {
        list.server(id)
    }

    /// Whether servers can be removed: the last one only while a radio is saved, also when the radio
    /// is away or may only listen.
    public var canRemoveServers: Bool {
        list.canRemove || model.hasSavedRadio
    }

    /// What the user should know before the last server goes: how the radio that is left stands now
    /// (design/radio/README.md, Managing the last connection). Nil while other servers are saved.
    public func lastServerWarning(for id: UUID) -> String? {
        guard servers.count == 1, let server = list.server(id), model.hasSavedRadio else { return nil }
        let consequence = if model.radio?.isReady != true {
            "Your radio is disconnected. You’ll be offline until it reconnects or you add a server."
        } else if model.radio?.advice?.isListenOnly == true {
            "Your radio is set to listen only. You won’t be able to send messages."
        } else {
            "If it disconnects, you’ll be offline."
        }
        return "Without \(server.label), MagHop will rely on your radio. \(consequence)"
    }

    /// Whether the app tries to reach this server: the app is connected and the server is
    /// turned on. When the app is connected but every server is off, the engine still uses
    /// the primary server, so that one counts as on.
    public func isActive(_ id: UUID) -> Bool {
        guard model.settings.connectionEnabled, let server = list.server(id) else { return false }
        return server.isEnabled || (!list.hasEnabledServer && list.primary.id == id)
    }

    /// The server's status.
    public func status(of id: UUID) -> ServerStatus {
        guard isActive(id) else { return .disconnected }
        return .connection(model.connectionPhase(of: id))
    }

    /// Peers whose announce was heard through this server within the active window, most
    /// recent first.
    public func activePeers(on id: UUID, now: Date) -> [StoredPeer] {
        guard isActive(id) else { return [] }
        return model.activePeers(on: id, now: now)
    }

    /// How many peers were heard through this server within the active window: the count of
    /// `activePeers(on:now:)`, shown on the server rows so they match the server details.
    public func activePeerCount(on id: UUID, now: Date) -> Int {
        activePeers(on: id, now: now).count
    }

    /// The servers connected now, in the saved order: those whose rows show an active peer count.
    public var connectedServerIDs: [UUID] {
        servers.map(\.id).filter { status(of: $0).isConnected }
    }

    /// The connected servers, and our radio while it is on: where the active peers were heard.
    public var connectedRoutes: [UUID] {
        connectedServerIDs + (model.radio?.isReady == true ? [RadioModel.route] : [])
    }

    /// The active peers of every connected server and of our radio, each peer once, most recent first: the
    /// union of the sets the server rows count (`activePeers(on:now:)`). The Connection
    /// summary counts these and its "Active peers" section lists them.
    ///
    /// - Parameter now: The end of the active window.
    public func activePeers(now: Date) -> [StoredPeer] {
        model.activePeers(onAnyOf: connectedRoutes, now: now)
    }

    /// When an announce of `destination` was last heard through a connected server while the
    /// app runs, if one was: the time the "Active peers" section shows.
    ///
    /// - Parameter destination: The peer's destination hash.
    public func lastHeard(_ destination: Data) -> Date? {
        model.lastHeard(destination, onAnyOf: connectedRoutes)
    }

    /// When an announce was last heard through this server while the app runs, if one was.
    public func lastAnnounce(on id: UUID) -> Date? {
        guard isActive(id) else { return nil }
        return model.lastAnnounce(on: id)
    }

    /// Whether the screens should say which server a status or notice is about: the list has
    /// more than one server.
    public var namesServers: Bool {
        servers.count > 1
    }

    /// The notices of the servers that have a connection problem, in the order of the rows. Each
    /// starts with the server's name when the list has several servers (see `namesServers`).
    ///
    /// - Parameter now: The time the retry countdowns are measured from.
    public func notices(now: Date) -> [ServerNotice] {
        let named = namesServers
        return displayedServers.compactMap { server in
            guard case .connection(let phase) = status(of: server.id) else { return nil }
            return ServerNotice.notice(for: phase, server: server, namesServer: named, now: now)
        }
    }

    /// Whether saving `draft` should first explain the local network permission. Only for the Mac:
    /// on iPhone and iPad the system asks by itself during the connection.
    public func needsLocalNetworkRationale(for draft: ServerDraft) -> Bool {
        draft.isLocalNetworkHost && !model.settings.localNetworkRationaleShown
    }

    /// Records that the local network explanation was shown.
    public func markLocalNetworkRationaleShown() {
        model.markLocalNetworkRationaleShown()
    }

    // MARK: - Display order

    /// Whether a row can move by `offset` places: not beyond the ends of the list.
    public func canMove(_ id: UUID, by offset: Int) -> Bool {
        let servers = displayedServers
        guard let index = servers.firstIndex(where: { $0.id == id }) else { return false }
        return servers.indices.contains(index + offset)
    }

    /// Moves a row by `offset` places and saves the order.
    ///
    /// - Returns: The sentence to announce, or nil when nothing moved.
    public func move(_ id: UUID, by offset: Int) -> String? {
        guard let index = displayedServers.firstIndex(where: { $0.id == id }) else { return nil }
        return move(id, to: index + offset)
    }

    /// Moves a row to a position and saves the order. Connections, the primary server, and
    /// retries stay as they are.
    ///
    /// - Returns: The sentence to announce, for example "Home, position 2 of 3.", or nil when
    ///   nothing moved.
    public func move(_ id: UUID, to position: Int) -> String? {
        guard let server = server(id), model.moveServer(id, to: position) else { return nil }
        return "\(server.label), position \(position + 1) of \(servers.count)."
    }

    // MARK: - Changing

    /// Whether a "Retry now" of this server is running; its button shows progress meanwhile.
    public func isRetrying(_ id: UUID) -> Bool {
        model.retryingServers.contains(id)
    }

    /// "Retry now" on one server: one attempt now, past its pause or block when it has one
    /// (see `MessengerModel.retryServer(_:)`).
    public func retry(_ id: UUID) async {
        guard isActive(id) else { return }
        await model.retryServer(id)
    }

    /// Adds the server of a draft, turned on. While the app is disconnected it stays so.
    public func add(_ draft: ServerDraft) async -> ServerChangeResult {
        guard let server = draft.server() else { return .failed(ServerListError.invalid.message) }
        var list = list
        do throws(ServerListError) {
            try list.add(server)
        } catch {
            return .failed(error.message)
        }
        let result = await save(list)
        return result.isSaved ? .saved(server) : result
    }

    /// Changes the name, host, or port of a server.
    public func update(_ id: UUID, with draft: ServerDraft) async -> ServerChangeResult {
        guard let base = list.server(id) else { return .failed(ServerListError.notFound.message) }
        guard let server = draft.server(basedOn: base) else { return .failed(ServerListError.invalid.message) }
        var list = list
        do throws(ServerListError) {
            try list.update(server)
        } catch {
            return .failed(error.message)
        }
        let result = await save(list)
        return result.isSaved ? .saved(server) : result
    }

    /// Changes a server and tries it now (Connect on the form of a connection that failed). A new
    /// address is connected by the change itself; the same address gets a new attempt. When the last
    /// server was removed meanwhile, the one that was typed is added.
    public func updateAndConnect(_ id: UUID, with draft: ServerDraft) async -> ServerChangeResult {
        if list.isEmpty { return await add(draft) }
        let previous = list.server(id)?.addressKey
        let result = await update(id, with: draft)
        guard result.isSaved else { return result }
        if !model.settings.connectionEnabled {
            await model.connect()
        } else if list.server(id)?.addressKey == previous {
            if isActive(id) {
                // Only this one: the other servers keep their connections.
                await model.retryServer(id)
            } else {
                await model.retryConnection()
            }
        }
        return result
    }

    /// Uses Prometheus One in place of a server that failed (Choose another server). When it is in the
    /// list already it is turned on and tried now, and the failed server stays as it is.
    ///
    /// - Parameter id: The failed server.
    public func useDefaultServer(insteadOf id: UUID) async -> ServerChangeResult {
        let draft = DefaultServer.draft
        let defaultKey = ServerList.addressKey(host: DefaultServer.endpoint.host, port: DefaultServer.endpoint.port)
        guard draft.duplicateError(in: list, editing: id) != nil,
              let saved = servers.first(where: { $0.id != id && $0.addressKey == defaultKey }) else {
            return await updateAndConnect(id, with: draft)
        }
        if saved.isEnabled, model.settings.connectionEnabled {
            await model.retryServer(saved.id)
        } else {
            await connect(saved.id)
        }
        return .saved(server(saved.id))
    }

    /// Removes a server. Without a saved radio the last server cannot be removed; it can only be
    /// disconnected. The radio may have gone since the question, so this checks again.
    public func remove(_ id: UUID) async -> ServerChangeResult {
        let wasActive = isActive(id)
        var list = list
        do throws(ServerListError) {
            try list.remove(id, mayBecomeEmpty: model.hasSavedRadio)
        } catch {
            return .failed(error.message)
        }
        if wasActive, !list.hasEnabledServer, !list.isEmpty {
            // The removed server was the only one on: disconnect rather than connect to a
            // server the user turned off.
            await model.disconnect()
        }
        return await save(list)
    }

    /// Turns a server on, and the app's connection with it.
    public func connect(_ id: UUID) async {
        var list = list
        guard (try? list.setEnabled(true, for: id)) != nil else { return }
        guard (await save(list)).isSaved else { return }
        if !model.settings.connectionEnabled {
            await model.connect()
            // Turned on by the user: a paused server gets one attempt (with the engine running,
            // `updateServers` grants it).
            await model.grantAttemptIfPaused(id)
        }
    }

    /// Turns a server off. When no server is left on, the app disconnects; chats and contacts
    /// stay.
    public func disconnect(_ id: UUID) async {
        var list = list
        guard (try? list.setEnabled(false, for: id)) != nil else { return }
        if !list.hasEnabledServer {
            await model.disconnect()
        }
        _ = await save(list)
    }

    /// Connects the app (Connect in Settings): turns the first server on when every server is
    /// off, then connects.
    public func connectAll() async {
        if !list.hasEnabledServer, let first = list.servers.first {
            var list = list
            try? list.setEnabled(true, for: first.id)
            _ = await save(list)
        }
        await model.connect()
    }

    /// Disconnects the app (Disconnect in Settings). Which servers are on is kept.
    public func disconnectAll() async {
        await model.disconnect()
    }

    /// Saves a new list with the other settings unchanged.
    private func save(_ list: ServerList) async -> ServerChangeResult {
        guard list != self.list else { return .saved(nil) }
        guard model.settings.isComplete || model.settings.servers.isEmpty && model.settings.hasName else {
            return .failed("Choose your display name in Settings first.")
        }
        await model.updateServers(list)
        return .saved(nil)
    }
}
