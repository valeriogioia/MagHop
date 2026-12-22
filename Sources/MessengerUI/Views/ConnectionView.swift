// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import RNSKit
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// The connection screen (`mvp-link-*` and `mvp-offline-details-*` boards): a stable
/// "Connection" title, the status with a colored dot and its text, every saved server with its
/// own status, the relay for offline delivery, then by state the active peers and the last
/// announce, the retry notice with its countdown, or the recovery for a server that was never
/// reached or a blocked local network. Chats stay reachable in every state.
///
/// The boards show one server. With several, the server rows reuse Settings → Servers
/// (`mvp-svList`) and each notice names its server; that layout is built from the design
/// system, pending design review.
///
/// In a Mac Settings pane, and in the Connection sheet of the Mac, it follows the `connection`
/// board of design/macos/network.js on the Mac Settings grid.
struct ConnectionOverviewView: View {
    /// The active theme, for the list avatar size.
    @Environment(\.magHopTheme) private var theme
    @Environment(\.magHopSettingsPane) private var settingsPane

    @Bindable var model: MessengerModel
    /// Leaves for the chat list.
    let openChats: () -> Void
    /// Opens the server form.
    let editServer: () -> Void
    /// Opens the conversation with an active peer.
    var openPeer: ((Data) -> Void)?
    /// Whether the Mac layout ends with Disconnect and Open chats; false in the sheet, whose
    /// Done goes back to the chats and whose bar has Disconnect.
    private let offersOpenChats: Bool

    @ViewState private var servers: ServersModel
    @Environment(\.openURL) private var openURL

    /// Creates the screen for the app model.
    ///
    /// - Parameters:
    ///   - model: The app model.
    ///   - openChats: Leaves for the chat list.
    ///   - editServer: Opens the server form.
    ///   - openPeer: Opens the conversation with an active peer.
    ///   - offersOpenChats: Whether the Mac layout ends with Disconnect and Open chats.
    init(
        model: MessengerModel,
        openChats: @escaping () -> Void,
        editServer: @escaping () -> Void,
        openPeer: ((Data) -> Void)? = nil,
        offersOpenChats: Bool = true
    ) {
        _model = Bindable(model)
        self.openChats = openChats
        self.editServer = editServer
        self.openPeer = openPeer
        self.offersOpenChats = offersOpenChats
        _servers = ViewState(initialValue: ServersModel(model: model))
    }

