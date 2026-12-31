// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// One Reticulum server the app connects to over TCP.
public struct ServerEntry: Codable, Equatable, Hashable, Identifiable, Sendable {
    /// Stable identity of the server, kept when its address changes.
    public var id: UUID
    /// A friendly name, or empty to show the host.
    public var name: String
    /// Host name or IP address.
    public var host: String
    /// TCP port.
    public var port: UInt16
    /// Whether the user wants this server connected. Turned off by the server's Disconnect.
    public var isEnabled: Bool

    /// Creates a server.
    public init(id: UUID = UUID(), name: String = "", host: String, port: UInt16 = AppSettings.defaultPort, isEnabled: Bool = true) {
        self.id = id
        self.name = name
        self.host = host
        self.port = port
        self.isEnabled = isEnabled
    }

    /// The keys of a saved server.
    private enum CodingKeys: String, CodingKey {
        case id, name, host, port, isEnabled
    }

    /// Decodes a saved server; a missing id, name, or switch takes its default.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        host = try container.decode(String.self, forKey: .host)
        port = try container.decodeIfPresent(UInt16.self, forKey: .port) ?? AppSettings.defaultPort
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
    }

    /// Where the server is reached.
    public var endpoint: NodeEndpoint {
        get { NodeEndpoint(host: host, port: port) }
        set {
            host = newValue.host
            port = newValue.port
        }
    }

    /// The name to show: the chosen name, or the host when the name is empty.
    public var label: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? host : trimmed
    }

    /// The address as one line, for example `192.0.2.10:4242` or `[fd00::1]:4242`.
    public var address: String {
        ServerList.address(host: host, port: port)
    }

    /// Whether the host is on the local network, so iOS asks for the local network permission.
    public var isLocalNetwork: Bool {
        NodeEndpoint.isLocalNetworkHost(host)
    }

    /// The key that two servers with the same address share: the host in lower case without
    /// brackets or a trailing dot, and the port.
    public var addressKey: String {
        ServerList.addressKey(host: host, port: port)
    }
}

/// Why a change to the server list was refused.
public enum ServerListError: Error, Equatable, Sendable {
    /// Another server has the same host and port.
    case duplicate
    /// The last server cannot be removed; it can only be disconnected.
    case lastServer
    /// No server has this id.
    case notFound
    /// The host or the port is not usable.
    case invalid

    /// A plain sentence for the user.
    public var message: String {
        switch self {
        case .duplicate: return "This server is already in your list."
        case .lastServer: return "You need at least one server. You can disconnect it instead."
        case .notFound: return "This server is no longer in your list."
        case .invalid: return "Check the address and port."
        }
    }
}

/// The servers the app connects to, with no two at the same address.
///
/// The list is empty only for somebody who uses a radio alone (`ServerList.none`). Before the first
/// choice it has one entry with an empty host, which opens the setup.
///
/// Every enabled server is meant to be connected at the same time, like parallel Reticulum
/// interfaces. Until the engine connects to several, it uses `primary`: the first enabled
/// server, or the first server when none is enabled.
public struct ServerList: Codable, Equatable, Sendable {
    /// The servers, in the order the user added them.
    public private(set) var servers: [ServerEntry]

    /// No server, by choice.
    public static let none = ServerList()
    /// Stands for the first server in an empty list: it has no address, and its id is in no list.
    private static let placeholder = ServerEntry(
        id: UUID(uuidString: "4D487230-5244-4F01-8000-000000000002")!, name: "", host: "", port: AppSettings.defaultPort
    )

    /// Creates the empty list.
    private init() {
        servers = []
    }

    /// Creates a list with one server.
    public init(_ server: ServerEntry) {
        servers = [server]
    }

    /// Creates a list from saved servers, dropping those without a host or a port and later
    /// copies of an address. Returns nil when no server is left.
    public init?(servers candidates: [ServerEntry]) {
        var seenAddresses: Set<String> = []
        var seenIDs: Set<UUID> = []
        var kept: [ServerEntry] = []
        for var server in candidates {
            server.host = server.host.trimmingCharacters(in: .whitespacesAndNewlines)
            server.name = server.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !server.host.isEmpty, server.port > 0, seenAddresses.insert(server.addressKey).inserted else { continue }
            if !seenIDs.insert(server.id).inserted {
                server.id = UUID()
                seenIDs.insert(server.id)
            }
            kept.append(server)
        }
        guard !kept.isEmpty else { return nil }
        servers = kept
    }

