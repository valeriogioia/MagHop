// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// The parts of the address protection (see `EngineCore+ShortSessions`) that look past one
/// process and one connection.
///
/// **Sessions cut by the end of the process.** A reinstall, `devicectl --terminate-existing`, a
/// swipe in the app switcher or a kill of the suspended app closes every socket at once, and the
/// engine never sees it. So, while a socket is open, the engine keeps a record of it in the
/// saved `HubGuardState`: host, address, when it opened, and a last-alive time refreshed every
/// `sessionHeartbeatInterval` seconds. A clean end removes the record (the session is counted as
/// usual); a record that reaches `backboneFlapThreshold` can no longer count and goes too. At the
/// next start, every record left by another process counts as one short session.
///
/// **Blocks.** A blocked address is accepted and closed at once, without a byte. Two such
/// connections in a row to one host or address (`hubBlockSignatureThreshold`) mean the hub
/// blocks this network: the engine leaves it alone for `hubBlockDuration` from the first.
///
/// **Public hubs.** They get a lower short-session limit, may wait before connecting in the
/// foreground to protect the hub's budget of short sessions (`PublicHubDelay`: the wait grows
/// with the short sessions recorded for the hub, and with the share of quick visits to the
/// app), and connect in the background only while the background task can keep the socket
/// open for `minimumSessionDuration` (`PublicHubAccess`). "Retry now" skips the wait.
/// Simulator builds refuse them unless allowed (`EngineConfiguration.refusesPublicHubs`).
///
/// The state is written through `HubGuardPersisting`, which coalesces writes on its own queue:
/// neither the engine nor the network queue waits for storage.
extension EngineCore {
    /// What the public-hub gate says about a server right now.
    enum PublicHubGate: Equatable {
        /// Connect.
        case open
        /// Foreground: wait until the date, to protect the hub's budget (`PublicHubDelay`); the
        /// reason is one of `ConnectionStatus.publicHubDelayReason` and `publicHubSpacingReason`.
        case delay(until: Date, reason: String)
        /// Background: wait until the access changes.
        case background
        /// Never, in this build (see `EngineConfiguration.refusesPublicHubs`).
        case refused
    }

    // MARK: - Scope

    /// The scope of a host or address key: an address by its value, a host name by the address
    /// it last connected to or resolved to; a name never resolved counts as a public hub.
    func scope(ofKey key: String) -> HubScope {
        if configuration.hubScopePolicy == .allPublic { return .public }
        if let scope = HubScope.ofAddress(key) { return scope }
        if let address = hostAddresses[key], let scope = HubScope.ofAddress(address) { return scope }
        return hostScopes[key] ?? .public
    }

    /// The scope of a server.
    func scope(of endpoint: NodeEndpoint) -> HubScope {
        scope(ofKey: EnginePacing.hostKey(for: endpoint))
    }

    /// Resolves a server's host name once, when nothing tells its scope yet, so that a name on
    /// the local network is not delayed like a public hub.
    func resolveScopeIfNeeded(of endpoint: NodeEndpoint) async {
        guard configuration.hubScopePolicy == .automatic else { return }
        let host = EnginePacing.hostKey(for: endpoint)
        guard HubScope.ofAddress(host) == nil, hostAddresses[host] == nil, hostScopes[host] == nil else { return }
        let addresses = await HubScope.resolve(host)
        hostScopes[host] = HubScope.ofResolved(addresses)
    }

    // MARK: - Public hub gate

    /// Changes when sockets to public hubs may open; sockets already open stay open. A move to
    /// `.afterDelay` starts a new stay in the foreground, from which the delay of public hubs
    /// counts; a move away from it ends the stay and records how long it lasted.
    func setPublicHubAccess(_ access: PublicHubAccess) {
        let returnsToForeground = access == .afterDelay && publicHubAccess != .afterDelay
        if access != .afterDelay, publicHubAccess == .afterDelay {
            endForegroundVisit()
        }
        if access == .afterDelay, publicHubAccess != .afterDelay || foregroundVisitStart == nil {
            beginForegroundVisit()
        }
        if access != publicHubAccess {
            publicHubWaitsLogged = []
        }
        publicHubAccess = access
        if access != .afterDelay {
            cancelContactPathRequest()
        }
        if returnsToForeground {
            // Sockets may have died while the app was suspended: reconnect now, not at the end
            // of a backoff that grew in the background.
            reconnectNow(cause: .foreground)
        }
    }

