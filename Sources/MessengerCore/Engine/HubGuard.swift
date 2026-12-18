// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// Whether a server is a public hub or a host on the user's own network.
///
/// A public hub runs a Python `BackboneInterface`, which blocks the user's public IP address for
/// 12 hours after more than 5 sessions shorter than 20 s from it. The phone shares that address
/// with every other device at home, so the engine is stricter with public hubs: a lower limit of
/// short sessions (`EngineConfiguration.shortSessionLimitPublic`) and a delay before connecting
/// that protects what is left of the hub's budget (`PublicHubDelay`). A host on the local network is not shared that
/// way and keeps the usual limit.
public enum HubScope: String, Codable, Sendable, Equatable {
    /// A private, LAN, loopback, link-local or carrier-grade NAT address (or a name that resolves
    /// only to such addresses).
    case local
    /// Anything else, including a name that cannot be resolved.
    case `public`

    /// The scope of an IP address in text form, or nil when `text` is not an IP address.
    ///
    /// Local: IPv4 10/8, 172.16/12, 192.168/16, 127/8, 169.254/16, 100.64/10 (CGNAT), 0/8;
    /// IPv6 ::1, ::, fe80::/10, fc00::/7, and IPv4-mapped addresses by their IPv4 part.
    public static func ofAddress(_ text: String) -> HubScope? {
        let bare = text.split(separator: "%", maxSplits: 1).first.map(String.init) ?? text
        var v4 = in_addr()
        if inet_pton(AF_INET, bare, &v4) == 1 {
            let value = UInt32(bigEndian: v4.s_addr)
            return isLocalIPv4(value) ? .local : .public
        }
        var v6 = in6_addr()
        if inet_pton(AF_INET6, bare, &v6) == 1 {
            let bytes = withUnsafeBytes(of: &v6) { Array($0) }
            return isLocalIPv6(bytes) ? .local : .public
        }
        return nil
    }

    /// Whether an IPv4 address, in host byte order, is local.
    static func isLocalIPv4(_ value: UInt32) -> Bool {
        let a = value >> 24
        let b = (value >> 16) & 0xFF
        switch a {
        case 0, 10, 127: return true
        case 100: return b & 0xC0 == 64
        case 169: return b == 254
        case 172: return b & 0xF0 == 16
        case 192: return b == 168
        default: return false
        }
    }

    /// Whether a 16-byte IPv6 address is local.
    static func isLocalIPv6(_ bytes: [UInt8]) -> Bool {
        guard bytes.count == 16 else { return false }
        if bytes[0..<15].allSatisfy({ $0 == 0 }) {
            return bytes[15] <= 1
        }
        if bytes[0..<10].allSatisfy({ $0 == 0 }) && bytes[10] == 0xFF && bytes[11] == 0xFF {
            let value = UInt32(bytes[12]) << 24 | UInt32(bytes[13]) << 16 | UInt32(bytes[14]) << 8 | UInt32(bytes[15])
            return isLocalIPv4(value)
        }
        if bytes[0] == 0xFE && bytes[1] & 0xC0 == 0x80 { return true }
        return bytes[0] & 0xFE == 0xFC
    }

    /// The scope of a set of resolved addresses: local only when there is at least one and every
    /// one is local.
    public static func ofResolved(_ addresses: [String]) -> HubScope {
        guard !addresses.isEmpty else { return .public }
        return addresses.allSatisfy { ofAddress($0) == .local } ? .local : .public
    }

    /// The addresses a host name resolves to (`getaddrinfo`), run off the caller's thread so that
    /// a slow lookup never blocks the engine or the network queue. Empty when it fails.
    public static func resolve(_ host: String) async -> [String] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: resolveNow(host))
            }
        }
    }

    /// `resolve(_:)`, on the current thread.
    static func resolveNow(_ host: String) -> [String] {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        var result: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &result) == 0, let first = result else { return [] }
        defer { freeaddrinfo(first) }
        var addresses: [String] = []
        var cursor: UnsafeMutablePointer<addrinfo>? = first
        while let entry = cursor, addresses.count < 16 {
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if let address = entry.pointee.ai_addr,
               getnameinfo(address, entry.pointee.ai_addrlen, &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 {
                let text = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
                addresses.append(text.lowercased())
            }
            cursor = entry.pointee.ai_next
        }
        return addresses
    }
}

