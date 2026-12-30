// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import Network
import RNSKit

/// One careful attempt past a short-session pause or a hub block.
///
/// A pause is the engine's memory of how a hub treated *our address*. Two things make that
/// memory doubtful, and each waives the pause for one attempt without forgetting the counts:
///
/// - **The user asks** ("Retry now", `retryPausedServersNow()`): every paused or blocked server
///   gets one attempt at once (`PauseWaiver.Cause.user`, logged as "RETRY requested by you").
/// - **Our network changed** (`networkPathChanged(signature:)`): a hub blocks a client IP, and
///   a new network usually means a new public address. Every paused server gets one attempt.
/// - **The app returned to the foreground** (`reconnectNow(cause: .foreground)`): every paused
///   server gets one attempt.
///
/// Both events also reset every server's backoff and its count of refused connections, and
/// wake the servers waiting to reconnect: their next attempt starts at once, or
/// `reconnectMinimumGap` after the start of their previous one. The engine cannot learn its public address
///   without asking an outside service, which it never does: it compares the local path only
///   (interface types and names, gateways, local addresses, see `NetworkPathSignature`). A new
///   public address behind an unchanged local path (an ISP that renumbers the router) goes
///   unnoticed, and a changed local path behind the same public address (another Wi-Fi of the
///   same router) waives pauses that still apply; the careful attempt bounds the cost of that
///   to one short session.
///
/// The attempt is judged as it ends: a session that lives `minimumSessionDuration` verifies
/// the address (the block goes, the count drops to one below the limit, so a new short session
/// pauses again at once); a short session, a failed connect or a close with the sign of a block
/// ends the waiver, and the pause is back at once (a block sign blocks at the first time).
extension EngineCore {
    /// A waived pause of one host.
    struct PauseWaiver: Equatable {
        /// Why the pause is waived.
        enum Cause: Equatable {
            /// The user asked to retry.
            case user
            /// The network path changed.
            case networkChange
            /// The app returned to the foreground.
            case foreground
        }

        /// Why the pause is waived.
        var cause: Cause
        /// When the attempt may start.
        var notBefore: Date
    }

    /// Whether a host key has a waiver, and until when its attempt must wait (nil: now).
    func waiverWait(forHost host: String) -> (waived: Bool, until: Date?) {
        guard let waiver = pauseWaivers[host] else { return (false, nil) }
        return (true, now() < waiver.notBefore ? waiver.notBefore : nil)
    }

    /// The paused host keys of the current servers, ignoring waivers.
    func pausedServers() -> [ServerEndpoint] {
        servers.filter { server in
            let host = EnginePacing.hostKey(for: server.endpoint)
            let waiver = pauseWaivers.removeValue(forKey: host)
            defer { if let waiver { pauseWaivers[host] = waiver } }
            return connectionPause(for: server.endpoint) != nil
        }
    }

    /// "Retry now": every paused or blocked server gets one attempt at once, and every public
    /// hub skips its delay for its next socket (the user is in front of the app).
    func retryPausedServersNow() {
        let time = now()
        skipPublicHubDelay(of: servers)
        for server in pausedServers() {
            let host = EnginePacing.hostKey(for: server.endpoint)
            pauseWaivers[host] = PauseWaiver(cause: .user, notBefore: time)
            log("RETRY requested by you for \(server.endpoint.host):\(server.endpoint.port)")
        }
    }

    /// "Retry now" on one server: a paused or blocked server gets one attempt past its pause,
    /// and a server waiting for its next reconnect connects at once. Other servers keep their
    /// pauses and schedules; the server's backoff is kept for the attempts after this one.
    ///
    /// - Parameter id: The app's id of the server.
    /// - Returns: Whether an attempt was started: false when the server is not in the run, is
    ///   connected, or is already connecting.
    func retryServerNow(_ id: UUID) -> Bool {
        guard running, let server = servers.first(where: { $0.id == id }) else { return false }
        let interface = Self.interfaceID(server)
        guard connections[interface] == nil, statuses[interface] != .connecting else { return false }
        if !grantUserAttemptIfPaused(server) {
            log("RETRY requested by you for \(server.endpoint.host):\(server.endpoint.port)")
        }
        // An explicit request of the user: the server's next socket skips the public-hub delay.
        skipPublicHubDelay(of: [server])
        // The loop sleeps (backoff or pause) or waits at a gate: start it again from the top.
        connectionTasks[interface]?.cancel()
        startConnection(to: server, run: runNumber)
        return true
    }

    /// Lets the next socket to each public hub among `servers` open without its delay (see
    /// `PublicHubDelay`), as the user asked for it; the skip ends when that socket opens.
    func skipPublicHubDelay(of servers: [ServerEndpoint]) {
        for server in servers where scope(of: server.endpoint) == .public {
            publicHubDelaySkips.insert(EnginePacing.hostKey(for: server.endpoint))
        }
    }

