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

/// The options of **Choose a server**, or **Choose a connection** where a radio can be used.
public enum FirstServerChoice: String, CaseIterable, Sendable {
    /// The default server (`DefaultServer`), selected at first.
    case defaultServer
    /// A server the user types in the form of the next step.
    case custom
    /// A LoRa radio, added in the next steps. It saves and contacts no server.
    case radio

    /// The options without a radio.
    public static let servers: [FirstServerChoice] = [.defaultServer, .custom]

    /// The title of the primary action: Connect saves and connects, Continue opens the next step.
    public var actionTitle: String {
        self == .defaultServer ? "Connect" : "Continue"
    }

    /// The option above or below this one in `choices`, for the arrow keys; itself at the ends.
    public func neighbor(in choices: [FirstServerChoice], isBelow: Bool) -> FirstServerChoice {
        guard let place = choices.firstIndex(of: self) else { return self }
        let next = place + (isBelow ? 1 : -1)
        return choices.indices.contains(next) ? choices[next] : self
    }
}

/// The first-launch setup after the identity exists: the public name, the server choice and the
/// custom server's draft.
///
/// Nothing is saved while the user types, selects or goes back, so every value survives Back and a
/// failed connection. Only `connect()` saves the chosen server and starts the connection, or
/// `connectRadio()` the radio (design/radio/README.md, First setup with a radio).
@MainActor
@Observable
public final class FirstServerSetup {
    /// The app model, which owns the settings and the engine.
    @ObservationIgnored public let model: MessengerModel
    /// Whether a server was already saved when the setup began, for example after the identity was
    /// deleted, which keeps the servers. The setup then leaves the list alone and asks only for
    /// the name.
    public let hasSavedServer: Bool
    /// Whether a server or a radio was already saved then, whatever its state: the setup asks for no other.
    public let hasSavedRoute: Bool
    /// The form of the name step; its server fields are not used.
    public var nameForm: SettingsForm
    /// The selected option.
    public var choice = FirstServerChoice.defaultServer
    /// The custom server as typed: only the port starts filled in.
    public var draft = ServerDraft()
    /// Whether a Connect is being saved; a second one is ignored meanwhile.
    public private(set) var isSaving = false
    /// Whether the name was chosen before the app was last closed, in the guided setup: it goes on after
    /// that step then.
    public let hasKeptName: Bool
    /// Where the guided setup keeps the name until the settings have it.
    @ObservationIgnored private let setupName: SetupName
    /// Whether the steps of the radio were opened: what was typed there stays from then on.
    @ObservationIgnored private var hasBegunRadio = false

    /// Creates the setup for the app model.
    ///
    /// - Parameter name: The public name typed before the identity existed, used when none is saved.
    public init(model: MessengerModel, name: String = "") {
        self.model = model
        hasSavedServer = model.hasSavedServer
        hasSavedRoute = hasSavedServer || model.hasSavedRadio
        var form = SettingsForm(settings: model.settings)
        let setupName = SetupName(directory: model.storeDirectory)
        let keptName = form.trimmedDisplayName.isEmpty ? setupName.name(for: model.ownDestination) : nil
        if form.trimmedDisplayName.isEmpty {
            form.displayName = name.isEmpty ? keptName ?? "" : name
        }
        nameForm = form
        hasKeptName = keptName != nil
        self.setupName = setupName
    }

    /// Keeps the name of the form for a later launch, until a connection saves it in the settings. It is
    /// not announced.
    public func keepName() {
        guard nameForm.displayNameError == nil else { return }
        try? setupName.keep(nameForm.trimmedDisplayName, for: model.ownDestination)
    }

    /// The options to choose from: a radio only where the device and the build can use one.
    public var choices: [FirstServerChoice] {
        model.radioSetup == nil ? FirstServerChoice.servers : FirstServerChoice.allCases
    }

    /// Opens the steps of the radio. What was typed in them before stays.
    public func beginRadio() {
        guard !hasBegunRadio, let radio = model.radioSetup else { return }
        hasBegunRadio = true
        radio.begin()
    }

    /// Opens the address of the radio to correct it: as typed, or that of the saved radio.
    public func beginRadioAddress() {
        if hasBegunRadio { return }
        hasBegunRadio = true
        model.radioSetup?.beginWithAddress()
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
        guard choice != .radio, server.isValid else { return false }
        var form = SettingsForm(settings: model.settings)
        form.host = server.trimmedHost
        form.port = server.port
        form.nodeName = server.trimmedName
        return await save(form)
    }

    /// Saves the name and the radio of the steps, and starts connecting it. No server is added: where
    /// none was saved there is none from now on.
    ///
    /// - Returns: Whether the radio was saved; false while its settings are not complete.
    public func connectRadio() async -> Bool {
        guard let radio = model.radioSetup, radio.canConnect, await saveWithoutServer() else { return false }
        return radio.connectFirst()
    }

    /// Saves the name and connects what was already saved, unchanged: the servers, or the radio alone.
    ///
    /// - Returns: Whether the name was saved.
    public func connectToSavedRoutes() async -> Bool {
        guard hasSavedServer else { return hasSavedRoute ? await saveWithoutServer() : false }
        return await save(SettingsForm(settings: model.settings))
    }

    /// Saves the name for a radio. A server that an earlier Connect saved stays.
    private func saveWithoutServer() async -> Bool {
        guard !isSaving else { return false }
        isSaving = true
        defer { isSaving = false }
        model.leaveFirstServerOut()
        var form = SettingsForm(settings: model.settings)
        form.displayName = nameForm.displayName
        guard await model.apply(form) else { return false }
        setupName.forget()
        return true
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
        setupName.forget()
        if !model.settings.connectionEnabled {
            await model.connect()
        } else if hasFailed, model.settings.endpoint == previous {
            await model.retryConnection()
        }
        return true
    }
}