/// How the engine treats servers when it tells public hubs from local hosts.
public enum HubScopePolicy: String, Sendable, Equatable {
    /// By the address of each server (`HubScope.ofAddress`), resolving names.
    case automatic
    /// Every server counts as a public hub: for tests and for benches against a local node.
    case allPublic
}

/// When the engine may open sockets to public hubs.
///
/// A socket the system closes by ending the app is a short session the engine cannot avoid: a
/// reinstall, a swipe in the app switcher, or a kill of the suspended app all cut it at once.
/// Right after a launch or a return to the foreground such a cut is most likely (a user who
/// opens the app for a second, a developer who reinstalls it), so public hubs may wait before
/// the first socket, by how much of the hub's budget is left and how often the user only
/// glances at the app (`PublicHubDelay`); local hosts connect at once. In the background no socket to a public hub opens unless the background task can keep
/// the app awake until the socket has lived `EngineConfiguration.minimumSessionDuration`.
public enum PublicHubAccess: Sendable, Equatable {
    /// Foreground: public hubs connect once their delay (`PublicHubDelay`), counted from the
    /// start of this access, has passed. Each change to it starts a new foreground visit.
    case afterDelay
    /// Background work that keeps the app awake until the date: a public hub connects only when
    /// a socket opened now reaches `minimumSessionDuration` by then.
    case heldUntil(Date)
    /// Background without such a task, or the app left the foreground before the delay ended:
    /// no socket to a public hub opens.
    case closed
}

/// The engine's record of what a Python backbone remembers about the user's address, kept
/// across launches and reinstalls (see `HubGuardPersisting`).
///
/// It holds the sockets open right now (so that a session cut by the end of the process is
/// counted at the next launch), the short sessions per host and per address, the hosts blocked
/// by a hub, the first sign of a block, and the address each host resolved to. The coding keys
/// are short: the record is mirrored to the keychain, where it should stay small.
public struct HubGuardState: Codable, Equatable, Sendable {
    /// A socket that was open when the state was saved.
    public struct OpenSession: Codable, Equatable, Sendable {
        /// The server's host, by `EnginePacing.hostKey(for:)`.
        public var host: String
        /// The server's IP address, when the connection reported it.
        public var address: String?
        /// When the connection became ready.
        public var openedAt: Date
        /// The latest time the socket was seen open, refreshed every
        /// `EngineConfiguration.sessionHeartbeatInterval` seconds.
        public var lastAlive: Date
        /// The process that owns the socket (`HubGuardState.currentLaunch`): records of another
        /// process are leftovers of a process that ended.
        public var launch: String

        /// Creates a record.
        public init(host: String, address: String?, openedAt: Date, lastAlive: Date, launch: String) {
            self.host = host
            self.address = address
            self.openedAt = openedAt
            self.lastAlive = lastAlive
            self.launch = launch
        }

        private enum CodingKeys: String, CodingKey {
            case host = "h", address = "a", openedAt = "o", lastAlive = "l", launch = "p"
        }
    }

    /// Sockets open when the state was saved.
    public var sessions: [OpenSession]
    /// Short sessions per host and per address (see `EnginePacing.shortSessions`).
    public var shortSessions: [String: EnginePacing.ShortSessions]
    /// Hosts and addresses blocked by a hub, with the time the block ends.
    public var blocks: [String: Date]
    /// Hosts and addresses whose latest session ended like a blocked one, with the time of the
    /// first such session in a row.
    public var suspects: [String: Date]
    /// The address each host last resolved to (see `EnginePacing.hostAddresses`).
    public var hostAddresses: [String: String]
    /// How long the latest stays in the foreground lasted, in seconds, oldest first (see
    /// `PublicHubDelay.glanceFactor`).
    public var visits: [TimeInterval]
    /// When the stay in the foreground that was running when the state was saved began; a
    /// process that ends during a stay leaves it here, and the next start counts it as quick.
    public var visitStart: Date?

