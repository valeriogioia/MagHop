// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import RNSKit
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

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

/// The first-launch setup (`mvp-start-*` boards): choose a public name, choose a server (or type
/// a custom one), then see the connection. On iPad and Mac the setup ends in Chats once
/// connected.
///
/// On iPhone and iPad the system asks by itself for local network access while it connects, if
/// needed. On the Mac a step of its own explains it first for a local server.
///
/// Where a radio can be used the choice has LoRa radio too, whose steps are those of Add radio. That way
/// ends on the connection with the radio (`FirstRadioView`), on every device. A server or a radio that was
/// kept, as after Delete identity, skips the choice.
struct OnboardingFlow: View {
    /// The steps after the first one.
    private enum Step: Hashable {
        case serverChoice
        case server
        #if os(macOS)
        case localNetwork
        #endif
        case connection
        /// The details of a server, from the connection.
        case serverDetail(UUID)
        /// A step of Add radio.
        case radio(RadioSetupModel.Step)
        /// The settings of the saved radio, from the connection.
        case radioSettings

        /// Whether the step belongs to the radio.
        var isRadio: Bool {
            switch self {
            case .radio, .radioSettings: true
            default: false
            }
        }

        /// The route of a radio step; any other step is one that the radio's screens don’t leave.
        var route: MainRoute {
            switch self {
            case .radio(let step): .radioSetup(step)
            case .radioSettings: .radio
            default: .connection
            }
        }
    }

    let model: MessengerModel
    /// Called when the user leaves the setup: with a peer to open its conversation, or nil for
    /// the chat list.
    let finish: (Data?) -> Void
    /// Called when the user leaves the setup for a screen that Connection opens: its stack holds
    /// only the setup's own steps. nil on the Mac, whose setup ends once connected.
    let openRoute: ((MainRoute) -> Void)?

    @ViewState private var path: [Step] = []
    @ViewState private var setup: FirstServerSetup
    /// Whether the connection the setup starts by itself already ran; the task may run again when
    /// the window comes back.
    @ViewState private var hasStarted = false
    /// Whether the panel of a problem was on screen: it stays while the app connects to the changed server.
    @ViewState private var hasShownIssue = false
    /// Whether the name step says "Identity imported".
    private let importedIdentity: Bool
    /// The restore confirmation of the name step, if the identity was just restored.
    private let restoredStatus: String?
    /// The `--screen` launch argument, if any.
    private let screen: String?
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Creates the flow. Prometheus One is selected; the custom form starts empty with the port at
    /// 4242, as the design asks.
    ///
    /// - Parameter screen: The `--screen` launch argument: `setup-choice` starts at the server
    ///   choice, `setup-choice-custom` with Custom server selected, `setup-server` at the custom
    ///   form, `setup-server-filled` with a documentation address (`192.0.2.10`) in it, and
    ///   `setup-lan` with a placeholder `.local` server, which shows the same-network hint (on the
    ///   Mac, the local network step for that server).
    ///   `setup-connect` presses Connect on that documentation address.
    /// - Parameter start: Where the setup continues after the identity was chosen, with the name
    ///   typed then; nil starts at the name step.
    init(
        model: MessengerModel, screen: String? = nil, start: OnboardingStart? = nil, finish: @escaping (Data?) -> Void,
        openRoute: ((MainRoute) -> Void)? = nil
    ) {
        self.model = model
        self.finish = finish
        self.openRoute = openRoute
        self.screen = screen
        importedIdentity = start?.importedIdentity == true || screen == "setup-imported"
        restoredStatus = start?.restoredBlockedCount.map { count in
            count > 0 ? IdentityRestoreText.restoredAnnouncement(blockedCount: count) : "Identity restored"
        }
        let setup = FirstServerSetup(model: model, name: start?.name ?? "")
        #if DEBUG
        switch screen {
        case "setup-choice-custom", "setup-server":
            setup.choice = .custom
        case "setup-server-filled", "setup-connect":
            setup.choice = .custom
            setup.draft.host = DemoNetwork.serverEndpoint.host
        case "setup-lan":
            // The sample of the design: Home at node.local:4242.
            setup.choice = .custom
            setup.draft.host = DemoNetwork.localServerHost
            setup.draft.name = "Home"
        default:
            break
        }
        #endif
        _setup = ViewState(initialValue: setup)
        let initialPath: [Step]
        switch screen {
        case "setup-choice", "setup-choice-custom": initialPath = [.serverChoice]
        case "setup-server", "setup-server-filled", "setup-connect": initialPath = [.serverChoice, .server]
        case "setup-lan":
            #if os(macOS)
            initialPath = [.serverChoice, .server, .localNetwork]
            #else
            initialPath = [.serverChoice, .server]
            #endif
        default:
            // A name chosen in the identity step, or one already saved without a server (the
            // `--display-name` launch argument), opens at the server choice.
            let nameChosen = start?.startsAtServer == true || (start == nil && !model.settings.displayName.isEmpty)
            if nameChosen, setup.nameForm.displayNameError == nil {
                initialPath = setup.hasSavedRoute ? [.connection] : [.serverChoice]
            } else {
                initialPath = []
            }
        }
        _path = ViewState(initialValue: initialPath)
        #if DEBUG
        if let board = RadioBoard(screen: screen), board.isFirstSetup {
            if board != .firstChoice { setup.choice = .radio }
            let steps: [Step] = switch board {
            case .firstChoice, .firstRadio: [.serverChoice]
            case .firstMethod: [.serverChoice, .radio(.method)]
            default: [.connection]
            }
            _path = ViewState(initialValue: steps)
        }
        #endif
    }