    /// Starts a stay in the foreground now: the delay of public hubs counts from here, skips
    /// and logged decisions of the previous stay are dropped, and the start is saved, so that a
    /// process that ends during the stay leaves it as a quick visit.
    func beginForegroundVisit() {
        foregroundVisitStart = now()
        publicHubDelaySkips = []
        publicHubDecisionsLogged = []
        persistHubGuard()
    }

    /// Ends the current stay in the foreground, if one runs, and records how long it lasted
    /// (the latest `visitHistoryLength` are kept).
    func endForegroundVisit() {
        guard let start = foregroundVisitStart else { return }
        foregroundVisitStart = nil
        recordVisit(max(0, now().timeIntervalSince(start)))
        persistHubGuard()
    }

    /// Adds the length of one stay in the foreground to the history, keeping the latest
    /// `visitHistoryLength`.
    func recordVisit(_ duration: TimeInterval) {
        foregroundVisits.append(duration.isFinite ? duration : 0)
        let limit = max(1, configuration.visitHistoryLength)
        if foregroundVisits.count > limit {
            foregroundVisits.removeFirst(foregroundVisits.count - limit)
        }
    }

    /// Whether a socket to `endpoint` may open now (see `PublicHubAccess`).
    func publicHubGate(for endpoint: NodeEndpoint) -> PublicHubGate {
        guard scope(of: endpoint) == .public else { return .open }
        if configuration.refusesPublicHubs { return .refused }
        let time = now()
        switch publicHubAccess {
        case .afterDelay:
            return publicHubDelay(for: endpoint).map { .delay(until: $0.until, reason: $0.reason) } ?? .open
        case .heldUntil(let deadline):
            let needed = max(0, configuration.minimumSessionDuration)
            return time.addingTimeInterval(needed) <= deadline ? .open : .background
        case .closed:
            return .background
        }
    }

    /// The short sessions recorded for a server within `shortSessionMemory`: the most of the
    /// host's record and its address's, which both count the same sessions (they come from the
    /// pacing state, from sessions of this launch, and from sessions cut by a process death).
    func recordedShortSessions(for endpoint: NodeEndpoint) -> Int {
        let time = now()
        return pauseKeys(for: endpoint).compactMap { key -> Int? in
            guard let record = shortSessions[key],
                  time < record.last.addingTimeInterval(configuration.shortSessionMemory) else { return nil }
            return record.count
        }.max() ?? 0
    }

    /// Until when a public hub waits in the foreground, and why, or nil when it connects now
    /// (see `PublicHubDelay`). The budget part counts from the start of the stay in the
    /// foreground, the spacing from the start of the hub's last session; a skip by "Retry now"
    /// removes both. Logs the decision once per stay and host.
    func publicHubDelay(for endpoint: NodeEndpoint) -> (until: Date, reason: String)? {
        let host = EnginePacing.hostKey(for: endpoint)
        if let ownKey = ownServerKey(forHost: host) {
            logOwnServerDecision(for: endpoint, key: ownKey)
            return nil
        }
        if publicHubDelaySkips.contains(host) { return nil }
        let time = now()
        let maximum = max(0, configuration.publicHubMaximumDelay)
        let remaining = PublicHubDelay.remainingBudget(recorded: recordedShortSessions(for: endpoint), configuration: configuration)
        let glance = PublicHubDelay.glanceFactor(visits: foregroundVisits, configuration: configuration)
        let budgetWait = PublicHubDelay.delay(
            spacing: 0, budgetDelay: PublicHubDelay.budgetDelay(remaining: remaining, configuration: configuration),
            glanceFactor: glance, configuration: configuration
        )
        let budgetUntil = (foregroundVisitStart ?? time).addingTimeInterval(budgetWait)
        var spacingUntil: Date?
        if let last = lastSessionStarts[host] {
            let spacing = PublicHubDelay.spacing(sinceLastStart: time.timeIntervalSince(last), configuration: configuration)
            spacingUntil = time.addingTimeInterval(min(maximum, spacing))
        }
        var result: (until: Date, reason: String)?
        if budgetUntil > time {
            result = (budgetUntil, ConnectionStatus.publicHubDelayReason)
        }
        if let spacingUntil, spacingUntil > time, spacingUntil >= (result?.until ?? .distantPast) {
            result = (spacingUntil, ConnectionStatus.publicHubSpacingReason)
        }
        if publicHubDecisionsLogged.insert(host).inserted {
            let name = "\(endpoint.host):\(endpoint.port)"
            let wait = result.map { max(1, Int($0.until.timeIntervalSince(time).rounded(.up))) }
            let decision = wait.map { "connecting in \($0) s" } ?? "connecting now"
            let budget = "budget \(max(0, remaining)) of \(max(0, configuration.hubTolerance - configuration.hubSafetyMargin))"
            let visits = foregroundVisits.suffix(max(1, configuration.visitHistoryLength)).count < max(1, configuration.visitHistoryMinimum)
                ? "quick visits not known yet" : "quick visits \(Int((glance * 100).rounded()))%"
            let spacing = result?.reason == ConnectionStatus.publicHubSpacingReason ? "last session started moments ago, " : ""
            log("PUBLIC HUB \(name) \(decision) (\(spacing)\(budget), \(visits))")
        }
        return result
    }

