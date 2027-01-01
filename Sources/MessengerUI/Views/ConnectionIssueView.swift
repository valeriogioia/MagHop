// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// Server unreachable or Local access off on iPad and Mac (`setup-unreachable` and `setup-denied` in
/// design/ipad and design/macos): the problem, the server, its two recovery actions, and at the end of
/// the first setup a quiet Open chats. Disconnected in Chats opens the same panel in a sheet, without
/// Open chats. iPhone and narrow iPad windows show Connection with the same actions instead.
///
/// After a change of the server it stays while the app connects, which has no board: the same panel says
/// "Connecting…" and Try again waits.
struct ConnectionIssuePanel: View {
    let model: MessengerModel
    /// Whether this is the end of the first setup.
    let isFirstSetup: Bool
    /// Opens the form of the server.
    let editServer: () -> Void
    /// Opens the choice of another server.
    let chooseServer: () -> Void
    /// Leaves the first setup for the chats.
    var openChats: () -> Void = {}

    /// Whether the panel stands for Connection: with a problem of the only server, and while the app
    /// connects after the user changed it there.
    ///
    /// - Parameters:
    ///   - issue: The problem now, if any.
    ///   - phase: The connection now.
    ///   - wasShown: Whether the panel was on screen before.
    static func isShown(issue: ConnectionIssue?, phase: ConnectionPhase, wasShown: Bool) -> Bool {
        guard issue == nil else { return true }
        switch phase {
        case .connecting, .delayed: return wasShown
        case .off, .connected, .lost, .unreachable, .localNetworkDenied: return false
        }
    }

    /// The sentence under the title, naming the settings of the device as its board does.
    static func message(of issue: ConnectionIssue) -> String {
        guard issue.kind == .localNetworkDenied else { return issue.message }
        #if os(macOS)
        let settings = "System Settings"
        #else
        let settings = MagHopDevice.isPhone ? "iOS Settings" : "iPadOS Settings"
        #endif
        return "Allow Local Network access in \(settings) to reach this server, or choose another server."
    }