    /// Gives a server whose host is paused (short sessions, from this launch or restored) or
    /// blocked by the hub one attempt now, as the user asked for it, and logs it as "RETRY
    /// requested by you". The counts and blocks stay; the attempt is judged as it ends.
    ///
    /// - Returns: Whether the server was paused and got the attempt.
    @discardableResult
    func grantUserAttemptIfPaused(_ server: ServerEndpoint) -> Bool {
        let host = EnginePacing.hostKey(for: server.endpoint)
        let waiver = pauseWaivers.removeValue(forKey: host)
        guard connectionPause(for: server.endpoint) != nil else {
            if let waiver { pauseWaivers[host] = waiver }
            return false
        }
        pauseWaivers[host] = PauseWaiver(cause: .user, notBefore: now())
        log("RETRY requested by you for \(server.endpoint.host):\(server.endpoint.port)")
        return true
    }

    /// `grantUserAttemptIfPaused(_:)` for the server with the app's id `id`, if it is in the run.
    func grantUserAttemptIfPaused(id: UUID) {
        guard running, let server = servers.first(where: { $0.id == id }) else { return }
        grantUserAttemptIfPaused(server)
    }

    /// Takes a new signature of the network path. The first one is only remembered; a different
    /// one waives the pause of every paused server once (see the extension's description), and
    /// lets the preferred relay be tried again soon, unless the network is gone. For a while, the
    /// connections whose local address is gone are closed (see `EngineCore+LostAddress`).
    func networkPathChanged(signature: String) {
        guard let previous = networkSignature else {
            networkSignature = signature
            return
        }
        guard previous != signature else { return }
        networkSignature = signature
        reconnectNow(cause: .networkChange)
        watchAddresses()
        if isConnected, !signature.hasPrefix("unsatisfied") {
            connectionReturnedForPreferredRelay(settling: configuration.networkChangeSettleTime)
        }
    }

    /// Reconnects every server that is not connected now, ignoring the backoff, after a change
    /// of the network path or a return to the foreground: the failures counted before said
    /// nothing about the new situation. Resets every backoff and count of refused connections,
    /// gives each paused server one careful attempt (its counts stay, see the extension's
    /// description), and wakes every server waiting to reconnect. No attempt starts within
    /// `reconnectMinimumGap` of the previous attempt on the same server.
    func reconnectNow(cause: PauseWaiver.Cause) {
        backoffs = [:]
        refusedConnections = [:]
        let time = now()
        // The wait of our own servers after short sessions is not waived, only a block by the hub.
        let paused = pausedServers().filter { server in
            !configuration.isOwnServer(host: server.endpoint.host)
                || pauseKeys(for: server.endpoint).contains { hubBlocks[$0] != nil }
        }
        for server in paused {
            pauseWaivers[EnginePacing.hostKey(for: server.endpoint)] = PauseWaiver(cause: cause, notBefore: time)
        }
        let event = cause == .foreground ? "FOREGROUND" : "NETWORK changed"
        let woken = running ? wakeWaitingServers() : 0
        log("\(event): \(paused.count) paused server\(paused.count == 1 ? "" : "s") to verify, \(woken) reconnecting now")
    }

    /// Restarts the loop of every server of the run that waits to reconnect (backoff, pause or
    /// refusal), so that it attempts at once, or `reconnectMinimumGap` after the start of its
    /// previous attempt. Servers that are connected, connecting, or waiting on the delay of a
    /// public hub (which ends within `publicHubMaximumDelay`) are left alone.
    ///
    /// - Returns: How many servers were woken.
    @discardableResult
    func wakeWaitingServers() -> Int {
        let time = now()
        let gap = max(0, configuration.reconnectMinimumGap.isFinite ? configuration.reconnectMinimumGap : 0)
        var woken = 0
        for server in servers {
            let interface = Self.interfaceID(server)
            guard connections[interface] == nil,
                  case .waitingToReconnect(let retryAt, let reason)? = statuses[interface],
                  !ConnectionStatus.isPublicHubDelayReason(reason),
                  reason != ConnectionStatus.publicHubsRefusedReason else { continue }
            let earliest = lastAttemptStarts[interface].map { $0.addingTimeInterval(gap) } ?? time
            let notBefore = max(time, earliest)
            // Already due sooner than the gap allows: nothing to change.
            guard retryAt > notBefore else { continue }
            connectionTasks[interface]?.cancel()
            startConnection(to: server, run: runNumber, notBefore: notBefore > time ? notBefore : nil, reason: reason)
            woken += 1
        }
        return woken
    }

    /// Ends the waiver of a host whose attempt ended without a session that verified it:
    /// connected briefly (`short`, already counted), failed to connect, or closed with the
    /// sign of a block (`noteBlockSignature` handles that one). The pause is back at once.
    func settleWaiver(on endpoint: NodeEndpoint, lasted: TimeInterval?, closedByEngine: Bool) {
        let host = EnginePacing.hostKey(for: endpoint)
        guard pauseWaivers[host] != nil else { return }
        // The engine closed it (stop, background): the attempt was not judged; keep the waiver.
        if closedByEngine { return }
        if let lasted, lasted >= max(configuration.minimumSessionDuration, configuration.backboneFlapThreshold) {
            verify(endpoint)
            return
        }
        pauseWaivers[host] = nil
        if lasted != nil {
            for key in pauseKeys(for: endpoint) {
                guard var record = shortSessions[key] else { continue }
                record.count = max(record.count, shortSessionLimit(forKey: key))
                shortSessions[key] = record
            }
            emitPacingIfChanged()
            persistHubGuard()
        }
        log("RETRY of \(endpoint.host):\(endpoint.port) failed; paused again")
    }