    /// The screen, refreshed every second for the countdown and the announce times.
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            #if os(macOS)
            if settingsPane {
                paneContent(now: context.date)
            } else {
                content(now: context.date)
            }
            #else
            content(now: context.date)
            #endif
        }
    }

    /// The screen at a given time.
    private func content(now: Date) -> some View {
        let phase = model.connectionPhase
        return ScrollView {
            VStack(alignment: .leading, spacing: MagHopStyle.groupGap) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Connection")
                        .font(.largeTitle.bold())
                        .accessibilityAddTraits(.isHeader)
                    StatusLabel(tone: MagHopTone(phase), text: phase.label(now: now))
                    if let summary = serversSummary(phase: phase, now: now) {
                        Text(summary)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    AnnounceReceiptLine(model: model, now: now)
                }

                serversSection(now: now)

                relaySection(now: now)

                notice(for: phase, now: now)

                switch phase {
                case .connected, .connecting, .delayed, .lost, .off:
                    peersSection(phase: phase, now: now)
                    lastAnnounceSection(now: now)
                case .unreachable, .localNetworkDenied:
                    EmptyView()
                }

                if let error = model.storageError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(MagHopTone.badText)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, MagHopStyle.screenInset)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .background(MagHopSurface.background.ignoresSafeArea())
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                ConnectionActionsMenu(model: model)
            }
        }
        .safeAreaInset(edge: .bottom) {
            actions(for: phase)
                .padding(.horizontal, MagHopStyle.screenInset)
                .padding(.vertical, 8)
                .background(MagHopSurface.background.opacity(0.94))
        }
    }

    /// "Messaging": the Offline delivery row, which opens the relay choice (`mvp-offline-relay-*`):
    /// "Automatic · North Ridge", "Specific relay · Home Relay", or the chosen relay's problem.
    private func relaySection(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            SectionTitle(text: "Messaging")
            RowGroup {
                NavigationLink(value: MainRoute.offlineDelivery) {
                    CardRow(
                        systemImage: "tray", title: "Offline delivery",
                        subtitle: model.offlineDeliverySummary(now: now), showsChevron: true
                    )
                }
                .buttonStyle(.plain)
                .accessibilityHint("Shows and changes the relay for offline messages")
            }
        }
    }

    /// "Connected to 2 of 3 servers · 5 active peers" when more than one server is in use; nil
    /// with one server. Built from the design system for several servers, pending design
    /// review.
    private func serversSummary(phase: ConnectionPhase, now: Date) -> String? {
        let (connected, total) = model.connectedServerCount
        guard total > 1 else { return nil }
        let summary = "Connected to \(connected) of \(total) servers"
        guard phase == .connected else { return summary }
        let count = servers.activePeers(now: now).count
        return "\(summary) · \(ServerStatus.peerCountText(count))"
    }

    /// "Servers": every saved server in the saved order, with its status and the active peers
    /// or retry schedule, each opening its detail; then Add server, as in Settings → Servers.
    /// With one server the heading is left out, as on the boards.
    private func serversSection(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            if servers.namesServers {
                SectionTitle(text: "Servers")
            }
            RowGroup {
                ForEach(Array(servers.servers.enumerated()), id: \.element.id) { index, server in
                    if index > 0 {
                        Divider().padding(.leading, 56)
                    }
                    NavigationLink {
                        ServerDetailView(servers: servers, serverID: server.id)
                    } label: {
                        ServerRow(
                            server: server,
                            status: servers.status(of: server.id),
                            activePeerCount: servers.activePeerCount(on: server.id, now: now),
                            now: now
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Shows the server's details")
                }
            }
            RowGroup {
                NavigationLink {
                    ServerFormView(servers: servers, mode: .add)
                } label: {
                    CardRow(systemImage: "plus.circle", title: "Add server", showsChevron: true)
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// The notices of problems: the retry countdown, the first-attempt failure, or the blocked
    /// local network. With one server, the notice of the overall phase; with several, one per
    /// affected server, each starting with the server's name.
    @ViewBuilder
    private func notice(for phase: ConnectionPhase, now: Date) -> some View {
        if servers.namesServers {
            ForEach(servers.notices(now: now)) { notice in
                callout(kind: notice.kind, text: notice.text)
            }
        } else {
            switch phase {
            case .delayed(_, let reason):
                // A public hub that waits on purpose: the status counts down, this says why.
                callout(kind: .retry, text: ConnectionPhase.shortReason(reason))
            case .lost(let retryAt, let reason):
                callout(kind: .retry, text: Self.retryText(reason: reason, retryAt: retryAt, now: now))
            case .unreachable(let retryAt, let reason) where phase.isGuardWait:
                // Paused or blocked, not a server that did not respond.
                callout(kind: .retry, text: Self.retryText(reason: reason, retryAt: retryAt, now: now))
            case .unreachable:
                callout(kind: .unreachable, text: ConnectionPhase.unreachableNotice)
            case .localNetworkDenied:
                callout(kind: .localNetworkDenied, text: ConnectionPhase.localNetworkNotice)
            case .connected, .connecting, .off:
                EmptyView()
            }
        }
    }

    /// The callout of one kind of problem.
    private func callout(kind: ServerNotice.Kind, text: String) -> CalloutBox {
        switch kind {
        case .retry:
            return CalloutBox(systemImage: "clock", text: text, tone: .warning)
        case .unreachable:
            return CalloutBox(systemImage: "exclamationmark.triangle", text: text)
        case .localNetworkDenied:
            return CalloutBox(systemImage: "wifi", text: text)
        }
    }

    /// The short reason and the countdown, for example
    /// `The server stopped responding. Retrying in 8 s.`
    static func retryText(reason: String, retryAt: Date?, now: Date) -> String {
        ConnectionPhase.retryText(reason: reason, retryAt: retryAt, now: now)
    }

    /// "Active peers · N" with the peers heard in the last 30 minutes, or an empty state.
    private func peersSection(phase: ConnectionPhase, now: Date) -> some View {
        let active = phase == .connected ? servers.activePeers(now: now) : []
        return VStack(alignment: .leading, spacing: 7) {
            SectionTitle(text: "Active peers · \(active.count)")
            RowGroup {
                if active.isEmpty {
                    if phase == .connected {
                        EmptyStateView(
                            systemImage: "point.3.connected.trianglepath.dotted",
                            title: "No active peers",
                            message: "Listening for announces. You can still message a known address."
                        )
                    } else {
                        VStack(spacing: 6) {
                            Text("No recent peers")
                                .font(.title3.bold())
                            Text("Peers appear here after they announce.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 22)
                        .padding(.horizontal, 16)
                        .accessibilityElement(children: .combine)
                    }
                }
                ForEach(Array(active.enumerated()), id: \.element.id) { index, peer in
                    if index > 0 {
                        Divider().padding(.leading, 72)
                    }
                    Button {
                        openPeer?(peer.destination)
                    } label: {
                        HStack(spacing: 14) {
                            PeerAvatar(peer: peer, size: theme.listAvatarSize)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(Formatting.peerName(peer))
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(2)
                                Text(
                                    (servers.lastHeard(peer.destination) ?? peer.lastHeard)
                                        .map { Formatting.heardAgo($0, now: now) } ?? "Never heard"
                                )
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .frame(minHeight: 62)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(openPeer == nil)
                    .accessibilityElement(children: .combine)
                    .accessibilityHint("Opens the conversation")
                }
            }
        }
    }

    /// "Last announce received" with the time of the latest announce of any peer.
    private func lastAnnounceSection(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            SectionTitle(text: "Last announce")
            RowGroup {
                CardRow(
                    systemImage: "clock",
                    title: "Last announce received",
                    subtitle: model.lastAnnounceAt.map { Formatting.heardAgo($0, now: now) } ?? "None yet"
                )
            }
        }
    }

    /// The primary action of the state and, when there is one, a quiet second action.
    @ViewBuilder
    private func actions(for phase: ConnectionPhase) -> some View {
        VStack(spacing: 4) {
            switch phase {
            case .connected, .connecting, .delayed:
                MagHopPrimaryButton(title: "Open chats", action: openChats)
            case .off:
                MagHopPrimaryButton(title: "Connect") {
                    Task { await model.connect() }
                }
                MagHopSecondaryButton(title: "Open chats", action: openChats)
            case .lost:
                MagHopPrimaryButton(title: "Retry now") {
                    Task { await model.retryConnection() }
                }
                MagHopSecondaryButton(title: "Open chats", action: openChats)
            case .unreachable:
                MagHopPrimaryButton(title: phase.isGuardWait ? "Retry now" : "Try again") {
                    Task { await model.retryConnection() }
                }
                MagHopSecondaryButton(title: "Edit server", action: editServer)
            case .localNetworkDenied:
                MagHopPrimaryButton(title: SystemSettingsLink.buttonTitle, action: openSystemSettings)
                MagHopSecondaryButton(title: "Choose another server", action: editServer)
            }
        }
    }

    /// Opens the app's page in iOS Settings (System Settings → Privacy & Security → Local Network
    /// on the Mac), where Local Network can be turned on. The app
    /// checks again when it returns to the foreground.
    private func openSystemSettings() {
        SystemSettingsLink.localNetwork.open()
    }

    #if os(macOS)
    // MARK: - Mac Settings pane

    /// The Mac pane at a given time: the state with Announce now, its notice with the recovery,
    /// the servers, the offline delivery and the activity log, the active peers, and Disconnect
    /// with Open chats. The recovery stays with its notice, above lists of any length.
    private func paneContent(now: Date) -> some View {
        let phase = model.connectionPhase
        return SettingsPaneScroll(title: "Connection") {
            VStack(alignment: .leading, spacing: 14) {
                paneHero(phase: phase, now: now)
                notice(for: phase, now: now)
                if let recovery = paneRecovery(for: phase) {
                    HStack(spacing: 8) {
                        Spacer(minLength: 0)
                        recovery
                    }
                }
                if let error = model.storageError {
                    SettingsPaneError(text: error)
                }
            }
            paneServers(now: now)
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(text: "Delivery and diagnostics")
                RowGroup {
                    NavigationLink(value: MainRoute.offlineDelivery) {
                        CardRow(
                            systemImage: "tray", title: "Offline delivery",
                            subtitle: model.offlineDeliverySummary(now: now), showsChevron: true
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Shows and changes the relay for offline messages")
                    Divider().magHopGroupDividerInsets(leading: 56)
                    NavigationLink(value: MainRoute.activityLog) {
                        CardRow(systemImage: "waveform.path.ecg", title: "Activity log", showsChevron: true)
                    }
                    .buttonStyle(.plain)
                }
            }
            switch phase {
            case .connected, .connecting, .delayed, .lost, .off:
                panePeers(phase: phase, now: now)
            case .unreachable, .localNetworkDenied:
                EmptyView()
            }
            if offersOpenChats {
                paneEndActions(for: phase)
            }
        }
        .toolbar {
            // In the sheet Done goes back to the chats, and Disconnect sits beside it as on the
            // board.
            if !offersOpenChats && phase != .off {
                ToolbarItem(placement: .cancellationAction) {
                    paneDisconnectButton
                }
            }
        }
    }

    /// The state (`.net-face`): the network symbol in the tint of a problem, the status with how
    /// many servers are connected, and Announce now, which reads "Announce requested." for a
    /// moment after a click.
    private func paneHero(phase: ConnectionPhase, now: Date) -> some View {
        let requested = model.showsAnnounceReceipt(now: now)
        let tint: Color? = switch MagHopTone(phase) {
        case .warning: MagHopTone.warningText
        case .bad: MagHopTone.badText
        case .good, .progress, .neutral: nil
        }
        return HStack(spacing: 12) {
            MacSettingsHero(
                systemImage: "point.3.connected.trianglepath.dotted",
                title: phase.label(now: now),
                subtitle: paneSummary(phase: phase),
                tint: tint
            )
            Button(requested ? "Announce requested." : "Announce now") {
                Task { await model.announceNow() }
            }
            .buttonStyle(.macPanel(.plain))
            .disabled(!model.canAnnounce || requested)
            .fixedSize()
            .help("Broadcast your address and public name.")
        }
    }

    /// "1 server connected" or "1 of 2 servers connected"; without a connection to a single
    /// server, why Announce now is off.
    private func paneSummary(phase: ConnectionPhase) -> String {
        let (connected, total) = model.connectedServerCount
        if total > 1 {
            return "\(connected) of \(total) servers connected"
        }
        return phase == .connected ? "1 server connected" : "Connect to announce."
    }

    /// The recovery of a problem, or Connect while disconnected; nil when nothing is wrong.
    private func paneRecovery(for phase: ConnectionPhase) -> ScreenActions? {
        let retry = { () -> Void in Task { await model.retryConnection() } }
        switch phase {
        case .connected, .connecting, .delayed:
            return nil
        case .off:
            return ScreenActions(primary: ScreenAction(title: "Connect") { Task { await model.connect() } })
        case .lost:
            return ScreenActions(primary: ScreenAction(title: "Retry now", action: retry))
        case .unreachable:
            return ScreenActions(
                primary: ScreenAction(title: phase.isGuardWait ? "Retry now" : "Try again", action: retry),
                secondary: ScreenAction(title: "Edit server", action: editServer)
            )
        case .localNetworkDenied:
            return ScreenActions(
                primary: ScreenAction(title: SystemSettingsLink.buttonTitle, action: openSystemSettings),
                secondary: ScreenAction(title: "Choose another server", action: editServer)
            )
        }
    }

    /// Disconnect while the connection is on, and Open chats, which is the primary action
    /// unless a recovery is.
    private func paneEndActions(for phase: ConnectionPhase) -> some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            if phase != .off {
                paneDisconnectButton
                    .buttonStyle(.macPanel(.plain))
            }
            Button("Open chats", action: openChats)
                .buttonStyle(.macPanel(paneRecovery(for: phase) == nil ? .main : .plain))
        }
    }

    /// Disconnect, or Disconnect all with several servers.
    private var paneDisconnectButton: some View {
        Button(servers.namesServers ? "Disconnect all" : "Disconnect") {
            Task {
                await servers.disconnectAll()
                AccessibilityNotification.Announcement("Disconnected").post()
            }
        }
        .accessibilityHint("Your chats and contacts stay on this device")
    }

    /// "Servers": every saved server with its status, each opening its details, then Add
    /// server in the same group.
    private func paneServers(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: "Servers")
            RowGroup {
                ForEach(servers.servers) { server in
                    NavigationLink {
                        ServerDetailView(servers: servers, serverID: server.id)
                            .macPushedPane()
                    } label: {
                        ServerRow(
                            server: server,
                            status: servers.status(of: server.id),
                            activePeerCount: servers.activePeerCount(on: server.id, now: now),
                            now: now
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Shows the server's details")
                    Divider().magHopGroupDividerInsets(leading: 56)
                }
                NavigationLink {
                    ServerFormView(servers: servers, mode: .add)
                        .macPushedPane()
                } label: {
                    CardRow(systemImage: "plus", title: "Add server", showsChevron: true)
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// "Active peers · N" with the peers heard in the last 30 minutes, each opening its chat,
    /// or why there are none, and when the last announce arrived. The board has no peers: the
    /// rows follow the `blocked` board's.
    private func panePeers(phase: ConnectionPhase, now: Date) -> some View {
        let active = phase == .connected ? servers.activePeers(now: now) : []
        return VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: "Active peers · \(active.count)")
            RowGroup(isLazy: active.count > 50) {
                if active.isEmpty {
                    CardRow(
                        systemImage: nil,
                        title: phase == .connected ? "No active peers" : "No recent peers",
                        subtitle: phase == .connected
                            ? "Listening for announces. You can still message a known address."
                            : "Peers appear here after they announce."
                    )
                }
                ForEach(Array(active.enumerated()), id: \.element.id) { index, peer in
                    if index > 0 {
                        Divider().magHopGroupDividerInsets(leading: 72)
                    }
                    Button {
                        openPeer?(peer.destination)
                    } label: {
                        panePeerRow(peer, now: now)
                    }
                    .buttonStyle(.plain)
                    .disabled(openPeer == nil)
                    .accessibilityHint("Opens the conversation")
                }
            }
            Text("Last announce received: \(model.lastAnnounceAt.map { Formatting.heardAgo($0, now: now) } ?? "None yet")")
                .magHopSettingsNote()
        }
    }

    /// One active peer: the 30 pt avatar, the name and when it was heard.
    private func panePeerRow(_ peer: StoredPeer, now: Date) -> some View {
        HStack(spacing: 10) {
            PeerAvatar(peer: peer, size: 30)
            Text(Formatting.peerName(peer))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Text((servers.lastHeard(peer.destination) ?? peer.lastHeard).map { Formatting.heardAgo($0, now: now) } ?? "Never heard")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .magHopGroupRowInsets(minHeight: 52)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
    #endif
}