    /// Creates a state.
    public init(
        sessions: [OpenSession] = [],
        shortSessions: [String: EnginePacing.ShortSessions] = [:],
        blocks: [String: Date] = [:],
        suspects: [String: Date] = [:],
        hostAddresses: [String: String] = [:],
        visits: [TimeInterval] = [],
        visitStart: Date? = nil
    ) {
        self.sessions = sessions
        self.shortSessions = shortSessions
        self.blocks = blocks
        self.suspects = suspects
        self.hostAddresses = hostAddresses
        self.visits = visits
        self.visitStart = visitStart
    }

    private enum CodingKeys: String, CodingKey {
        case sessions = "s", shortSessions = "c", blocks = "b", suspects = "q", hostAddresses = "r"
        case visits = "v", visitStart = "w"
    }

    /// Decodes a state; a missing collection is empty.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sessions = try container.decodeIfPresent([OpenSession].self, forKey: .sessions) ?? []
        shortSessions = try container.decodeIfPresent([String: EnginePacing.ShortSessions].self, forKey: .shortSessions) ?? [:]
        blocks = try container.decodeIfPresent([String: Date].self, forKey: .blocks) ?? [:]
        suspects = try container.decodeIfPresent([String: Date].self, forKey: .suspects) ?? [:]
        hostAddresses = try container.decodeIfPresent([String: String].self, forKey: .hostAddresses) ?? [:]
        visits = try container.decodeIfPresent([TimeInterval].self, forKey: .visits) ?? []
        visitStart = try container.decodeIfPresent(Date.self, forKey: .visitStart)
    }

    /// The id of this process in `OpenSession.launch`.
    public static let currentLaunch = UUID().uuidString

    /// Whether nothing is recorded.
    public var isEmpty: Bool {
        sessions.isEmpty && shortSessions.isEmpty && blocks.isEmpty && suspects.isEmpty && hostAddresses.isEmpty
            && visits.isEmpty && visitStart == nil
    }

    /// This state combined with `other`: every open session of both (once), and per key the
    /// newer short-session record, the later block, the earlier suspect, and our own address
    /// unless only `other` knows one. Used to join the file and its keychain mirror.
    public func merged(with other: HubGuardState) -> HubGuardState {
        var result = self
        for session in other.sessions where !result.sessions.contains(where: {
            $0.host == session.host && $0.openedAt == session.openedAt && $0.launch == session.launch
        }) {
            result.sessions.append(session)
        }
        for (key, record) in other.shortSessions {
            if let known = result.shortSessions[key], known.last >= record.last { continue }
            result.shortSessions[key] = record
        }
        for (key, until) in other.blocks where until > (result.blocks[key] ?? .distantPast) {
            result.blocks[key] = until
        }
        for (key, first) in other.suspects where first < (result.suspects[key] ?? .distantFuture) {
            result.suspects[key] = first
        }
        for (host, address) in other.hostAddresses where result.hostAddresses[host] == nil {
            result.hostAddresses[host] = address
        }
        if other.visits.count > result.visits.count {
            result.visits = other.visits
        }
        result.visitStart = result.visitStart ?? other.visitStart
        return result
    }

    /// Most open sessions kept.
    static let maximumSessions = 16
    /// Most keys kept in each collection.
    static let maximumKeys = 32
}

