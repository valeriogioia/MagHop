// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// The settings the user chooses: the servers to connect to and the name to announce.
public struct AppSettings: Codable, Equatable, Sendable {
    /// Port used until the user chooses one. There is no default host: the app ships without a
    /// built-in server, so the host stays empty until the user enters one.
    public static let defaultPort: UInt16 = 4242

    /// The servers to connect to; empty for somebody who uses a radio alone (`ServerList.none`).
    public var servers: ServerList {
        didSet { serverOrder.reconcile(with: servers) }
    }
    /// The order in which this device shows the servers, apart from the order of `servers`,
    /// which the engine uses. It follows every change to `servers`.
    public internal(set) var serverOrder = ServerDisplayOrder()
    /// The display name announced to other peers. Empty until the user chooses one.
    public var displayName: String
    /// Whether the user wants the app to stay connected. Turned off by "Disconnect".
    public var connectionEnabled: Bool
    /// Whether the local network explanation was shown before a first local connection; it is
    /// not shown again, since iOS asks for the permission only once.
    public var localNetworkRationaleShown: Bool
    /// Settings → Privacy → Send delivery receipts. On by default and reciprocal: when off, the
    /// app neither sends delivery receipts nor asks for them on new messages.
    public var sendsDeliveryReceipts = true
    /// Settings → Privacy → Remove metadata. Off by default: photos and videos sent in
    /// chats keep the date, location and camera details of their source. It was a setting for
    /// photos only until 0.3.0, and is still saved under that name, so that the choice stays.
    public var removesMediaMetadata = false

    /// The node the engine connects to: the address of the primary server (the first enabled
    /// one, see `ServerList.primary`). Setting it changes that server's address.
    ///
    /// The engine connects to this one server until it connects to every enabled server.
    public var endpoint: NodeEndpoint {
        get { servers.primary.endpoint }
        set { servers.setPrimaryEndpoint(newValue) }
    }

    /// A friendly name for the node, shown in the connection status: the primary server's
    /// name. Setting it renames that server.
    public var nodeName: String {
        get { servers.primary.name }
        set { servers.setPrimaryName(newValue) }
    }

    /// Creates settings with one server, with the defaults for every value not given: an empty
    /// host, the default port, and no node name.
    public init(
        endpoint: NodeEndpoint = NodeEndpoint(host: "", port: AppSettings.defaultPort),
        nodeName: String = "",
        displayName: String = "",
        connectionEnabled: Bool = true,
        localNetworkRationaleShown: Bool = false
    ) {
        self.init(
            servers: .migrating(endpoint: endpoint, name: nodeName),
            displayName: displayName,
            connectionEnabled: connectionEnabled,
            localNetworkRationaleShown: localNetworkRationaleShown
        )
    }

    /// Creates settings with a list of servers.
    public init(
        servers: ServerList,
        displayName: String = "",
        connectionEnabled: Bool = true,
        localNetworkRationaleShown: Bool = false
    ) {
        self.servers = servers
        self.displayName = displayName
        self.connectionEnabled = connectionEnabled
        self.localNetworkRationaleShown = localNetworkRationaleShown
    }

    /// The keys of the saved settings. `endpoint` and `nodeName` are the single server of
    /// earlier versions, still written so that an earlier version keeps working.
    private enum CodingKeys: String, CodingKey {
        case servers, endpoint, nodeName, displayName, connectionEnabled, localNetworkRationaleShown, sendsDeliveryReceipts, serverOrder
        case removesMediaMetadata = "removesPhotoMetadata"
    }

