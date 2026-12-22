// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import RNSKit
import SwiftUI

/// Where the first-launch setup continues after the identity was chosen (see
/// `IdentitySetupFlow`).
struct OnboardingStart: Equatable {
    /// The public name typed before the choice; it is not part of a backup.
    var name: String
    /// Whether the setup opens at the server step: a new identity, whose name was just chosen.
    /// A restored identity opens at the name step, since the backup has no name.
    var startsAtServer: Bool
    /// Whether the identity was just imported: the name step says "Identity imported".
    var importedIdentity = false
    /// The blocked contacts a restored backup brought, for "Identity restored with 1 blocked
    /// contact."; nil when the identity was not restored from a backup.
    var restoredBlockedCount: Int?
}

/// The first-launch setup (`mvp-start-*` boards): choose a public name, connect to a server
/// (explaining local network access first for a local server), then see the connection.
struct OnboardingFlow: View {
    /// The steps after the first one.
    private enum Step: Hashable {
        case server
        case localNetwork
        case connection
    }

    @Bindable var model: MessengerModel
    /// Called when the user leaves the setup: with a peer to open its conversation, or nil for
    /// the chat list.
    let finish: (Data?) -> Void

    @ViewState private var path: [Step] = []
    @ViewState private var form: SettingsForm
    /// Whether the name step says "Identity imported".
    private let importedIdentity: Bool
    /// The restore confirmation of the name step, if the identity was just restored.
    private let restoredStatus: String?
    #if DEBUG
    /// The `--screen` launch argument, for the scripted `setup-typed-*` screens.
    private let screen: String?
    #endif

    /// Creates the flow. The address starts empty and the port at 4242, as the design asks.
    ///
    /// - Parameter screen: The `--screen` launch argument: `setup-server` starts at the server
    ///   step, `setup-server-filled` also fills in a documentation address (`192.0.2.10`),
    ///   `setup-lan` shows the local network explanation for a placeholder `.local` server.
    /// - Parameter start: Where the setup continues after the identity was chosen, with the name
    ///   typed then; nil starts at the name step.
    init(model: MessengerModel, screen: String? = nil, start: OnboardingStart? = nil, finish: @escaping (Data?) -> Void) {
        self.model = model
        self.finish = finish
        #if DEBUG
        self.screen = screen
        #endif
        importedIdentity = start?.importedIdentity == true || screen == "setup-imported"
        restoredStatus = start?.restoredBlockedCount.map { count in
            count > 0 ? IdentityRestoreText.restoredAnnouncement(blockedCount: count) : "Identity restored"
        }
        var form = SettingsForm(settings: model.settings)
        form.host = ""
        form.port = String(AppSettings.defaultPort)
        form.nodeName = ""
        if let start, form.trimmedDisplayName.isEmpty {
            form.displayName = start.name
        }
        #if DEBUG
        if screen == "setup-server-filled" {
            form.host = DemoNetwork.serverEndpoint.host
        } else if screen == "setup-lan" {
            // The sample of the direct preview: Home at node.local:4242.
            form.host = DemoNetwork.localServerHost
            form.nodeName = "Home"
        }
        #endif
        _form = ViewState(initialValue: form)
        let initialPath: [Step]
        switch screen {
        case "setup-server", "setup-server-filled", "setup-typed-lan", "setup-typed-public": initialPath = [.server]
        case "setup-lan": initialPath = [.server, .localNetwork]
        default:
            // A name chosen in the identity step, or one already saved without a server (the
            // `--display-name` launch argument), opens at the server step.
            let nameChosen = start?.startsAtServer == true || (start == nil && !model.settings.displayName.isEmpty)
            initialPath = nameChosen && form.displayNameError == nil ? [.server] : []
        }
        _path = ViewState(initialValue: initialPath)
    }

    /// The navigation stack of the steps.
    var body: some View {
        stack
        #if DEBUG
            .task { await typeScriptedServer() }
        #endif
    }