    /// The navigation stack of the steps.
    var body: some View {
        NavigationStack(path: $path) {
            DisplayNameStep(
                form: $setup.nameForm,
                actionTitle: "Continue",
                disclosure: model.ownStatus.setupNote,
                showsMark: true,
                status: importedIdentity ? "Identity imported" : restoredStatus,
                submit: continueFromName
            )
            .navigationBarHiddenOnIOS()
            .navigationDestination(for: Step.self) { step in
                switch step {
                case .serverChoice:
                    ServerChoiceStep(setup: setup, back: goBack) {
                        switch setup.choice {
                        case .defaultServer: connect()
                        case .custom: path.append(.server)
                        case .radio:
                            setup.beginRadio()
                            path.append(.radio(.method))
                        }
                    }
                    .magHopNavigationTitle()
                case .server:
                    ServerSetupStep(draft: $setup.draft, back: goBack, connect: connectToCustomServer)
                        .magHopNavigationTitle()
                #if os(macOS)
                case .localNetwork:
                    LocalNetworkStep(draft: setup.draft, back: goBack) {
                        model.markLocalNetworkRationaleShown()
                        connect()
                    }
                    .magHopNavigationTitle()
                #endif
                case .connection:
                    connection
                case .serverDetail(let id):
                    ServerDetailView(servers: ServersModel(model: model), serverID: id, parent: "Connection")
                case .radio(let step):
                    if let radio = model.radioSetup { RadioSetupView(setup: radio, step: step, connectFirst: connectRadio) }
                case .radioSettings:
                    if let radio = model.radioSetup {
                        RadioSettingsView(setup: radio, hasServers: !model.settings.servers.isEmpty, isFirstSetup: true)
                    }
                }
            }
        }
        .onChange(of: model.connectionPhase == .connected && path.last == .connection, initial: true) { _, isConnected in
            #if DEBUG
            // The boards take the servers of the demo away only after they connected.
            if RadioBoard(screen: screen) != nil { return }
            #endif
            // Not while a server is being changed: the setup ends on its last step.
            if isConnected, Self.opensChatsWhenConnected {
                finish(nil)
            }
        }
        .onChange(of: model.radioSetup?.finished) {
            // Another radio took the place of one that was on already.
            path = Self.path(afterConnecting: path.filter { !$0.isRadio })
        }
        .environment(\.setupPanel, showsPanel)
        .environment(\.activePeerNavigation, ActivePeerNavigation(openChat: { finish($0) }))
        .environment(\.pushRoute, PushRoute(leavingIn: routes, push: open))
        .task {
            guard !hasStarted else { return }
            hasStarted = true
            if path == [.connection] {
                // The identity was replaced and its servers or its radio were kept: only the name was missing.
                _ = await setup.connectToSavedRoutes()
            }
            #if DEBUG
            if screen == "setup-connect" {
                try? await Task.sleep(for: .seconds(1))
                // With `--display-name` the demo already tried this server at launch, and its second
                // attempt would connect.
                if model.connectionIssue == nil { connect() } else { path = [.connection] }
            }
            #endif
        }
    }

    /// The last step: the connection, or on iPad and Mac the panel of the problem while the server can't
    /// be reached. A problem has no Back: Edit server and Choose another server lead back here, and Open
    /// chats out of the setup.
    @ViewBuilder
    private var connection: some View {
        if let result = model.firstRadioResult, let radio = model.radioSetup {
            FirstRadioView(setup: radio, result: result) { act($0, radio: radio) }
        } else if showsPanel, ConnectionIssuePanel.isShown(
            issue: model.connectionIssue, phase: model.connectionPhase, wasShown: hasShownIssue
        ) {
            ConnectionIssuePanel(
                model: model, isFirstSetup: true, editServer: editServer, chooseServer: chooseServer,
                openChats: { finish(nil) }
            )
            .onAppear { hasShownIssue = true }
        } else {
            ConnectionOverviewView(
                model: model,
                openChats: { finish(nil) },
                editServer: editServer,
                chooseServer: chooseServer,
                isFirstSetup: true
            )
            .magHopNavigationTitle()
            .navigationBarBackButtonHidden(needsRecovery)
        }
    }