    /// Verifies the waived hosts whose connection has lived `minimumSessionDuration`: the
    /// hub accepts our address. Their block goes and their counts drop to one below the limit.
    func verifyWaivedConnections() {
        guard !pauseWaivers.isEmpty else { return }
        let time = now()
        for server in servers {
            let host = EnginePacing.hostKey(for: server.endpoint)
            guard pauseWaivers[host] != nil, let connection = connections[Self.interfaceID(server)],
                  time.timeIntervalSince(connection.connectedAt) >= max(configuration.minimumSessionDuration, configuration.backboneFlapThreshold) else { continue }
            verify(server.endpoint)
        }
    }

    /// Ends the waiver of a host whose attempt lived long enough: its block goes, and its counts
    /// drop to one below the limit, so that the next short session pauses it again at once.
    func verify(_ endpoint: NodeEndpoint) {
        pauseWaivers[EnginePacing.hostKey(for: endpoint)] = nil
        for key in pauseKeys(for: endpoint) {
            hubBlocks[key] = nil
            hubBlockSuspects[key] = nil
            hubBlockCounts[key] = nil
            if var record = shortSessions[key] {
                record.count = min(record.count, max(0, shortSessionLimit(forKey: key) - 1))
                shortSessions[key] = record
            }
        }
        log("RETRY of \(endpoint.host):\(endpoint.port) verified: the hub accepts this network")
        emitPacingIfChanged()
        persistHubGuard()
    }

    /// Starts watching the network path, once per engine, unless the configuration turns it off.
    func startPathMonitorIfNeeded() {
        guard configuration.monitorsNetworkPath, pathMonitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let signature = NetworkPathSignature.of(path)
            Task { await self?.networkPathChanged(signature: signature) }
        }
        monitor.start(queue: DispatchQueue(label: "MessengerCore.EnginePathMonitor", qos: .utility))
        pathMonitor = monitor
    }
}

/// A text that changes when the local network path changes: the status, the interfaces in use
/// (type and name), the gateways, and the local addresses of those interfaces (link-local
/// addresses excluded). It cannot see the public address (see `EngineCore+PauseWaivers`).
enum NetworkPathSignature {
    /// The signature of a path.
    static func of(_ path: NWPath) -> String {
        let interfaces = path.availableInterfaces.map { "\($0.type):\($0.name)" }.sorted()
        let gateways = path.gateways.map { "\($0)" }.sorted()
        let addresses = localAddresses(of: Set(path.availableInterfaces.map(\.name)))
        return ["\(path.status)", interfaces.joined(separator: ","), gateways.joined(separator: ","), addresses.joined(separator: ",")]
            .joined(separator: "|")
    }

    /// The IPv4 and global IPv6 addresses of the named interfaces (`getifaddrs`), sorted.
    static func localAddresses(of names: Set<String>) -> [String] {
        addresses { names.contains($0) }.filter { !$0.lowercased().hasPrefix("fe80") }.sorted()
    }

    /// Every IP address of this device, as `TCPClientInterface.localAddress` writes them: without an
    /// IPv6 zone, in lowercase. Empty when the system does not tell them.
    static func deviceAddresses() -> Set<String> {
        deviceAddresses { _ in true }
    }

    /// The same of the interfaces that may lead to a local network without the internet.
    static func localNetworkAddresses() -> Set<String> {
        deviceAddresses(where: isLocalNetwork)
    }

    /// Whether an interface is a Wi-Fi, an Ethernet or a bridge of them, or a personal hotspot; not
    /// mobile data nor a VPN.
    static func isLocalNetwork(_ name: String) -> Bool {
        ["en", "bridge", "ap"].contains(String(name.prefix { !$0.isNumber }))
    }

    /// The addresses of the interfaces whose name `isIncluded` accepts, without an IPv6 zone, in
    /// lowercase.
    private static func deviceAddresses(where isIncluded: (String) -> Bool) -> Set<String> {
        Set(addresses(where: isIncluded).map { String($0.prefix { $0 != "%" }).lowercased() })
    }

    /// The IPv4 and IPv6 addresses (`getifaddrs`) of the interfaces whose name `isIncluded` accepts.
    private static func addresses(where isIncluded: (String) -> Bool) -> Set<String> {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(first) }
        var result: Set<String> = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = cursor {
            cursor = entry.pointee.ifa_next
            guard let address = entry.pointee.ifa_addr, isIncluded(String(cString: entry.pointee.ifa_name)) else { continue }
            let family = Int32(address.pointee.sa_family)
            guard family == AF_INET || family == AF_INET6 else { continue }
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let length = socklen_t(family == AF_INET ? MemoryLayout<sockaddr_in>.size : MemoryLayout<sockaddr_in6>.size)
            guard getnameinfo(address, length, &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            result.insert(String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self))
        }
        return result
    }
}