    /// The panel, refreshed every second for the countdown.
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            SetupPanelPage(isCard: isFirstSetup) {
                content(now: context.date)
            }
        }
        #if os(iOS)
        .navigationTitle(isFirstSetup ? "" : "Connection")
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .navigationBarBackButtonHidden(true)
    }

    /// The problem, the server and the actions, which scroll together.
    @ViewBuilder
    private func content(now: Date) -> some View {
        let issue = model.connectionIssue
        let actions = ConnectionOverviewView.endActions(
            for: issue?.kind == .localNetworkDenied ? .localNetworkDenied : .unreachable(retryAt: nil, reason: ""),
            isFirstSetup: isFirstSetup
        )
        if showsHeading {
            Text("Connection")
                .font(SetupPanelMetrics.headingFont)
                .padding(.top, -14)
                .padding(.bottom, 16)
        }
        SetupPanelHeader(
            title: issue?.title ?? model.overallLabel(now: now),
            message: issue.map(Self.message),
            systemImage: issue?.kind == .localNetworkDenied ? "lock" : "server.rack"
        )
        serverRow(issue?.server ?? model.serverToRepair, retry: issue?.retryDetail(now: now))
        recovery(actions.filter { $0 != .openChats }, canRetry: issue?.isTrying == false)
            .padding(.top, 18)
        if actions.contains(.openChats) {
            openChatsButton
                .padding(.top, 6)
        }
    }

    /// Whether the panel has its own title: the sheet of iPad has it in its bar.
    private var showsHeading: Bool {
        #if os(macOS)
        true
        #else
        isFirstSetup
        #endif
    }

    /// The name of the server over its address, with when the app tries again.
    private func serverRow(_ server: ServerEntry, retry: String?) -> some View {
        RowGroup {
            HStack(spacing: 12) {
                Image(systemName: "server.rack")
                    .foregroundStyle(MagHopThemedStyle.accent)
                    .accessibilityHidden(true)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        serverName(server)
                            .lineLimit(1)
                        Spacer(minLength: 12)
                        retryText(retry)
                            .lineLimit(1)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        serverName(server)
                        retryText(retry)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .font(SetupPanelMetrics.optionTitleFont)
            .padding(.horizontal, SetupPanelMetrics.optionInset)
            .padding(.vertical, SetupPanelMetrics.optionPadding)
            .accessibilityElement(children: .combine)
        }
        .multilineTextAlignment(.leading)
    }

    /// The name and the address; the address alone for a server without a name.
    private func serverName(_ server: ServerEntry) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(server.label)
            if server.label != server.address {
                Text(server.address)
                    .font(SetupPanelMetrics.optionDetailFont)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// When the app tries again.
    @ViewBuilder
    private func retryText(_ text: String?) -> some View {
        if let text {
            Text(text)
                .font(SetupPanelMetrics.optionDetailFont)
                .monospacedDigit()
        }
    }

    /// The two recovery actions: one under the other on iPad, side by side on the Mac with the default
    /// one on the trailing edge.
    @ViewBuilder
    private func recovery(_ actions: [ConnectionOverviewView.EndAction], canRetry: Bool) -> some View {
        #if os(macOS)
        HStack(spacing: 9) {
            ForEach(actions.reversed(), id: \.self) { action in
                button(action, isPrimary: action == actions.first, canRetry: canRetry)
            }
        }
        #else
        VStack(spacing: 8) {
            ForEach(actions, id: \.self) { action in
                button(action, isPrimary: action == actions.first, canRetry: canRetry)
            }
        }
        #endif
    }

    /// The button of an action.
    private func button(_ action: ConnectionOverviewView.EndAction, isPrimary: Bool, canRetry: Bool) -> some View {
        SetupPanelButton(title: ConnectionOverviewView.title(of: action), isPrimary: isPrimary, layout: .panelAction) {
            switch action {
            case .editServer: editServer()
            case .chooseAnotherServer: chooseServer()
            case .openSystemSettings: SystemSettingsLink.localNetwork.open()
            default: Task { await model.retryConnection() }
            }
        }
        .keyboardShortcut(isPrimary ? .defaultAction : nil)
        // More presses would only cut a running attempt short.
        .disabled(action == .tryAgain && !canRetry)
    }

    /// The quiet way out of the first setup, on a line of its own.
    private var openChatsButton: some View {
        #if os(macOS)
        Button(action: openChats) {
            Text("Open chats")
                .font(SetupPanelMetrics.buttonFont)
                .foregroundStyle(MagHopThemedStyle.accent)
                .padding(.horizontal, 14)
                .frame(minHeight: SetupPanelMetrics.buttonHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        #else
        MagHopSecondaryButton(title: "Open chats", action: openChats)
        #endif
    }
}

/// Choose another server, after the first setup (`mvp-serverChoice`): Prometheus One takes the place of
/// the server that failed, or Continue opens the form with that server's values. Every other server, the
/// radio and the notification choices stay.
struct ChooseServerView: View {
    let model: MessengerModel
    /// Opens the form of the server.
    let editServer: () -> Void
    /// Called when Prometheus One was saved.
    let saved: () -> Void

    @ViewState private var choice: FirstServerChoice
    @ViewState private var isSaving = false
    /// The server that failed.
    @ViewState private var serverID: UUID
    @Environment(\.dismiss) private var dismiss

    /// Creates the screen; Prometheus One is selected unless it is the server that failed.
    init(model: MessengerModel, editServer: @escaping () -> Void, saved: @escaping () -> Void) {
        self.model = model
        self.editServer = editServer
        self.saved = saved
        let server = model.serverToRepair
        _serverID = ViewState(initialValue: server.id)
        _choice = ViewState(initialValue: server.address == DefaultServer.address ? .custom : .defaultServer)
    }

    /// The two options and the primary action.
    var body: some View {
        SettingsStepScreen(
            heading: "Connection",
            title: "Choose a server",
            message: "If you’re not sure, use Prometheus One.",
            leading: .symbol("globe"),
            primary: (title: LocalizedStringKey(choice.actionTitle), isEnabled: !isSaving, action: proceed)
        ) {
            ServerChoiceGroup(selection: $choice)
        }
        .magHopNavigationTitle()
    }

    /// Continue opens the form; Connect saves Prometheus One and connects to it.
    private func proceed() {
        guard choice == .defaultServer else { return editServer() }
        guard !isSaving else { return }
        isSaving = true
        Task {
            if await ServersModel(model: model).useDefaultServer(insteadOf: serverID).isSaved { saved() }
            isSaving = false
        }
    }
}