    /// Decodes saved settings; values missing from files written by earlier versions take
    /// their defaults, so existing users keep their server and name. Settings without a
    /// usable server list are migrated: their single endpoint becomes the first server. A file
    /// with no server at all gets an empty host, which sends the user to the server step. A list that
    /// was saved empty stays empty: that is somebody who uses a radio alone.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AppSettings()
        if let saved = try? container.decodeIfPresent(ServerList.self, forKey: .servers) {
            servers = saved
        } else {
            let endpoint = try container.decodeIfPresent(NodeEndpoint.self, forKey: .endpoint) ?? defaults.endpoint
            let nodeName = try container.decodeIfPresent(String.self, forKey: .nodeName) ?? defaults.nodeName
            servers = .migrating(endpoint: endpoint, name: nodeName)
        }
        displayName = try container.decodeIfPresent(String.self, forKey: .displayName) ?? defaults.displayName
        connectionEnabled = try container.decodeIfPresent(Bool.self, forKey: .connectionEnabled) ?? defaults.connectionEnabled
        localNetworkRationaleShown = try container.decodeIfPresent(Bool.self, forKey: .localNetworkRationaleShown) ?? false
        sendsDeliveryReceipts = try container.decodeIfPresent(Bool.self, forKey: .sendsDeliveryReceipts) ?? true
        removesMediaMetadata = try container.decodeIfPresent(Bool.self, forKey: .removesMediaMetadata) ?? false
        // Display only: an unreadable order must not cost the user the settings.
        serverOrder = (try? container.decodeIfPresent(ServerDisplayOrder.self, forKey: .serverOrder)) ?? ServerDisplayOrder()
        serverOrder.reconcile(with: servers)
    }

    /// Encodes the settings with the server list and, for earlier versions, the primary server. For an
    /// empty list its host is empty: an earlier version then keeps the name and asks for a server.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(servers, forKey: .servers)
        try container.encode(endpoint, forKey: .endpoint)
        try container.encode(nodeName, forKey: .nodeName)
        try container.encode(displayName, forKey: .displayName)
        try container.encode(connectionEnabled, forKey: .connectionEnabled)
        try container.encode(localNetworkRationaleShown, forKey: .localNetworkRationaleShown)
        try container.encode(sendsDeliveryReceipts, forKey: .sendsDeliveryReceipts)
        try container.encode(removesMediaMetadata, forKey: .removesMediaMetadata)
        try container.encode(serverOrder, forKey: .serverOrder)
    }

    /// Whether the settings are enough to start the engine: a valid endpoint and a display name.
    public var isComplete: Bool {
        !servers.isEmpty && SettingsForm(settings: self).isValid
    }

    /// Whether a TCP server is saved, connected or not: neither an empty list, nor the one without an
    /// address that the first setup starts with. A Wi-Fi bridge to a radio is none.
    var hasSavedServer: Bool {
        SettingsForm(settings: self).hostError == nil
    }

    /// Whether the display name is one that can be announced.
    public var hasName: Bool {
        SettingsForm(settings: self).displayNameError == nil
    }

    /// The node name to show: the chosen name, or the host when the name is empty.
    public var nodeLabel: String {
        let name = nodeName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? endpoint.host : name
    }
}

/// The settings as the user types them, with validation.
///
/// The port is kept as text so that partial input can be edited and validated.
public struct SettingsForm: Equatable, Sendable {
    /// Largest display name, in UTF-8 bytes.
    public static let maximumDisplayNameLength = 64

    /// The display name being edited.
    public var displayName: String
    /// The node name being edited.
    public var nodeName: String
    /// The host being edited.
    public var host: String
    /// The port being edited, as text.
    public var port: String
    /// A new server list to save with the form, set by the server list screens; nil keeps
    /// the saved list. The node name, host, and port then apply to its primary server.
    public var servers: ServerList?
    /// Whether no server is saved by choice, so that an empty address is no mistake.
    private let isWithoutServer: Bool

    /// Creates a form filled with saved settings.
    public init(settings: AppSettings) {
        self.displayName = settings.displayName
        self.nodeName = settings.nodeName
        self.host = settings.endpoint.host
        self.port = String(settings.endpoint.port)
        self.servers = nil
        isWithoutServer = settings.servers.isEmpty
    }

    /// The display name without surrounding whitespace.
    public var trimmedDisplayName: String {
        displayName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The host without surrounding whitespace.
    public var trimmedHost: String {
        host.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The port as a number, or nil when the text is not a port from 1 to 65535.
    public var portNumber: UInt16? {
        let text = port.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }) else { return nil }
        guard let value = UInt16(text), value > 0 else { return nil }
        return value
    }

    /// Message to show next to the display name field, or nil when the name is usable.
    public var displayNameError: String? {
        let name = trimmedDisplayName
        if name.isEmpty {
            return "Enter the name other people will see."
        }
        if name.utf8.count > Self.maximumDisplayNameLength {
            return "The name is too long."
        }
        return nil
    }