    /// Whether the connection shows a problem with recovery actions.
    private var needsRecovery: Bool {
        switch model.connectionPhase {
        case .unreachable, .localNetworkDenied: true
        case .off, .connecting, .delayed, .connected, .lost: false
        }
    }

    /// Edit server on the last step: the form with the saved values, over the problem.
    private func editServer() {
        setup.prepareToEdit()
        path.append(.server)
    }

    /// Choose another server on the last step: the choice, over the problem.
    private func chooseServer() {
        path.append(.serverChoice)
    }

    /// Runs an action of the connection by radio.
    private func act(_ action: FirstRadioResult.Action, radio: RadioSetupModel) {
        switch action {
        case .openChats: finish(nil)
        case .chooseServer: chooseServer()
        case .editSettings, .recover(.reviewSettings): open(.radio)
        case .editAddress:
            setup.beginRadioAddress()
            open(.radioSetup(.wifi))
        case .recover(.addRadio), .recover(.chooseRadio):
            setup.beginRadio()
            open(.radioSetup(.method))
            if action == .recover(.chooseRadio), radio.hasBluetooth { open(.radioSetup(.bluetooth)) }
        case .recover(.openSettings): SystemSettingsLink.bluetooth.open()
        case .recover(.openLocalNetwork): SystemSettingsLink.localNetwork.open()
        case .recover(.tryAgain), .recover(.reconnect): radio.radio.reconnect()
        }
    }

    /// The steps as the screens of the radio see them, which only ever leave some of the last ones.
    private var routes: Binding<[MainRoute]> {
        Binding(get: { path.map(\.route) }, set: { path = Array(path.prefix($0.count)) })
    }

    /// Whether the setup ends in Chats as soon as the server is connected: on iPad and Mac, where the
    /// design shows the empty Chats window. On iPhone the connection stays on screen.
    private static var opensChatsWhenConnected: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .pad
        #else
        true
        #endif
    }

    /// Whether the window is wide enough for the centered panel of the server steps.
    private var showsPanel: Bool {
        #if os(iOS)
        horizontalSizeClass == .regular && !dynamicTypeSize.isAccessibilitySize
        #else
        true
        #endif
    }

    /// Opens a screen from Connection: a server's details and those of the radio as a step, any other
    /// one after the setup, over Connection in the app's own stack.
    private func open(_ route: MainRoute) {
        let step: Step
        switch route {
        case .serverDetail(let id): step = .serverDetail(id)
        case .radioSetup(let radioStep): step = .radio(radioStep)
        case .radio: step = .radioSettings
        default:
            openRoute?(route)
            return
        }
        // A second tap during the push does not open it twice.
        if path.last != step { path.append(step) }
    }

    /// Leaves the current step, keeping what was typed and selected.
    private func goBack() {
        if !path.isEmpty {
            path.removeLast()
        }
    }

    /// Continue on the name step: the choice, or the connection when a server or a radio was kept.
    private func continueFromName() {
        guard setup.hasSavedRoute else {
            path.append(.serverChoice)
            return
        }
        Task {
            if await setup.connectToSavedRoutes() {
                path = [.connection]
            }
        }
    }

    /// Connect on the custom form: on the Mac, a first local server is explained before.
    private func connectToCustomServer() {
        #if os(macOS)
        if ServersModel(model: model).needsLocalNetworkRationale(for: setup.draft) {
            path.append(.localNetwork)
            return
        }
        #endif
        connect()
    }

    /// Saves the chosen server, which starts the connection (and lets the system ask for local
    /// network access), and shows it: going back to it when the server was changed from there.
    private func connect() {
        Task {
            // A second press during the transition does not open the connection twice.
            guard path.last != .connection, await setup.connect(), path.last != .connection else { return }
            path = Self.path(afterConnecting: path)
        }
    }

    /// Connect on the review of the radio: saves it with the name, and no server, and shows it. A radio
    /// that was on before stays until the new one is, so the review waits for it then.
    private func connectRadio() {
        guard let radio = model.radioSetup else { return }
        guard !radio.radio.isConfirmed else { return radio.connect() }
        Task {
            guard path.last != .connection, await setup.connectRadio(), path.last != .connection else { return }
            path = Self.path(afterConnecting: path)
        }
    }

    /// The steps after Connect: the connection over the others, or the one they were opened from.
    private static func path(afterConnecting path: [Step]) -> [Step] {
        path.firstIndex(of: .connection).map { Array(path[...$0]) } ?? path + [.connection]
    }
}

