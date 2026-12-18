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
struct ConnectionOverviewView: View {
    /// The active theme, for the list avatar size.
    @Environment(\.magHopTheme) private var theme

    @Bindable var model: MessengerModel
    /// Leaves for the chat list.
    let openChats: () -> Void
    /// Opens the server form.
    let editServer: () -> Void
    /// Opens the conversation with an active peer.
    var openPeer: ((Data) -> Void)?

    @ViewState private var servers: ServersModel
    @Environment(\.openURL) private var openURL

    /// Creates the screen for the app model.
    ///
    /// - Parameters:
    ///   - model: The app model.
    ///   - openChats: Leaves for the chat list.
    ///   - editServer: Opens the server form.
    ///   - openPeer: Opens the conversation with an active peer.
    init(
        model: MessengerModel,
        openChats: @escaping () -> Void,
        editServer: @escaping () -> Void,
        openPeer: ((Data) -> Void)? = nil
    ) {
        _model = Bindable(model)
        self.openChats = openChats
        self.editServer = editServer
        self.openPeer = openPeer
        _servers = ViewState(initialValue: ServersModel(model: model))
    }

    /// The screen, refreshed every second for the countdown and the announce times.
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            content(now: context.date)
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
                MagHopPrimaryButton(title: "Open Settings", action: openSystemSettings)
                MagHopSecondaryButton(title: "Choose another server", action: editServer)
            }
        }
    }

    /// Opens the app's page in iOS Settings, where Local Network can be turned on. The app
    /// checks again when it returns to the foreground.
    private func openSystemSettings() {
        #if canImport(UIKit)
        if let url = URL(string: UIApplication.openSettingsURLString) {
            openURL(url)
        }
        #endif
    }
}