    /// Seconds until a socket to `endpoint` may open by the spacing of public hubs
    /// (`publicHubSessionSpacing` from the start of its last session), or 0: for a local host, a
    /// hub whose delay the user skipped, one of our servers, or outside the foreground.
    func publicHubSpacingWait(for endpoint: NodeEndpoint) -> TimeInterval {
        guard scope(of: endpoint) == .public, publicHubAccess == .afterDelay,
              !configuration.isOwnServer(host: endpoint.host) else { return 0 }
        let host = EnginePacing.hostKey(for: endpoint)
        guard !publicHubDelaySkips.contains(host), let last = lastSessionStarts[host] else { return 0 }
        let spacing = PublicHubDelay.spacing(sinceLastStart: now().timeIntervalSince(last), configuration: configuration)
        return min(max(0, configuration.publicHubMaximumDelay), spacing)
    }

    /// Reports a public hub that waits on purpose in the foreground ("Connecting in 25 s") and
    /// waits for at most a second, so that a skip, a change of access or of the run is seen soon.
    func waitOutPublicHubDelay(until: Date, reason: String, server: ServerEndpoint) async {
        let id = Self.interfaceID(server)
        let status = ConnectionStatus.waitingToReconnect(retryAt: until, reason: reason)
        if statuses[id] != status {
            setServerStatus(id, status)
        }
        try? await Task.sleep(for: .seconds(min(1, max(0.01, until.timeIntervalSince(now())))))
    }

    /// Waits for the public-hub gate of a server in the background, for at most a second, so
    /// that a change of access or of the run is seen soon. The server stays "connecting": the
    /// wait is part of the way to the connection, not a failure.
    func waitForPublicHubGate(server: ServerEndpoint) async {
        let id = Self.interfaceID(server)
        if statuses[id] != .connecting {
            setServerStatus(id, .connecting)
        }
        let host = EnginePacing.hostKey(for: server.endpoint)
        if publicHubWaitsLogged.insert(host).inserted {
            log("PUBLIC HUB \(server.endpoint.host):\(server.endpoint.port) not connected in the background")
        }
        try? await Task.sleep(for: .seconds(1))
    }

    /// Reports a public hub refused in this build, logs it once, and waits a minute.
    func waitOutPublicHubRefusal(server: ServerEndpoint) async {
        let id = Self.interfaceID(server)
        let status = ConnectionStatus.waitingToReconnect(
            retryAt: now().addingTimeInterval(3600), reason: ConnectionStatus.publicHubsRefusedReason
        )
        if case .waitingToReconnect(_, let reason)? = statuses[id], reason == ConnectionStatus.publicHubsRefusedReason {
            // Already reported.
        } else {
            setServerStatus(id, status)
        }
        if !publicHubRefusalLogged {
            publicHubRefusalLogged = true
            log("PUBLIC HUBS refused in the simulator: not connecting to \(server.endpoint.host):\(server.endpoint.port)"
                + " (set \(EngineConfiguration.allowPublicHubsVariable)=1 to allow)")
        }
        try? await Task.sleep(for: .seconds(60))
    }

    // MARK: - Open sessions

    /// Records a socket that just became ready, and writes the record at once: a kill a second
    /// later must find it at the next start.
    func beginSessionRecord(for interface: TCPClientInterface, endpoint: NodeEndpoint) {
        guard configuration.backboneFlapThreshold > 0 else { return }
        let time = now()
        let record = HubGuardState.OpenSession(
            host: EnginePacing.hostKey(for: endpoint), address: interface.remoteAddress,
            openedAt: time, lastAlive: time, launch: HubGuardState.currentLaunch
        )
        openSessions[ObjectIdentifier(interface)] = (interface, record)
        persistHubGuard()
        startHeartbeatIfNeeded()
    }