    /// The list of an existing user, whose settings held a single endpoint: that endpoint
    /// becomes the first server, with the node name as its name.
    public static func migrating(endpoint: NodeEndpoint, name: String) -> ServerList {
        ServerList(ServerEntry(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            host: endpoint.host.trimmingCharacters(in: .whitespacesAndNewlines),
            port: endpoint.port
        ))
    }

    /// Decodes a saved list. A list that was saved empty stays empty; one that holds entries and no
    /// usable server fails, so that the caller can fall back to the single endpoint.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let saved = try container.decode([ServerEntry].self)
        guard let list = saved.isEmpty ? Self.none : ServerList(servers: saved) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "No usable server")
        }
        self = list
    }

    /// Encodes the list as an array of servers.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(servers)
    }

    // MARK: - Reading

    /// Number of servers.
    public var count: Int {
        servers.count
    }

    /// The server the engine uses while it connects to one server only: the first enabled
    /// server, or the first server when none is enabled. An entry without an address in an empty list.
    public var primary: ServerEntry {
        servers.first(where: \.isEnabled) ?? servers.first ?? Self.placeholder
    }

    /// Whether no server is saved, by choice.
    public var isEmpty: Bool {
        servers.isEmpty
    }

    /// The servers the user wants connected.
    public var enabledServers: [ServerEntry] {
        servers.filter(\.isEnabled)
    }

    /// Whether at least one server is enabled.
    public var hasEnabledServer: Bool {
        servers.contains(where: \.isEnabled)
    }

    /// The server with this id, if any.
    public func server(_ id: UUID) -> ServerEntry? {
        servers.first { $0.id == id }
    }

    /// Whether a server other than `excluded` has this address.
    public func contains(host: String, port: UInt16, excluding excluded: UUID? = nil) -> Bool {
        let key = Self.addressKey(host: host, port: port)
        return servers.contains { $0.id != excluded && $0.addressKey == key }
    }

    /// Whether a server can be removed: every server but the last one can. With a saved radio the last
    /// one can go too (`ServersModel.canRemoveServers`).
    public var canRemove: Bool {
        servers.count > 1
    }

    // MARK: - Changing

    /// Adds a server at the end.
    public mutating func add(_ server: ServerEntry) throws(ServerListError) {
        let server = try Self.checked(server)
        guard !contains(host: server.host, port: server.port) else { throw .duplicate }
        servers.append(server)
    }

    /// Replaces the server with the same id.
    public mutating func update(_ server: ServerEntry) throws(ServerListError) {
        guard let index = servers.firstIndex(where: { $0.id == server.id }) else { throw .notFound }
        let server = try Self.checked(server)
        guard !contains(host: server.host, port: server.port, excluding: server.id) else { throw .duplicate }
        servers[index] = server
    }

    /// Removes a server.
    ///
    /// - Parameter mayBecomeEmpty: Whether the last one may go, because a radio is saved.
    public mutating func remove(_ id: UUID, mayBecomeEmpty: Bool = false) throws(ServerListError) {
        guard let index = servers.firstIndex(where: { $0.id == id }) else { throw .notFound }
        guard mayBecomeEmpty || canRemove else { throw .lastServer }
        servers.remove(at: index)
    }

    /// Turns a server on or off.
    public mutating func setEnabled(_ enabled: Bool, for id: UUID) throws(ServerListError) {
        guard let index = servers.firstIndex(where: { $0.id == id }) else { throw .notFound }
        servers[index].isEnabled = enabled
    }

    /// Changes the address of `primary`, for the single-server settings: another server with
    /// the new address is merged into it (removed), so the list never holds the address twice. In an
    /// empty list it adds a server, if there is an address.
    public mutating func setPrimaryEndpoint(_ endpoint: NodeEndpoint) {
        let host = endpoint.host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isEmpty else {
            if !host.isEmpty { servers = [ServerEntry(name: "", host: host, port: endpoint.port)] }
            return
        }
        let id = primary.id
        let key = Self.addressKey(host: host, port: endpoint.port)
        servers.removeAll { $0.id != id && $0.addressKey == key }
        guard let index = servers.firstIndex(where: { $0.id == id }) else { return }
        servers[index].host = host
        servers[index].port = endpoint.port
    }

    /// Changes the name of `primary`, for the single-server settings.
    public mutating func setPrimaryName(_ name: String) {
        let id = primary.id
        guard let index = servers.firstIndex(where: { $0.id == id }) else { return }
        servers[index].name = name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Addresses

    /// A server with its host and name trimmed; throws when the host or the port is unusable.
    private static func checked(_ server: ServerEntry) throws(ServerListError) -> ServerEntry {
        var server = server
        server.host = server.host.trimmingCharacters(in: .whitespacesAndNewlines)
        server.name = server.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard server.port > 0, hostSyntaxError(server.host) == nil else { throw .invalid }
        return server
    }

    /// The host as compared for duplicates: trimmed, in lower case, without brackets around
    /// an IPv6 address and without a trailing dot.
    public static func normalizedHost(_ host: String) -> String {
        var value = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.hasPrefix("["), value.hasSuffix("]"), value.count >= 2 {
            value = String(value.dropFirst().dropLast())
        }
        if value.hasSuffix("."), value.count > 1 {
            value = String(value.dropLast())
        }
        return value
    }

    /// The key shared by two addresses that reach the same server.
    public static func addressKey(host: String, port: UInt16) -> String {
        "\(normalizedHost(host))|\(port)"
    }

    /// An address as one line: `host:port`, with brackets around an IPv6 address.
    public static func address(host: String, port: UInt16) -> String {
        let bare = host.trimmingCharacters(in: .whitespacesAndNewlines)
        if bare.contains(":"), !bare.hasPrefix("[") {
            return "[\(bare)]:\(port)"
        }
        return "\(bare):\(port)"
    }

    /// Characters of a host name label besides letters and digits.
    private static let labelPunctuation: Set<Character> = ["-", "_"]

    /// A plain sentence explaining why `host` is not a usable host name or IP address, or nil
    /// when it is usable. The host is trimmed first.
    public static func hostSyntaxError(_ host: String) -> String? {
        let value = host.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty {
            return "Enter a host name or IP address."
        }
        if value.contains("://") {
            return "Enter only the address, without http:// or similar."
        }
        if value.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.contains($0) }) {
            return "A host can't contain spaces."
        }
        if value.contains("/") {
            return "Enter only the address, without a path."
        }
        if !value.allSatisfy(\.isASCII) {
            return "Use only letters, numbers, dots, and dashes."
        }
        // An IPv6 address, with or without brackets.
        var bare = value
        let bracketed = bare.hasPrefix("[") && bare.hasSuffix("]") && bare.count >= 2
        if bracketed {
            bare = String(bare.dropFirst().dropLast())
        }
        let colons = bare.filter { $0 == ":" }.count
        if colons == 1, !bracketed {
            let parts = bare.split(separator: ":", omittingEmptySubsequences: false)
            if parts.count == 2, !parts[1].isEmpty, parts[1].allSatisfy(\.isNumber) {
                return "Put the port in the Port field."
            }
        }
        if colons > 0 || bracketed {
            return isIPv6Address(bare) ? nil : "This IP address isn't valid."
        }
        // A host name or an IPv4 address.
        if bare.hasSuffix(".") {
            bare = String(bare.dropLast())
        }
        if bare.utf8.count > 253 {
            return "The host name is too long."
        }
        let labels = bare.split(separator: ".", omittingEmptySubsequences: false)
        if labels.contains(where: \.isEmpty) {
            return "This address has an empty part between dots."
        }
        if labels.allSatisfy({ $0.allSatisfy(\.isNumber) }) {
            let valid = labels.count == 4 && labels.allSatisfy { label in
                label.count <= 3 && (Int(label).map { $0 <= 255 } ?? false)
            }
            return valid ? nil : "This IP address isn't valid."
        }
        for label in labels {
            if label.count > 63 {
                return "Each part of the host name can have at most 63 characters."
            }
            if !label.allSatisfy({ $0.isLetter || $0.isNumber || labelPunctuation.contains($0) }) {
                return "Use only letters, numbers, dots, and dashes."
            }
            if label.hasPrefix("-") || label.hasSuffix("-") {
                return "A part of the host name can't start or end with a dash."
            }
        }
        return nil
    }

    /// Whether `value` (without brackets) is an IPv6 address: up to eight groups of one to
    /// four hexadecimal digits, at most one `::`, and optionally a dotted IPv4 address at the
    /// end.
    static func isIPv6Address(_ value: String) -> Bool {
        guard value.contains(":"), value.allSatisfy({ $0.isHexDigit || $0 == ":" || $0 == "." }) else { return false }
        let compressed = value.components(separatedBy: "::")
        guard compressed.count <= 2 else { return false }
        var groups: [Substring] = []
        for part in compressed where !part.isEmpty {
            groups.append(contentsOf: part.split(separator: ":", omittingEmptySubsequences: false))
        }
        guard !groups.contains(where: \.isEmpty) else { return false }
        var groupCount = groups.count
        if let last = groups.last, last.contains(".") {
            let octets = last.split(separator: ".", omittingEmptySubsequences: false)
            guard octets.count == 4, octets.allSatisfy({ !$0.isEmpty && $0.count <= 3 && $0.allSatisfy(\.isNumber) && (Int($0) ?? 256) <= 255 }) else {
                return false
            }
            groups.removeLast()
            groupCount += 1
        }
        guard groups.allSatisfy({ $0.count <= 4 && !$0.contains(".") }) else { return false }
        return compressed.count == 2 ? groupCount < 8 : groupCount == 8
    }
}

