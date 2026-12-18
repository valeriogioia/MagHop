// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// The node address as the user types it, with validation and persistence.
struct NodeSettings: Equatable, Sendable {
    /// Port used until the user chooses one. There is no default name or host: the host stays
    /// empty until the user enters one.
    static let defaultPort: UInt16 = 4242

    private static let nameKey = "phase0.node.name"
    private static let hostKey = "phase0.node.host"
    private static let portKey = "phase0.node.port"

    /// Friendly name of the node, shown as the title of the announce list.
    var name: String
    /// Host name or IP address of the node.
    var host: String
    /// Port, kept as text so that partial input can be edited and validated.
    var port: String

    /// Creates settings from explicit values: no name and an empty host unless given.
    init(
        name: String = "",
        host: String = "",
        port: String = String(NodeSettings.defaultPort)
    ) {
        self.name = name
        self.host = host
        self.port = port
    }

    /// The host without surrounding whitespace.
    var trimmedHost: String {
        host.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The port as a number, or nil when the text is not a port from 1 to 65535.
    var portNumber: UInt16? {
        let text = port.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }) else { return nil }
        guard let value = UInt16(text), value > 0 else { return nil }
        return value
    }

    /// Message to show next to the host field, or nil when the host is usable.
    var hostError: String? {
        let host = trimmedHost
        if host.isEmpty {
            return "Enter a host name or IP address."
        }
        if host.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.contains($0) }) {
            return "A host can't contain spaces."
        }
        return nil
    }

    /// Message to show next to the port field, or nil when the port is usable.
    var portError: String? {
        portNumber == nil ? "Enter a port from 1 to 65535." : nil
    }

    /// Whether a connection can be attempted with these values.
    var isValid: Bool {
        hostError == nil && portError == nil
    }

    /// The name to show for the node: the chosen name, or the host when the name is empty.
    var displayName: String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? trimmedHost : name
    }

    /// Reads the saved settings, using the defaults for anything missing or invalid.
    static func load(from defaults: UserDefaults) -> NodeSettings {
        var settings = NodeSettings()
        if let name = defaults.string(forKey: nameKey) {
            settings.name = name
        }
        if let host = defaults.string(forKey: hostKey), !host.isEmpty {
            settings.host = host
        }
        let port = defaults.integer(forKey: portKey)
        if (1...65535).contains(port) {
            settings.port = String(port)
        }
        return settings
    }

    /// Saves the settings. Does nothing when they are not valid.
    func save(to defaults: UserDefaults) {
        guard isValid, let portNumber else { return }
        defaults.set(name.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Self.nameKey)
        defaults.set(trimmedHost, forKey: Self.hostKey)
        defaults.set(Int(portNumber), forKey: Self.portKey)
    }
}
