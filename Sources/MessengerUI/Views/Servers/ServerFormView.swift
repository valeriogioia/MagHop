// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// Add server and Edit server (`mvp-svAdd` and `mvp-svEdit`): address, port (4242 by default), and
/// an optional name. Saving connects when the server is on; editing a server that is off leaves it
/// off. In a Mac Settings pane it follows the `add` and `edit` forms of
/// design/macos/network.js, with the local network step before a first local server.
struct ServerFormView: View {
    /// Whether the form adds a server or edits one.
    enum Mode: Equatable {
        /// Adds a new server.
        case add
        /// Edits the server with this id.
        case edit(UUID)
    }

    let servers: ServersModel
    let mode: Mode

    @ViewState private var draft: ServerDraft
    @ViewState private var errorMessage: String?
    @ViewState private var isSaving = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// Creates the form, empty for a new server or filled with the saved one.
    init(servers: ServersModel, mode: Mode) {
        self.servers = servers
        self.mode = mode
        var draft = ServerDraft()
        if case .edit(let id) = mode, let server = servers.server(id) {
            draft = ServerDraft(server: server)
        }
        _draft = ViewState(initialValue: draft)
    }

    /// The form.
    var body: some View {
        #if os(macOS)
        MacLocalNetworkGate(servers: servers, draft: draft, heading: paneTitle, save: save) { submit in
            if settingsPane {
                paneForm(submit)
            } else {
                form(submit)
            }
        }
        .magHopNavigationTitle()
        #else
        form(save)
            .magHopNavigationTitle()
        #endif
    }

    /// The id of the edited server, nil when adding.
    private var editedID: UUID? {
        if case .edit(let id) = mode { return id }
        return nil
    }

    /// Whether the draft can be saved now.
    private var canSave: Bool {
        !isSaving && draft.isValid(in: servers.list, editing: editedID)
    }

    #if os(macOS)
    /// The title in a Mac Settings pane.
    private var paneTitle: String {
        mode == .add ? "Add server" : "Edit server"
    }

    /// The Mac Settings pane: the fields, then Cancel and the primary action.
    private func paneForm(_ submit: @escaping () -> Void) -> some View {
        SettingsContactScreen(
            title: paneTitle,
            message: "Enter the address of a Reticulum server. The port is usually 4242.",
            actions: ScreenActions(
                primary: ScreenAction(title: mode == .add ? "Add server" : "Save", isEnabled: canSave, isDefault: true, action: submit),
                secondary: ScreenAction(title: "Cancel") { dismiss() },
                secondaryIsCancel: true
            )
        ) {
            VStack(alignment: .leading, spacing: 10) {
                MacServerFields(
                    host: $draft.host, port: $draft.port, name: $draft.name,
                    hostError: hostMessage, portError: draft.portError, nameError: draft.nameError,
                    isLocal: draft.isLocalNetworkHost
                )
                if let errorMessage {
                    SettingsPaneError(text: errorMessage)
                }
            }
        }
    }
    #endif

    /// The fields and the primary action.
    private func form(_ submit: @escaping () -> Void) -> some View {
        StepScreen(
            title: mode == .add ? "Add a server" : "Edit server",
            message: "Enter the address of a Reticulum server. The port is usually 4242.",
            actionTitle: mode == .add ? "Add server" : "Save",
            actionEnabled: canSave,
            action: submit
        ) {
            VStack(alignment: .leading, spacing: MagHopStyle.groupGap) {
                LabeledInputField(
                    label: "Server address",
                    text: $draft.host,
                    prompt: "node.example",
                    kind: .host,
                    error: hostMessage
                )
                LabeledInputField(
                    label: "Port",
                    text: $draft.port,
                    prompt: String(AppSettings.defaultPort),
                    kind: .port,
                    error: draft.portError
                )
                LabeledInputField(
                    label: "Name (optional)",
                    text: $draft.name,
                    prompt: "For example, Home",
                    error: draft.nameError
                )
                if draft.isLocalNetworkHost {
                    LocalServerHint()
                }
                if let errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(MagHopTone.badText)
                }
            }
        }
    }

    /// The host's syntax problem, or that the address is already in the list; nothing while
    /// the field is empty.
    private var hostMessage: String? {
        guard !draft.trimmedHost.isEmpty else { return nil }
        return draft.hostError ?? draft.duplicateError(in: servers.list, editing: editedID)
    }

    /// Saves the server and goes back; shows the reason when it was not saved.
    private func save() {
        guard canSave else { return }
        isSaving = true
        errorMessage = nil
        Task {
            let result: ServerChangeResult
            switch mode {
            case .add:
                result = await servers.add(draft)
            case .edit(let id):
                result = await servers.update(id, with: draft)
            }
            isSaving = false
            switch result {
            case .saved:
                AccessibilityNotification.Announcement(mode == .add ? "Server added." : "Server saved.").post()
                dismiss()
            case .failed(let message):
                errorMessage = message
            }
        }
    }
}
