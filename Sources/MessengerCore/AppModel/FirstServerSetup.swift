// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// The public server that **Choose a server** offers at first launch. It is saved only when the
/// user presses Connect with it selected, or later Add server in Add MagHop server. The Add and Edit
/// server forms never suggest it.
public enum DefaultServer {
    /// The name it is saved with.
    public static let name = "Prometheus One"
    /// Where it is reached.
    public static let endpoint = NodeEndpoint(host: "1.maghop.app", port: 4242)

    /// The address as one line, `1.maghop.app:4242`.
    public static var address: String {
        ServerList.address(host: endpoint.host, port: endpoint.port)
    }

    /// The server as the forms describe one.
    static var draft: ServerDraft {
        ServerDraft(name: name, host: endpoint.host, port: String(endpoint.port))
    }
}

/// The two options of **Choose a server**.
public enum FirstServerChoice: String, CaseIterable, Sendable {
    /// The default server (`DefaultServer`), selected at first.
    case defaultServer
    /// A server the user types in the form of the next step.
    case custom

    /// The title of the primary action: Connect saves and connects, Continue opens the form.
    public var actionTitle: String {
        self == .custom ? "Continue" : "Connect"
    }
}

/// The first-launch setup after the identity exists: the public name, the server choice and the
/// custom server's draft.
///
/// Nothing is saved while the user types, selects or goes back, so every value survives Back and a
/// failed connection. Only `connect()` saves the chosen server and starts the connection.
@MainActor
@Observable
public final class FirstServerSetup {
    /// The app model, which owns the settings and the engine.
    @ObservationIgnored public let model: MessengerModel
    /// Whether a server was already saved when the setup began, for example after the identity was
    /// deleted, which keeps the servers. The setup then leaves the list alone and asks only for
    /// the name.
    public let hasSavedServer: Bool
    /// The form of the name step; its server fields are not used.
    public var nameForm: SettingsForm
    /// The selected option.
    public var choice = FirstServerChoice.defaultServer
    /// The custom server as typed: only the port starts filled in.
    public var draft = ServerDraft()
    /// Whether a Connect is being saved; a second one is ignored meanwhile.
    public private(set) var isSaving = false

    /// Creates the setup for the app model.
    ///
    /// - Parameter name: The public name typed before the identity existed, used when none is saved.
    public init(model: MessengerModel, name: String = "") {
        self.model = model
        hasSavedServer = SettingsForm(settings: model.settings).hostError == nil
        nameForm = SettingsForm(settings: model.settings)
        if nameForm.trimmedDisplayName.isEmpty {
            nameForm.displayName = name
        }
    }

    /// Fills the custom form with the saved server, for Edit server after it failed. What was typed
    /// there stays when it is that server, or a later correction of it.
    public func prepareToEdit() {
        if choice == .defaultServer || draft.trimmedHost.isEmpty {
            draft = ServerDraft(server: model.settings.servers.primary)
        }
        choice = .custom
    }

    /// Saves the selected server as the first one, with its name, and starts connecting.
    ///
    /// A server saved by an earlier Connect of this setup is replaced: the user went back to
    /// correct it. The same server again is tried again now if it failed.
    ///
    /// - Returns: Whether the server was saved; false when a field is not valid.
    public func connect() async -> Bool {
        let server = choice == .custom ? draft : DefaultServer.draft
        guard server.isValid else { return false }
        var form = SettingsForm(settings: model.settings)
        form.host = server.trimmedHost
        form.port = server.port
        form.nodeName = server.trimmedName
        return await save(form)
    }

    /// Saves the name and connects to the servers that were already saved, unchanged.
    ///
    /// - Returns: Whether the name was saved.
    public func connectToSavedServers() async -> Bool {
        guard hasSavedServer else { return false }
        return await save(SettingsForm(settings: model.settings))
    }

    /// Saves a form with the chosen name, then makes sure the app is connecting.
    private func save(_ form: SettingsForm) async -> Bool {
        guard !isSaving else { return false }
        isSaving = true
        defer { isSaving = false }
        var form = form
        form.displayName = nameForm.displayName
        let previous = model.settings.endpoint
        let hasFailed = model.connectionPhase.isProblem
        guard await model.apply(form) else { return false }
        if !model.settings.connectionEnabled {
            await model.connect()
        } else if hasFailed, model.settings.endpoint == previous {
            await model.retryConnection()
        }
        return true
    }
}