    /// Message to show next to the host field, or nil when the host is usable.
    public var hostError: String? {
        let host = trimmedHost
        if host.isEmpty {
            return "Enter a host name or IP address."
        }
        if host.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.contains($0) }) {
            return "A host can't contain spaces."
        }
        if host.utf8.count > 253 {
            return "The host name is too long."
        }
        return nil
    }

    /// Message to show next to the port field, or nil when the port is usable.
    public var portError: String? {
        portNumber == nil ? "Enter a port from 1 to 65535." : nil
    }

    /// The node name without surrounding whitespace.
    public var trimmedNodeName: String {
        nodeName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Message to show next to the optional server name field, or nil when the name is usable
    /// (the same limit as the server form, `ServerDraft.maximumNameLength`).
    public var nodeNameError: String? {
        trimmedNodeName.count > ServerDraft.maximumNameLength ? "The name is too long." : nil
    }

    /// Whether every field is valid. Without a saved server, by choice, the address may stay empty.
    public var isValid: Bool {
        guard displayNameError == nil else { return false }
        if isWithoutServer, trimmedHost.isEmpty { return true }
        return hostError == nil && portError == nil && nodeNameError == nil
    }

    /// The settings these fields describe, keeping the other values of `base`; nil when not valid.
    public func settings(basedOn base: AppSettings) -> AppSettings? {
        guard isValid, let portNumber else { return nil }
        var settings = base
        if let servers {
            settings.servers = servers
        }
        settings.displayName = trimmedDisplayName
        settings.endpoint = NodeEndpoint(host: trimmedHost, port: portNumber)
        settings.nodeName = trimmedNodeName
        return settings
    }
}

extension NodeEndpoint {
    /// Whether a host is reached on the local network, which iOS guards with the local network
    /// permission: a private IPv4 address (10/8, 172.16/12, 192.168/16), a link-local address
    /// (169.254/16, fe80::/10), a unique local IPv6 address (fc00::/7), or a `.local` name.
    /// Brackets around an IPv6 address and a trailing dot are ignored.
    public static func isLocalNetworkHost(_ host: String) -> Bool {
        var value = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.hasPrefix("["), value.hasSuffix("]") {
            value = String(value.dropFirst().dropLast())
        }
        if value.hasSuffix(".") {
            value = String(value.dropLast())
        }
        guard !value.isEmpty else { return false }
        if value.hasSuffix(".local") {
            return true
        }
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        if parts.count == 4 {
            let octets = parts.compactMap { part -> Int? in
                guard !part.isEmpty, part.count <= 3, part.allSatisfy(\.isASCII), part.allSatisfy(\.isNumber) else { return nil }
                return Int(part).flatMap { $0 <= 255 ? $0 : nil }
            }
            guard octets.count == 4 else { return false }
            switch (octets[0], octets[1]) {
            case (10, _), (192, 168), (169, 254): return true
            case (172, 16...31): return true
            default: return false
            }
        }
        guard value.contains(":") else { return false }
        let first = value.split(separator: ":", omittingEmptySubsequences: false).first.map(String.init) ?? ""
        guard let group = UInt16(first.isEmpty ? "0" : first, radix: 16) else { return false }
        return (group & 0xFE00) == 0xFC00 || (group & 0xFFC0) == 0xFE80
    }

    /// Whether this endpoint's host is on the local network (see `isLocalNetworkHost(_:)`).
    public var isLocalNetwork: Bool {
        Self.isLocalNetworkHost(host)
    }
}

extension SettingsForm {
    /// Whether the host is on the local network (see `NodeEndpoint.isLocalNetworkHost(_:)`).
    public var isLocalNetworkHost: Bool {
        NodeEndpoint.isLocalNetworkHost(trimmedHost)
    }

    /// Whether the address and port are valid, whatever the display name.
    public var isEndpointValid: Bool {
        hostError == nil && portError == nil
    }

    /// Whether the server step can connect: a valid address and port, and a server name
    /// within its limit (empty shows the host).
    public var isServerStepValid: Bool {
        isEndpointValid && nodeNameError == nil
    }

    /// Clears the node name so the host is shown, since a server typed at setup has no name.
    public mutating func updateNodeNameFromEndpoint() {
        nodeName = ""
    }
}