    /// Drops the record of a socket that ended cleanly (the session is counted by the caller).
    func endSessionRecord(for interface: TCPClientInterface) {
        guard openSessions.removeValue(forKey: ObjectIdentifier(interface)) != nil else { return }
        persistHubGuard()
    }

    /// Starts the task that refreshes the open-session records, unless it runs.
    func startHeartbeatIfNeeded() {
        guard heartbeatTask == nil else { return }
        let interval = configuration.sessionHeartbeatInterval.isFinite ? max(0.01, configuration.sessionHeartbeatInterval) : 5
        let tolerance = Duration.seconds(interval * Self.periodicTimerTolerance)
        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(interval), tolerance: tolerance)
                guard let self, await self.refreshSessionRecords() else { return }
            }
        }
    }

    /// Refreshes the last-alive time of every open socket, and drops the records of sockets
    /// that closed (a lingering socket the engine closed reaches the minimum duration) or that
    /// lived `backboneFlapThreshold` already. Returns whether records remain; the heartbeat
    /// stops otherwise.
    func refreshSessionRecords() -> Bool {
        let time = now()
        var changed = false
        for (key, entry) in openSessions {
            if !entry.interface.isOpen || time.timeIntervalSince(entry.record.openedAt) >= configuration.backboneFlapThreshold {
                openSessions[key] = nil
                changed = true
            } else {
                var record = entry.record
                record.lastAlive = time
                if record.address == nil {
                    record.address = entry.interface.remoteAddress
                }
                openSessions[key] = (entry.interface, record)
                changed = true
            }
        }
        if changed {
            persistHubGuard()
        }
        if openSessions.isEmpty {
            heartbeatTask = nil
            return false
        }
        return true
    }

    // MARK: - Blocks

    /// Looks at a session that ended without the engine closing it for the sign of a block:
    /// ready, then closed within `hubBlockSignatureWindow` without a byte. The second in a row on
    /// the host or its address blocks both for `hubBlockDuration` from the first; any other
    /// session clears the series.
    func noteBlockSignature(on endpoint: NodeEndpoint, address: String?, lasted: TimeInterval, bytesReceived: Int) {
        guard configuration.hubBlockSignatureThreshold > 0 else { return }
        let host = EnginePacing.hostKey(for: endpoint)
        var keys = [host]
        if let address, address != host {
            keys.append(address)
        }
        let time = now()
        guard lasted < configuration.hubBlockSignatureWindow, bytesReceived == 0 else {
            if keys.contains(where: { hubBlockSuspects[$0] != nil }) {
                for key in keys {
                    hubBlockSuspects[key] = nil
                    hubBlockCounts[key] = nil
                }
                persistHubGuard()
            }
            return
        }
        for key in keys {
            hubBlockSuspects[key] = min(hubBlockSuspects[key] ?? time, time)
            hubBlockCounts[key, default: 0] += 1
        }
        let count = keys.compactMap { hubBlockCounts[$0] }.max() ?? 0
        // On a careful attempt past a pause, the first sign of a block is enough.
        let waived = pauseWaivers[host] != nil
        if count >= configuration.hubBlockSignatureThreshold || waived {
            let first = keys.compactMap { hubBlockSuspects[$0] }.min() ?? time
            // A local host gets a short block: only public hubs run the backbone's 12 hours.
            let until = first.addingTimeInterval(blockDuration(forKey: host))
            for key in keys {
                hubBlockSuspects[key] = nil
                hubBlockCounts[key] = nil
                hubBlocks[key] = max(hubBlocks[key] ?? until, until)
            }
            log("SHORT SESSION \(host) blocked by hub until \(clock.string(from: until))")
        }
        persistHubGuard()
    }

    // MARK: - Persistence

    /// Reads the saved state once, at the first start: takes back the short sessions, blocks,
    /// suspects and host addresses, and counts every open-session record of another process
    /// that was seen open for less than `backboneFlapThreshold` as one short session. Those
    /// records are then removed.
    func loadHubGuardIfNeeded() {
        guard !hubGuardLoaded else { return }
        hubGuardLoaded = true
        guard let hubGuard, let state = hubGuard.load() else { return }
        let time = now()
        for (key, record) in state.shortSessions where record.last.timeIntervalSince1970.isFinite && record.count > 0 && key.count <= 255 {
            let restored = EnginePacing.ShortSessions(count: min(record.count, 1000), last: min(record.last, time))
            if let known = shortSessions[key], known.last >= restored.last { continue }
            shortSessions[key] = restored
        }
        for (host, address) in state.hostAddresses where hostAddresses[host] == nil
            && host.count <= 255 && !address.isEmpty && address.count <= 64 {
            hostAddresses[host] = address
        }
        let longestBlock = max(0, configuration.hubBlockDuration)
        for (key, until) in state.blocks where until.timeIntervalSince1970.isFinite && until > time && key.count <= 255 {
            // A block never lasts longer than one block from now, whatever the clock did; a
            // local host's never longer than its short block.
            hubBlocks[key] = min(until, time.addingTimeInterval(blockDuration(forKey: key)))
        }
        for (key, first) in state.suspects where first.timeIntervalSince1970.isFinite && key.count <= 255
            && time.timeIntervalSince(first) < longestBlock {
            hubBlockSuspects[key] = min(first, time)
            hubBlockCounts[key] = 1
        }
        for duration in state.visits.suffix(max(1, configuration.visitHistoryLength)) where duration.isFinite && duration >= 0 {
            foregroundVisits.append(min(duration, 365 * 86400))
        }
        if state.visitStart != nil {
            // The previous process ended during a stay in the foreground: count it as quick.
            recordVisit(0)
        }
        var counted = 0
        for session in state.sessions {
            guard session.launch != HubGuardState.currentLaunch else {
                foreignSessions.append(session)
                continue
            }
            if session.openedAt <= time, session.host.count <= 255 {
                lastSessionStarts[session.host] = max(lastSessionStarts[session.host] ?? session.openedAt, session.openedAt)
            }
            let seen = session.lastAlive.timeIntervalSince(session.openedAt)
            guard seen.isFinite, seen < configuration.backboneFlapThreshold, session.host.count <= 255 else { continue }
            let endedAt = min(time, session.lastAlive.addingTimeInterval(max(0, configuration.sessionHeartbeatInterval)))
            addShortSession(
                host: session.host, address: session.address.flatMap { $0.count <= 64 ? $0 : nil },
                endedAt: endedAt, lasted: seen, note: "cut when the app ended", escalates: false
            )
            counted += 1
        }
        if counted > 0 || !state.sessions.isEmpty {
            log("HUB GUARD restored: \(counted) session\(counted == 1 ? "" : "s") cut when the app ended counted")
        }
        persistHubGuard()
    }

    /// The state to save now.
    func hubGuardSnapshot() -> HubGuardState {
        let limit = HubGuardState.maximumKeys
        let sessions = openSessions.values.map(\.record).sorted { $0.openedAt < $1.openedAt } + foreignSessions
        let short = shortSessions.sorted { ($0.value.last, $0.key) > ($1.value.last, $1.key) }.prefix(limit)
        let blocks = hubBlocks.sorted { ($0.value, $0.key) > ($1.value, $1.key) }.prefix(limit)
        let suspects = hubBlockSuspects.sorted { ($0.value, $0.key) > ($1.value, $1.key) }.prefix(limit)
        let current = Set(servers.map { EnginePacing.hostKey(for: $0.endpoint) })
        let rank = { (host: String) in current.contains(host) ? 0 : 1 }
        let addresses = hostAddresses.sorted { (rank($0.key), $0.key) < (rank($1.key), $1.key) }.prefix(limit)
        return HubGuardState(
            sessions: Array(sessions.suffix(HubGuardState.maximumSessions)),
            shortSessions: Dictionary(uniqueKeysWithValues: short.map { ($0.key, $0.value) }),
            blocks: Dictionary(uniqueKeysWithValues: blocks.map { ($0.key, $0.value) }),
            suspects: Dictionary(uniqueKeysWithValues: suspects.map { ($0.key, $0.value) }),
            hostAddresses: Dictionary(uniqueKeysWithValues: addresses.map { ($0.key, $0.value) }),
            visits: Array(foregroundVisits.suffix(max(1, configuration.visitHistoryLength))),
            visitStart: foregroundVisitStart
        )
    }

    /// Hands the state to `hubGuard` when it changed since the last time. The store writes it
    /// on its own queue.
    func persistHubGuard() {
        guard let hubGuard, hubGuardLoaded else { return }
        let state = hubGuardSnapshot()
        guard state != savedHubGuard else { return }
        savedHubGuard = state
        hubGuard.save(state)
    }
}
