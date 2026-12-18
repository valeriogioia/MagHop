// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// Add server and Edit server: address, port (4242 by default), and an optional name. A first
/// server on the local network is preceded by the onboarding's local network explanation.
///
/// No mockup yet: built from the onboarding server step. Needs a design review.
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
    @ViewState private var showsRationale = false
    @ViewState private var errorMessage: String?
    @ViewState private var isSaving = false
    @Environment(\.dismiss) private var dismiss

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

    /// The form, or the local network explanation before saving a local server.
    var body: some View {
        Group {
            if showsRationale {
                LocalNetworkStep(form: rationaleForm) {
                    servers.markLocalNetworkRationaleShown()
                    save()
                }
            } else {
                form
            }
        }
        .magHopNavigationTitle()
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

    /// The fields, the suggestions, and the primary action.
    private var form: some View {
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
                    prompt: "Hostname or IP address",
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
                    Text("For this local server, join the same network.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 4)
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

    /// The settings form that the local network explanation shows the address of.
    private var rationaleForm: SettingsForm {
        var form = SettingsForm(settings: servers.model.settings)
        form.host = draft.trimmedHost
        form.port = draft.port
        return form
    }

    /// Shows the local network explanation first when needed, otherwise saves.
    private func submit() {
        guard canSave else { return }
        if servers.needsLocalNetworkRationale(for: draft) {
            showsRationale = true
        } else {
            save()
        }
    }

    /// Saves the server and goes back; shows the reason when it was not saved.
    private func save() {
        guard !isSaving else { return }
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
                showsRationale = false
                errorMessage = message
            }
        }
    }
}
