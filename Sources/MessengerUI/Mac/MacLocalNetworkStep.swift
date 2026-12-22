// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import MessengerCore
import SwiftUI

/// "Allow local network access" (`lan` board of design/macos): shown on the Mac right before the
/// first connection to a server on the local network. Continue starts the real connection, so
/// macOS presents its own prompt. iPhone and iPad have no such step.
///
/// In the first-launch setup it is the centered panel; in a Settings pane it is a step of the
/// server form, with `heading` as the pane title.
struct LocalNetworkStep: View {
    /// The server about to be connected.
    let draft: ServerDraft
    /// The pane title in a Settings pane, such as Add server.
    var heading = "Connection"
    /// Goes back to the server form.
    let back: () -> Void
    let proceed: () -> Void

    @Environment(\.setupPanel) private var panel

    private static let title = "Allow local network access"
    private static let message = "MagHop needs permission to reach your Reticulum server on this network. Choose Allow when macOS asks."

    /// The symbol, the explanation, the selected server, and Continue.
    var body: some View {
        if panel {
            SetupStepScreen(
                title: Self.title,
                message: Self.message,
                actionTitle: "Continue",
                actionEnabled: draft.isValid,
                systemImage: "point.3.connected.trianglepath.dotted",
                back: back,
                action: proceed
            ) {
                server
            }
        } else {
            SettingsStepScreen(
                heading: heading,
                title: Self.title,
                message: Self.message,
                leading: .symbol("wifi"),
                primary: (title: "Continue", isEnabled: draft.isValid, action: proceed),
                cancel: back
            ) {
                server
            }
        }
    }

    /// The server's name over its address.
    private var server: some View {
        let name = draft.trimmedName.isEmpty ? "Selected server" : draft.trimmedName
        let address = draft.portNumber.map { ServerList.address(host: draft.trimmedHost, port: $0) } ?? draft.trimmedHost
        return RowGroup {
            CardRow(systemImage: "server.rack", title: name, subtitle: address)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Selected server, \(draft.trimmedName.isEmpty ? "" : "\(name), ")\(address)")
        }
    }
}

/// A server form of the Mac Settings, followed by the local network step the first time a server on
/// the local network is saved.
struct MacLocalNetworkGate<Form: View>: View {
    let servers: ServersModel
    let draft: ServerDraft
    /// The pane title of the step.
    let heading: String
    /// Saves the server.
    let save: () -> Void
    /// The form, given the action of its primary button.
    @ViewBuilder let form: (@escaping () -> Void) -> Form

    @ViewState private var showsStep = false

    /// The form, or the local network step.
    var body: some View {
        if showsStep {
            LocalNetworkStep(draft: draft, heading: heading, back: { showsStep = false }) {
                servers.markLocalNetworkRationaleShown()
                showsStep = false
                save()
            }
            // The round Back goes back to the form, not out of it.
            .environment(\.magHopSettingsBack, { showsStep = false })
        } else {
            form {
                if servers.needsLocalNetworkRationale(for: draft) {
                    showsStep = true
                } else {
                    save()
                }
            }
        }
    }
}
#endif