    /// The name step at the root, and the later steps pushed on it.
    private var stack: some View {
        NavigationStack(path: $path) {
            DisplayNameStep(
                form: $form,
                actionTitle: "Continue",
                showsMark: true,
                status: importedIdentity ? "Identity imported" : restoredStatus
            ) {
                path.append(.server)
            }
            .navigationBarHiddenOnIOS()
            .navigationDestination(for: Step.self) { step in
                switch step {
                case .server:
                    ServerSetupStep(form: $form) {
                        if model.needsLocalNetworkRationale(for: form) {
                            path.append(.localNetwork)
                        } else {
                            connect(form)
                        }
                    }
                    .magHopNavigationTitle()
                case .localNetwork:
                    LiveLocalNetworkStep(form: $form) { typed in
                        model.markLocalNetworkRationaleShown()
                        connect(typed)
                    }
                    .magHopNavigationTitle()
                case .connection:
                    ConnectionOverviewView(
                        model: model,
                        openChats: { finish(nil) },
                        editServer: { path = [.server] },
                        openPeer: { finish($0) }
                    )
                    .magHopNavigationTitle()
                }
            }
        }
    }

    #if DEBUG
    /// For `--screen setup-typed-lan` and `setup-typed-public`: fills in the server step after
    /// it is shown, as typing does, then presses Connect, so a snapshot shows the step that
    /// follows (the local network step for `node.local`, the connection for a public host).
    private func typeScriptedServer() async {
        let host: String
        switch screen {
        case "setup-typed-lan": host = DemoNetwork.localServerHost
        case "setup-typed-public": host = DemoNetwork.serverEndpoint.host
        default: return
        }
        try? await Task.sleep(for: .seconds(1))
        form.host = host
        form.nodeName = "Home"
        try? await Task.sleep(for: .seconds(1))
        if model.needsLocalNetworkRationale(for: form) {
            path.append(.localNetwork)
        } else {
            connect(form)
        }
    }
    #endif

    /// Saves the settings, which starts the engine (and lets iOS ask for local network access),
    /// and shows the connection. The optional server name is saved with the server; an empty
    /// name shows the host.
    ///
    /// - Parameter form: The form as typed, passed in because a destination of the stack can
    ///   read a stale copy of the flow's state.
    private func connect(_ form: SettingsForm) {
        Task {
            if await model.apply(form) {
                path.append(.connection)
            }
        }
    }
}

/// The step that chooses the public name, also used to edit it from the settings.
struct DisplayNameStep: View {
    @Binding var form: SettingsForm
    let actionTitle: LocalizedStringKey
    var title = "Choose your name"
    var message = "People on the network see this name with your address. You can change it later in Settings."
    /// Whether the app's mark leads the screen, as at first launch.
    var showsMark = false
    /// The rows under the primary action, if any (Restore from backup and Import identity at
    /// first launch).
    var footer: AnyView?
    /// A status line above the title ("Identity imported"), if any.
    var status: String?
    let submit: () -> Void

    /// The title, the name field, and the primary action, enabled for a nonblank trimmed name.
    var body: some View {
        StepScreen(
            title: title,
            message: message,
            actionTitle: actionTitle,
            actionEnabled: form.displayNameError == nil,
            leading: showsMark ? .mark : .none,
            footer: footer,
            badge: status.map { AnyView(StatusLabel(tone: .good, text: $0)) },
            action: submit
        ) {
            LabeledInputField(
                label: "Display name",
                text: $form.displayName,
                prompt: "Your name",
                error: form.trimmedDisplayName.isEmpty ? nil : form.displayNameError
            )
            .onSubmit {
                if form.displayNameError == nil {
                    submit()
                }
            }
        }
    }
}

/// "Connect to a server": address, port and optional name fields, and Connect. The app ships
/// without a built-in server, so there are no suggested servers. The name field is built from
/// the existing server form (`ServerFormView`); the setup boards have no mockup for it.
struct ServerSetupStep: View {
    @Binding var form: SettingsForm
    let connect: () -> Void

