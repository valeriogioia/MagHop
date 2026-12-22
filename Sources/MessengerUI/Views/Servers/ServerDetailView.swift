// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// One server: its status, address, last announce heard, and active peers, with Connect or
/// Disconnect, Edit, and Remove (confirmed). The last server cannot be removed, only
/// disconnected, and the screen says so.
///
/// No mockup yet: built from the Connection screen. Needs a design review. In a Mac Settings
/// pane it follows the server details of design/macos/network.js, which count the active peers
/// (Connection lists them) and offer Remove server… only while another server is saved.
struct ServerDetailView: View {
    /// The active theme, for the list avatar size.
    @Environment(\.magHopTheme) private var theme

    let servers: ServersModel
    let serverID: UUID

    @ViewState private var confirmsRemoval = false
    /// Whether the Mac panel asks Remove server?.
    @ViewState private var confirmsPaneRemoval = false
    @ViewState private var errorMessage: String?
    @ViewState private var isWorking = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The screen, refreshed every second for the announce times, or a note once the server
    /// was removed.
    var body: some View {
        Group {
            if let server = servers.server(serverID) {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    #if os(macOS)
                    if settingsPane {
                        paneContent(server: server, now: context.date)
                    } else {
                        content(server: server, now: context.date)
                    }
                    #else
                    content(server: server, now: context.date)
                    #endif
                }
            } else if settingsPane {
                SettingsPaneScroll(title: "Server details", note: "This server is no longer in your list.") {
                    EmptyView()
                }
            } else {
                EmptyStateView(
                    systemImage: "globe",
                    title: "Server removed",
                    message: "This server is no longer in your list."
                )
                .frame(maxHeight: .infinity)
                .background(MagHopSurface.background.ignoresSafeArea())
            }
        }
        .magHopNavigationTitle()
    }

    /// The screen at a given time.
    private func content(server: ServerEntry, now: Date) -> some View {
        let status = servers.status(of: server.id)
        return ScrollView {
            VStack(alignment: .leading, spacing: MagHopStyle.groupGap) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(server.label)
                        .font(.largeTitle.bold())
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    StatusLabel(tone: MagHopTone(status), text: status.label(now: now))
                }

                notice(for: status)

                RowGroup {
                    CardRow(systemImage: server.isLocalNetwork ? "wifi" : "globe", title: "Address", subtitle: server.address)
                    Divider().padding(.leading, 56)
                    CardRow(
                        systemImage: "clock",
                        title: "Last announce heard",
                        subtitle: servers.lastAnnounce(on: server.id).map { Formatting.heardAgo($0, now: now) } ?? "None yet"
                    )
                }

                peersSection(server: server, status: status, now: now)

                manageSection(server: server)

                if let errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle")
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
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 4) {
                connectionAction(status: status)
            }
            .padding(.horizontal, MagHopStyle.screenInset)
            .padding(.vertical, 8)
            .background(MagHopSurface.background.opacity(0.94))
        }
        .confirmationDialog(
            "Remove \(server.label)?",
            isPresented: $confirmsRemoval,
            titleVisibility: .visible
        ) {
            Button("Remove server", role: .destructive) {
                remove()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("MagHop stops using this server. Your chats and contacts stay on this device.")
        }
    }

    #if os(macOS)
    /// The Mac Settings pane at a given time: the server with its status, the notice of a
    /// problem, what the network shows, and the actions.
    private func paneContent(server: ServerEntry, now: Date) -> some View {
        let status = servers.status(of: server.id)
        return SettingsPaneScroll(title: "Server details") {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    MacSettingsHero(
                        systemImage: server.isLocalNetwork ? "wifi" : "globe",
                        title: server.label,
                        subtitle: server.address
                    )
                    StatusLabel(tone: MagHopTone(status), text: status.label(now: now), font: .system(size: 12))
                        .fixedSize()
                }
                notice(for: status)
            }
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(text: "Network")
                RowGroup {
                    CardRow(
                        systemImage: "person.2",
                        title: "Active peers",
                        value: status.isConnected ? String(servers.activePeerCount(on: server.id, now: now)) : "—"
                    )
                    Divider().magHopGroupDividerInsets(leading: 56)
                    CardRow(
                        systemImage: "clock",
                        title: "Last announce received",
                        value: servers.lastAnnounce(on: server.id).map { Formatting.heardAgo($0, now: now) } ?? "None yet"
                    )
                }
                if !servers.canRemoveServers {
                    Text("This is your only server. You can disconnect it, but you can’t remove it.")
                        .magHopSettingsNote()
                }
            }
            if let errorMessage {
                SettingsPaneError(text: errorMessage)
            }
            paneActions(server: server, status: status)
        }
        .sheet(isPresented: $confirmsPaneRemoval) {
            MacRemoveServerSheet(name: server.label, remove: remove) { confirmsPaneRemoval = false }
        }
    }

    /// Remove server… on the leading edge; Edit server, Disconnect, and Connect or Retry now on
    /// the trailing one. Retry now reads "Connecting…" while its attempt runs.
    private func paneActions(server: ServerEntry, status: ServerStatus) -> some View {
        let retrying = servers.isRetrying(serverID)
        return HStack(spacing: 8) {
            if servers.canRemoveServers {
                Button("Remove server…", role: .destructive) { confirmsPaneRemoval = true }
                    .buttonStyle(.macPanel(.dangerLink))
                    .disabled(isWorking)
            }
            Spacer(minLength: 0)
            NavigationLink {
                ServerFormView(servers: servers, mode: .edit(server.id))
                    .environment(\.magHopSettingsPushed, true)
            } label: {
                Text("Edit server")
            }
            .buttonStyle(.macPanel(.plain))
            if status == .disconnected {
                Button("Connect", action: connect)
                    .buttonStyle(.macPanel(.main))
                    .disabled(isWorking)
            } else {
                Button("Disconnect", action: disconnect)
                    .buttonStyle(.macPanel(.plain))
                    .disabled(isWorking)
                    .accessibilityHint("Your chats and contacts stay on this device")
                if status.offersRetry || retrying {
                    Button(retrying ? "Connecting…" : "Retry now", action: retry)
                        .buttonStyle(.macPanel(.main))
                        .disabled(retrying || isWorking)
                        .accessibilityHint("Tries this server once now")
                }
            }
        }
    }
    #endif

    /// The notice of a problem with the server's connection.
    @ViewBuilder
    private func notice(for status: ServerStatus) -> some View {
        switch status {
        case .connection(.delayed(_, let reason)):
            // A public hub that waits on purpose: why, in the amber style of the guard waits.
            CalloutBox(systemImage: "clock", text: ConnectionPhase.shortReason(reason), tone: .warning)
        case .connection(.lost(_, let reason)), .connection(.unreachable(_, let reason)):
            CalloutBox(systemImage: "exclamationmark.triangle", text: ConnectionPhase.shortReason(reason), tone: .warning)
        case .connection(.localNetworkDenied):
            CalloutBox(systemImage: "wifi", text: ServerDetailText.localNetwork)
        case .connection, .disconnected:
            EmptyView()
        }
    }

    /// "Active peers · N": the peers heard through this server recently.
    private func peersSection(server: ServerEntry, status: ServerStatus, now: Date) -> some View {
        let peers = servers.activePeers(on: server.id, now: now)
        return VStack(alignment: .leading, spacing: 7) {
            SectionTitle(text: "Active peers · \(peers.count)")
            RowGroup {
                if peers.isEmpty {
                    Text(status.isActive ? "Peers heard through this server appear here." : "Connect to this server to hear peers.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 18)
                }
                ForEach(Array(peers.enumerated()), id: \.element.id) { index, peer in
                    if index > 0 {
                        Divider().padding(.leading, 72)
                    }
                    HStack(spacing: 14) {
                        PeerAvatar(peer: peer, size: theme.listAvatarSize)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(Formatting.peerName(peer))
                                .font(.body.weight(.semibold))
                                .lineLimit(2)
                            Text(peer.lastHeard.map { Formatting.heardAgo($0, now: now) } ?? "Never heard")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .frame(minHeight: 62)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    /// Edit and Remove; Remove is unavailable for the last server, with the reason.
    private func manageSection(server: ServerEntry) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            RowGroup {
                NavigationLink {
                    ServerFormView(servers: servers, mode: .edit(server.id))
                } label: {
                    CardRow(systemImage: "pencil", title: "Edit server", showsChevron: true)
                }
                .buttonStyle(.plain)
                Divider().padding(.leading, 16)
                Button {
                    confirmsRemoval = true
                } label: {
                    Text("Remove server")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(servers.canRemoveServers ? MagHopStyle.error : Color.secondary)
                        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                        .padding(.horizontal, 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!servers.canRemoveServers || isWorking)
            }
            if !servers.canRemoveServers {
                Text("This is your only server. You can disconnect it, but you can't remove it.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 4)
            }
        }
    }

    /// Connect for a server that is off, Disconnect for one that is on, with "Retry now" above
    /// it while the server fails, is paused, or is blocked. After a tap the button reads
    /// "Connecting…" and stays disabled until the attempt ends, so taps in a row cannot open
    /// several short sessions toward the hub. No mockup covers it: built from the Connection
    /// screen's actions.
    @ViewBuilder
    private func connectionAction(status: ServerStatus) -> some View {
        let retrying = servers.isRetrying(serverID)
        if status != .disconnected, status.offersRetry || retrying {
            MagHopPrimaryButton(title: retrying ? "Connecting…" : "Retry now", action: retry)
            .disabled(retrying || isWorking)
            .accessibilityHint("Tries this server once now")
        }
        if status == .disconnected {
            MagHopPrimaryButton(title: "Connect", action: connect)
            .disabled(isWorking)
        } else {
            MagHopSecondaryButton(title: "Disconnect", action: disconnect)
            .disabled(isWorking)
            .accessibilityHint("Your chats and contacts stay on this device")
        }
    }

    /// Retry now: one attempt on this server.
    private func retry() {
        Task { await servers.retry(serverID) }
    }

    /// Turns this server on.
    private func connect() {
        run { await servers.connect(serverID) }
    }

    /// Turns this server off and announces it.
    private func disconnect() {
        run {
            await servers.disconnect(serverID)
            AccessibilityNotification.Announcement("Disconnected").post()
        }
    }

    /// Runs an action once at a time.
    private func run(_ action: @escaping @MainActor () async -> Void) {
        guard !isWorking else { return }
        isWorking = true
        errorMessage = nil
        Task {
            await action()
            isWorking = false
        }
    }

    /// Removes the server after confirmation and goes back to the list.
    private func remove() {
        guard !isWorking else { return }
        isWorking = true
        errorMessage = nil
        Task {
            let result = await servers.remove(serverID)
            isWorking = false
            switch result {
            case .saved:
                AccessibilityNotification.Announcement("Server removed.").post()
                dismiss()
            case .failed(let message):
                errorMessage = message
            }
        }
    }
}

/// The texts of the server detail.
enum ServerDetailText {
    /// The callout of a server blocked by local network access.
    static var localNetwork: String {
        #if os(macOS)
        "Allow Local Network for MagHop in System Settings → Privacy & Security to reach this server."
        #else
        "Allow Local Network in iOS Settings to reach this server."
        #endif
    }
}