/// How long the engine waits before it opens a socket to a public hub in the foreground.
///
/// A socket the user's departure cuts short (the app is swiped away or ended by the system
/// right after it opened) costs one of the few short sessions a Python backbone tolerates from
/// the user's address (`EngineConfiguration.hubTolerance`). The delay protects that budget,
/// and grows with the short sessions already recorded for the hub:
///
///     delay = min(maximum, max(spacing, budgetDelay × glanceFactor))
///
/// - `spacing`: what is left of `publicHubSessionSpacing` since the last session to the hub
///   started; no two sessions to one hub start closer than that.
/// - `budgetDelay`: by the budget left, `hubTolerance − hubSafetyMargin − recorded short
///   sessions` (within `shortSessionMemory`): two or more left, none; one left,
///   `publicHubBudgetDelay`; none left, the hub is paused (`shortSessionLimitPublic`), or else
///   waits the maximum.
/// - `glanceFactor`: the share of the latest foreground stays shorter than
///   `quickVisitDuration`; 1 until `visitHistoryMinimum` stays are known. A user who stays in
///   the app makes hubs connect at once even with little budget left.
public enum PublicHubDelay {
    /// The wait that keeps sessions to one hub `publicHubSessionSpacing` apart.
    ///
    /// - Parameters:
    ///   - sinceLastStart: Seconds since the last session to the hub started; nil when none is
    ///     known.
    ///   - configuration: The engine's settings.
    /// - Returns: The seconds left to wait, at least zero.
    public static func spacing(sinceLastStart: TimeInterval?, configuration: EngineConfiguration) -> TimeInterval {
        guard let sinceLastStart, sinceLastStart.isFinite else { return 0 }
        return max(0, max(0, configuration.publicHubSessionSpacing) - max(0, sinceLastStart))
    }

    /// The short sessions of a hub's budget left to this engine.
    ///
    /// - Parameters:
    ///   - recorded: The short sessions recorded for the hub within `shortSessionMemory`.
    ///   - configuration: The engine's settings.
    public static func remainingBudget(recorded: Int, configuration: EngineConfiguration) -> Int {
        configuration.hubTolerance - configuration.hubSafetyMargin - max(0, recorded)
    }

    /// The wait by the budget left: none with two or more, `publicHubBudgetDelay` with one, the
    /// maximum with none (such a hub is normally paused before it gets here).
    ///
    /// - Parameters:
    ///   - remaining: The budget left (`remainingBudget(recorded:configuration:)`).
    ///   - configuration: The engine's settings.
    public static func budgetDelay(remaining: Int, configuration: EngineConfiguration) -> TimeInterval {
        if remaining >= 2 { return 0 }
        if remaining == 1 { return max(0, configuration.publicHubBudgetDelay) }
        return max(0, configuration.publicHubMaximumDelay)
    }

    /// The share of `visits` shorter than `quickVisitDuration`, over the latest
    /// `visitHistoryLength`; 1 while fewer than `visitHistoryMinimum` are known.
    ///
    /// - Parameters:
    ///   - visits: How long the latest foreground stays lasted, oldest first.
    ///   - configuration: The engine's settings.
    public static func glanceFactor(visits: [TimeInterval], configuration: EngineConfiguration) -> Double {
        let recent = visits.suffix(max(1, configuration.visitHistoryLength))
        guard recent.count >= max(1, configuration.visitHistoryMinimum) else { return 1 }
        let quick = recent.filter { !($0 >= configuration.quickVisitDuration) }.count
        return Double(quick) / Double(recent.count)
    }

    /// The whole delay: the larger of the spacing and the budget delay scaled by the glance
    /// factor, never above `publicHubMaximumDelay`.
    ///
    /// - Parameters:
    ///   - spacing: The spacing wait (`spacing(sinceLastStart:configuration:)`).
    ///   - budgetDelay: The budget wait (`budgetDelay(remaining:configuration:)`).
    ///   - glanceFactor: The share of quick visits (`glanceFactor(visits:configuration:)`).
    ///   - configuration: The engine's settings.
    public static func delay(spacing: TimeInterval, budgetDelay: TimeInterval, glanceFactor: Double, configuration: EngineConfiguration) -> TimeInterval {
        let factor = glanceFactor.isFinite ? min(1, max(0, glanceFactor)) : 1
        return min(max(0, configuration.publicHubMaximumDelay), max(0, spacing, budgetDelay * factor))
    }
}

/// Where the engine keeps its `HubGuardState`, written without ever blocking the engine or the
/// network queue.
///
/// Unlike `EnginePacing`, which the app saves with the identity's data, this state is about the
/// network the device is on, and must outlive the process at any moment (a kill right after a
/// connect is exactly what it records), an app reinstall, and a new identity.
public protocol HubGuardPersisting: AnyObject, Sendable {
    /// The saved state, or nil when nothing was saved or it cannot be read.
    func load() -> HubGuardState?
    /// Keeps `state`. Returns at once: the write happens soon after, on another queue, and a
    /// burst of saves results in one write.
    func save(_ state: HubGuardState)
}