/// The step that chooses the public name, also used to edit it from the settings.
struct DisplayNameStep: View {
    @Binding var form: SettingsForm
    let actionTitle: LocalizedStringKey
    var title = "Choose your name"
    /// The text under the title, on Edit public name.
    var message: String?
    /// What becomes public with Continue, in the setup: under the field on iPhone and under the title
    /// on iPad and Mac, as on their boards. VoiceOver reads it with the field too.
    var disclosure: String?
    /// Whether the app's mark leads the screen, as at first launch.
    var showsMark = false
    /// The rows under the primary action, if any (Restore from backup and Import identity at
    /// first launch).
    var footer: AnyView?
    /// A status line above the title ("Identity imported"), if any.
    var status: String?
    let submit: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    /// The title, the name field, and the primary action, enabled for a nonblank trimmed name.
    var body: some View {
        StepScreen(
            title: title,
            message: MagHopDevice.isPhone ? message : message ?? disclosure,
            actionTitle: actionTitle,
            actionEnabled: form.displayNameError == nil,
            leading: showsMark && !typeSize.isAccessibilitySize ? .mark : .none,
            footer: footer,
            badge: status.map { AnyView(StatusLabel(tone: .good, text: $0)) },
            action: submit
        ) {
            VStack(alignment: .leading, spacing: 9) {
                LabeledInputField(
                    label: "Display name",
                    text: $form.displayName,
                    prompt: "Your name",
                    error: form.trimmedDisplayName.isEmpty ? nil : form.displayNameError,
                    hint: disclosure
                )
                .onSubmit {
                    if form.displayNameError == nil {
                        submit()
                    }
                }
                if let disclosure, MagHopDevice.isPhone {
                    Text(disclosure)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)
                }
            }
        }
    }
}

/// "Connect to a server" (`mvp-server`, and `setup` on iPad): the address, port and optional name of
/// a server, and Connect. No server is suggested here: the default one is on Choose a server.
struct ServerSetupStep: View {
    @Binding var draft: ServerDraft
    /// The message under the address when another saved server has it.
    var duplicateError: String?
    /// Goes back to the server choice, for the panel's own Back.
    var back: () -> Void = {}
    let connect: () -> Void

    @Environment(\.setupPanel) private var panel

    /// The title, the fields, and the primary action.
    var body: some View {
        SetupStepScreen(
            title: "Connect to a server",
            message: "Enter the address of your Reticulum server.",
            panelMessage: "Enter the address of a Reticulum server you trust. Ask your community for one or use your own.",
            actionTitle: "Connect",
            actionEnabled: draft.isValid && duplicateError == nil,
            systemImage: "server.rack",
            showsSymbolOnPhone: false,
            back: back,
            action: connect
        ) {
            #if os(macOS)
            // The compact fields of the Mac panes.
            MacServerFields(
                host: $draft.host, port: $draft.port, name: $draft.name,
                hostError: draft.trimmedHost.isEmpty ? nil : draft.hostError ?? duplicateError,
                portError: draft.portError, nameError: draft.nameError,
                isLocal: draft.isLocalNetworkHost
            )
            .environment(\.magHopSettingsPane, true)
            #else
            VStack(alignment: .leading, spacing: MagHopStyle.groupGap) {
                if panel {
                    HStack(alignment: .top, spacing: 10) {
                        hostField
                        portField.frame(width: 132)
                    }
                } else {
                    hostField
                    portField
                }
                LabeledInputField(
                    label: "Name (optional)",
                    text: $draft.name,
                    prompt: "For example, Home",
                    error: draft.nameError
                )
                if draft.isLocalNetworkHost {
                    LocalServerHint()
                }
            }
            #endif
        }
    }

    /// The host name or IP address.
    private var hostField: some View {
        LabeledInputField(
            label: "Server address",
            text: $draft.host,
            prompt: "node.example",
            kind: .host,
            error: draft.trimmedHost.isEmpty ? nil : draft.hostError ?? duplicateError
        )
    }

    /// The port, 4242 at first.
    private var portField: some View {
        LabeledInputField(
            label: "Port",
            text: $draft.port,
            prompt: String(AppSettings.defaultPort),
            kind: .port,
            error: draft.portError
        )
    }
}

/// The hint under the fields of a server on the local network. The host only decides whether the
/// hint shows, never whether the app connects.
struct LocalServerHint: View {
    /// The sentence.
    var body: some View {
        Text("For this local server, join the same network.")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.leading, 4)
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