    /// The title, the fields, and the primary action.
    var body: some View {
        StepScreen(
            title: "Connect to a server",
            message: "Enter the address of your Reticulum server.",
            actionTitle: "Connect",
            actionEnabled: form.isServerStepValid,
            action: connect
        ) {
            VStack(alignment: .leading, spacing: MagHopStyle.groupGap) {
                LabeledInputField(
                    label: "Server address",
                    text: $form.host,
                    prompt: "node.example",
                    kind: .host,
                    error: form.trimmedHost.isEmpty ? nil : form.hostError
                )
                LabeledInputField(
                    label: "Port",
                    text: $form.port,
                    prompt: String(AppSettings.defaultPort),
                    kind: .port,
                    error: form.portError
                )
                LabeledInputField(
                    label: "Name (optional)",
                    text: $form.nodeName,
                    prompt: "For example, Home",
                    error: form.nodeNameError
                )
                if form.isLocalNetworkHost {
                    Text("For this local server, join the same network.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 4)
                }
            }
        }
    }
}

/// "Connect on your local network": shown right before the first connection to a server on
/// the local network. Continue starts the real connection, so iOS presents its own prompt.
///
/// In a Mac Settings pane it is a step of the server form (the `lan` board as a pane step):
/// `heading` is the pane title, and Cancel goes back to the form.
struct LocalNetworkStep: View {
    let form: SettingsForm
    /// The pane title in a Mac Settings pane, such as Add server.
    var heading = "Connection"
    /// Goes back to the server form; nil where the navigation's Back does.
    var cancel: (() -> Void)?
    let proceed: () -> Void

    #if os(macOS)
    /// The Mac wording (`lan` board of design/macos): macOS asks, not iOS.
    private static let title = "Allow local network access"
    private static let message = "MagHop needs permission to reach your Reticulum server on this network. Choose Allow when macOS asks."
    #else
    private static let title = "Connect on your local network"
    private static let message = "MagHop needs local network access to reach this server over Wi-Fi."
    #endif

    /// The hero symbol, the explanation, the selected server, and Continue.
    var body: some View {
        SettingsStepScreen(
            heading: heading,
            title: Self.title,
            message: Self.message,
            leading: .symbol("wifi"),
            primary: (title: "Continue", isEnabled: form.isEndpointValid, action: proceed),
            cancel: cancel
        ) {
            VStack(alignment: .leading, spacing: 10) {
                RowGroup {
                    if form.trimmedNodeName.isEmpty {
                        CardRow(systemImage: "globe", title: "Selected server", subtitle: endpointText)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Selected server, \(endpointText)")
                    } else {
                        CardRow(systemImage: "globe", title: form.trimmedNodeName, subtitle: endpointText)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Selected server, \(form.trimmedNodeName), \(endpointText)")
                    }
                }
                #if os(iOS)
                Text("iOS will ask for permission when you continue.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 4)
                #endif
            }
        }
    }

    /// The endpoint of the form, for example `192.0.2.10:4242`.
    private var endpointText: String {
        guard let port = form.portNumber else { return form.trimmedHost }
        return Formatting.endpoint(NodeEndpoint(host: form.trimmedHost, port: port))
    }
}

/// The local network step of the first-launch setup, reading the setup's form through a
/// binding.
///
/// A `navigationDestination` closure can run against a copy of the flow whose state still holds
/// the empty first-screen form (on macOS it showed only ":4242" and kept Continue disabled), so
/// the step reads the form through the binding that the server step also edits.
private struct LiveLocalNetworkStep: View {
    @Binding var form: SettingsForm
    /// Called with the form as typed when the user continues.
    let proceed: (SettingsForm) -> Void

    /// The local network step for the current form.
    var body: some View {
        LocalNetworkStep(form: form) {
            proceed(form)
        }
    }
}

extension View {
    /// The navigation bar of the MVP boards: only the back button, the screen's large title
    /// being part of its content.
    func magHopNavigationTitle() -> some View {
        #if os(iOS)
        self
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
        #else
        self.navigationTitle("")
        #endif
    }

    /// Hides the whole navigation bar on iOS, for the first screen whose mark continues the
    /// launch screen.
    func navigationBarHiddenOnIOS() -> some View {
        #if os(iOS)
        self.toolbar(.hidden, for: .navigationBar)
        #else
        self
        #endif
    }

    /// Hides the back button on iOS, where a step must not be undone by going back.
    func navigationBarBackButtonHiddenOnIOS() -> some View {
        #if os(iOS)
        self.navigationBarBackButtonHidden(true)
        #else
        self
        #endif
    }
}