/// `HubGuardPersisting` in a file, mirrored to the keychain.
///
/// The file lives in the app's data folder, which survives app updates and reinstalls over an
/// existing installation but not a deletion of the app. The keychain mirror
/// (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, see `SystemKeychain`) survives a
/// deletion too, so the count of short sessions and the blocks are still known after the app is
/// deleted and installed again. `load()` joins both.
///
/// Writes are coalesced on a private serial queue: the first save after a quiet period is
/// written at once (a connect followed by a kill a second later must be on disk), later ones at
/// most every `minimumWriteInterval` seconds, always with the latest state.
public final class HubGuardStore: HubGuardPersisting, @unchecked Sendable {
    /// The keychain account of the mirror.
    public static let keychainAccount = "hub-guard"

    private let file: URL
    private let keychain: (any SecretStore)?
    private let account: String
    private let minimumWriteInterval: TimeInterval
    private let queue = DispatchQueue(label: "MessengerCore.HubGuardStore", qos: .utility)
    private let lock = NSLock()
    // Guarded by `lock`.
    private var pending: HubGuardState?
    private var writeScheduled = false
    // Confined to `queue`.
    private var lastWrite: DispatchTime?
    private var lastFileData: Data?
    private var lastMirrorData: Data?

    /// Creates a store that writes `file` and, when given, mirrors it to `keychain` under
    /// `account`.
    public init(file: URL, keychain: (any SecretStore)? = nil, account: String = HubGuardStore.keychainAccount, minimumWriteInterval: TimeInterval = 1) {
        self.file = file
        self.keychain = keychain
        self.account = account
        self.minimumWriteInterval = max(0, minimumWriteInterval)
    }

    /// The state of the file joined with the keychain mirror; nil when neither holds one.
    public func load() -> HubGuardState? {
        let decoder = JSONDecoder()
        let fromFile = (try? Data(contentsOf: file)).flatMap { try? decoder.decode(HubGuardState.self, from: $0) }
        let fromMirror = (try? keychain?.readSecret(account: account)).flatMap { $0 }
            .flatMap { try? decoder.decode(HubGuardState.self, from: $0) }
        switch (fromFile, fromMirror) {
        case let (file?, mirror?): return file.merged(with: mirror)
        case let (file?, nil): return file
        case let (nil, mirror?): return mirror
        case (nil, nil): return nil
        }
    }

    /// Keeps `state`; see the type description for when it is written.
    public func save(_ state: HubGuardState) {
        lock.lock()
        pending = state
        let schedule = !writeScheduled
        writeScheduled = true
        lock.unlock()
        guard schedule else { return }
        queue.async {
            let now = DispatchTime.now()
            if let lastWrite = self.lastWrite, lastWrite + self.minimumWriteInterval > now {
                self.queue.asyncAfter(deadline: lastWrite + self.minimumWriteInterval) { self.writePending() }
            } else {
                self.writePending()
            }
        }
    }

    /// Waits until every save so far is written; for tests and for the end of a process.
    public func flush() {
        queue.sync {}
        lock.lock()
        let waiting = writeScheduled
        lock.unlock()
        if waiting {
            queue.sync { writePending() }
        }
    }

    /// Writes the latest state. Runs on the queue.
    private func writePending() {
        lock.lock()
        let state = pending
        pending = nil
        writeScheduled = false
        lock.unlock()
        guard let state else { return }
        lastWrite = .now()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(state) else { return }
        if data != lastFileData {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            if (try? data.write(to: file, options: .atomic)) != nil {
                lastFileData = data
            }
        }
        if let keychain, data != lastMirrorData {
            let written: Void?
            if state.isEmpty {
                written = try? keychain.deleteSecret(account: account)
            } else {
                written = try? keychain.writeSecret(data, account: account)
            }
            if written != nil {
                lastMirrorData = data
            }
        }
    }
}