/// A server as the user types it, with validation. The port is text so that partial input
/// can be edited.
public struct ServerDraft: Equatable, Sendable {
    /// Largest name, in characters.
    public static let maximumNameLength = 64

    /// The name being edited; optional.
    public var name: String
    /// The host being edited.
    public var host: String
    /// The port being edited, as text.
    public var port: String

    /// Creates an empty draft with the default port.
    public init(name: String = "", host: String = "", port: String = String(AppSettings.defaultPort)) {
        self.name = name
        self.host = host
        self.port = port
    }

    /// Creates a draft filled with a saved server, for editing.
    public init(server: ServerEntry) {
        self.init(name: server.name, host: server.host, port: String(server.port))
    }

    /// The host without surrounding whitespace.
    public var trimmedHost: String {
        host.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The name without surrounding whitespace.
    public var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The port as a number, or nil when the text is not a port from 1 to 65535.
    public var portNumber: UInt16? {
        let text = port.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }) else { return nil }
        guard let value = UInt16(text), value > 0 else { return nil }
        return value
    }

    /// Message to show under the host field, or nil when the host is usable.
    public var hostError: String? {
        ServerList.hostSyntaxError(host)
    }

    /// Message to show under the port field, or nil when the port is usable.
    public var portError: String? {
        portNumber == nil ? "Enter a port from 1 to 65535." : nil
    }

    /// Message to show under the name field, or nil when the name is usable.
    public var nameError: String? {
        trimmedName.count > Self.maximumNameLength ? "The name is too long." : nil
    }

    /// Message when another server in `list` (other than `editing`) has the same address.
    public func duplicateError(in list: ServerList, editing: UUID? = nil) -> String? {
        guard hostError == nil, let portNumber else { return nil }
        return list.contains(host: trimmedHost, port: portNumber, excluding: editing) ? ServerListError.duplicate.message : nil
    }

    /// Whether every field is usable, whatever servers are saved.
    public var isValid: Bool {
        hostError == nil && portError == nil && nameError == nil
    }

    /// Whether the draft can be saved into `list`.
    public func isValid(in list: ServerList, editing: UUID? = nil) -> Bool {
        isValid && duplicateError(in: list, editing: editing) == nil
    }

    /// Whether the host is on the local network: the forms then show the same-network hint. The
    /// system decides by itself whether to ask for the local network permission.
    public var isLocalNetworkHost: Bool {
        NodeEndpoint.isLocalNetworkHost(trimmedHost)
    }

    /// The server this draft describes, keeping the id and switch of `base` when editing;
    /// nil when the host or the port is not usable.
    public func server(basedOn base: ServerEntry? = nil) -> ServerEntry? {
        guard hostError == nil, nameError == nil, let portNumber else { return nil }
        return ServerEntry(
            id: base?.id ?? UUID(),
            name: trimmedName,
            host: trimmedHost,
            port: portNumber,
            isEnabled: base?.isEnabled ?? true
        )
    }

    /// The draft's host and port as an endpoint, when both are usable.
    public var endpoint: NodeEndpoint? {
        guard hostError == nil, let portNumber else { return nil }
        return NodeEndpoint(host: trimmedHost, port: portNumber)
    }
}

extension ServerList {
    /// A short summary for the Settings row: the server's name when there is one server,
    /// otherwise how many servers are on, for example `2 of 3 servers on`.
    public var summary: String {
        if isEmpty {
            return "None saved"
        }
        if servers.count == 1 {
            return servers[0].label
        }
        let enabled = enabledServers.count
        return "\(enabled) of \(servers.count) servers on"
    }
}
