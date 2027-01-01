// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// One server: its status, address, last announce heard, and active peers, with Connect or
/// Disconnect, Edit, and Remove (confirmed). The last server cannot be removed, only
/// disconnected, and the screen says so.
///
/// The people heard through it follow `mvp-peer-rows` and the `peer-server` boards, with what a
/// row opens (see `ActivePeerChoiceView`). In a Mac Settings pane it follows the server details
/// of design/macos/network.js, which offer Remove server… only while another server is saved.
struct ServerDetailView: View {
    let servers: ServersModel
    let serverID: UUID
    /// The screen that Back names below the fold of iPhone Duo.
    private let parent: String

    /// What a row of the active peers opens.
    @ViewState private var peers: ActivePeerActionsModel
    /// The search of the active peers of this server.
    @ViewState private var search: ActivePeerSearchModel
    /// The search field or the active peer with the keyboard focus.
    @FocusState private var focusedPeer: ActivePeerFocus?
    /// Where VoiceOver returns to when the choice of a peer closes.
    @AccessibilityFocusState private var spokenPeer: ActivePeerFocus?
    /// The active peer that the arrows reached from the search field.
    @ViewState private var markedPeer: ActivePeerFocus?

    @ViewState private var confirmsRemoval = false
    /// Whether Remove last server? is open, which a saved radio allows.
    @ViewState private var confirmsLastRemoval = false
    /// Whether the Mac panel asks Remove server?.
    @ViewState private var confirmsPaneRemoval = false
    @ViewState private var errorMessage: String?
    @ViewState private var isWorking = false
    /// When Disconnect last took the place of Connect, or in the Mac pane of "Connecting…".
    @ViewState private var disconnectMoved: Date?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.magHopSettingsPane) private var settingsPane
    /// How the list shares iPhone Duo with the choice of a peer; nil on every other device.
    @Environment(\.activePeerSplit) private var split

    /// Creates the details of a server, opened from the screen named `parent`.
    init(servers: ServersModel, serverID: UUID, parent: String = "Servers") {
        self.servers = servers
        self.serverID = serverID
        self.parent = parent
        _peers = ViewState(initialValue: ActivePeerActionsModel(contacts: .shared(for: servers.model), server: serverID))
        _search = ViewState(initialValue: ActivePeerSearchModel(contacts: .shared(for: servers.model), server: serverID))
    }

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
        #if DEBUG
        .task {
            guard RadioBoard.confirmsRemoval, servers.server(serverID) != nil else { return }
            // Once the radio of the board has its state, which the question tells.
            try? await Task.sleep(for: .seconds(3))
            if settingsPane { confirmsPaneRemoval = true } else { confirmsLastRemoval = true }
        }
        #endif
        .onChange(of: disconnectStandsLast) { _, isLast in
            if isLast { disconnectMoved = .now }
        }
        .activePeerChoice(peers, focus: peerFocus, search: search)
    }

    /// The screen at a given time.
    private func content(server: ServerEntry, now: Date) -> some View {
        let status = servers.status(of: server.id)
        let isSeated = split?.isSeated == true
        // Beside the choice on iPhone Duo the search has its title over the list, not in the bar,
        // which spans both panes.
        let hasOwnHeader = isSeated || (split != nil && search.isPinned)
        // On iPhone the groups sit closer, so that four peers leave Remove server… in sight.
        return ActivePeerSearchScreen(
            title: server.label, search: search, peers: peers, focus: peerFocus, now: now,
            spacing: MagHopDevice.isPhone ? 14 : MagHopStyle.groupGap,
            margins: (top: isSeated ? 0 : MagHopDevice.isPhone ? 4 : 12, bottom: 16)
        ) {
            if !isSeated {
                VStack(alignment: .leading, spacing: 8) {
                    Text(server.label)
                        .font(.largeTitle.bold())
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityFocused($spokenPeer, equals: .screen)
                    StatusLabel(tone: MagHopTone(status), text: status.label(now: now))
                }
            }
            notice(for: status)
            // Below the fold of iPhone Duo the people come first (`peer-seated`).
            if !isSeated {
                addressSection(server: server, now: now)
            }
        } below: {
            if isSeated {
                addressSection(server: server, now: now)
            }
            manageSection(server: server)
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(MagHopTone.badText)
            }
            // The half below the fold is too low for actions that stay in place.
            if isSeated {
                connectionAction(status: status)
            }
        }
        #if DEBUG
        .defaultScrollAnchor(ActivePeerScreenshot.listAnchor)
        #endif
        .background(MagHopSurface.background.ignoresSafeArea())
        .activePeerSeatedBar(hasOwnHeader)
        .safeAreaInset(edge: .top, spacing: 0) {
            if hasOwnHeader {
                ActivePeerSeatedHeader(
                    parent: parent, title: server.label, titleFocus: $spokenPeer, isSearching: search.isPinned
                ) {
                    StatusLabel(tone: MagHopTone(status), text: "\(status.label(now: now)) · \(server.address)")
                        .lineLimit(1)
                }
            }
        }
        // The actions take their measured height, so the last row always scrolls clear of them.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !isSeated, !search.isPinned {
                VStack(spacing: 4) {
                    connectionAction(status: status)
                }
                .padding(.horizontal, MagHopStyle.screenInset)
                .padding(.vertical, 9)
                .background(MagHopSurface.background.ignoresSafeArea())
                .overlay(alignment: .top) { Divider() }
            }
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
        .alert("Remove last server?", isPresented: $confirmsLastRemoval) {
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive, action: remove)
        } message: {
            Text(servers.lastServerWarning(for: server.id) ?? "")
        }
    }

    /// The address and the last announce heard.
    private func addressSection(server: ServerEntry, now: Date) -> some View {
        RowGroup {
            CardRow(systemImage: server.isLocalNetwork ? "wifi" : "globe", title: "Address", subtitle: server.address)
            Divider().padding(.leading, 56)
            CardRow(
                systemImage: "clock",
                title: "Last announce heard",
                subtitle: servers.lastAnnounce(on: server.id).map { Formatting.heardAgo($0, now: now) } ?? "None yet"
            )
        }
    }

    #if os(macOS)
    /// The Mac Settings pane at a given time: the server with its status, the notice of a
    /// problem, what the network shows, and the actions.
    private func paneContent(server: ServerEntry, now: Date) -> some View {
        let status = servers.status(of: server.id)
        return SettingsPaneScroll(title: "Server details", isTitleCovered: peers.savedContact != nil) {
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
                .accessibilityFocused($spokenPeer, equals: .screen)
                notice(for: status)
            }
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(text: "Network")
                RowGroup {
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
            MacActivePeersSection(
                search: search, results: search.results(now: now), now: now, peers: peers, focus: peerFocus,
                rowsHeight: MacActivePeersSection.RowsHeight.server
            )
            if let errorMessage {
                SettingsPaneError(text: errorMessage)
            }
            paneActions(server: server, status: status)
        }
        .sheet(isPresented: $confirmsPaneRemoval) {
            if let warning = servers.lastServerWarning(for: server.id) {
                MacRemoveSheet(title: "Remove last server?", message: warning, action: "Remove", remove: remove) {
                    confirmsPaneRemoval = false
                }
            } else {
                MacRemoveSheet(
                    title: "Remove server?", message: "Remove \(server.label) from this device? Chats and contacts will stay here.",
                    action: "Remove server", remove: remove
                ) { confirmsPaneRemoval = false }
            }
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
                    .macPushedPane()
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

    /// The keyboard and VoiceOver focus of the people.
    private var peerFocus: ActivePeerListFocus {
        ActivePeerListFocus(keyboard: $focusedPeer, voiceOver: $spokenPeer, marked: $markedPeer)
    }

    /// Edit and Remove; Remove is unavailable for the last server, with the reason. Where a radio can be
    /// used it is left out then, and stays for the last server while a radio is saved.
    private func manageSection(server: ServerEntry) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            SectionTitle(text: "Manage")
            RowGroup {
                NavigationLink {
                    ServerFormView(servers: servers, mode: .edit(server.id))
                        .clearOfDuoFold(.above)
                } label: {
                    CardRow(systemImage: "pencil", title: "Edit server", showsChevron: true)
                }
                .buttonStyle(.plain)
                if servers.canRemoveServers || servers.model.radioSetup == nil {
                    Divider().padding(.leading, 56)
                    Button {
                        if servers.lastServerWarning(for: server.id) == nil { confirmsRemoval = true } else { confirmsLastRemoval = true }
                    } label: {
                        let tint = servers.canRemoveServers ? MagHopStyle.error : Color.secondary
                        CardRow(systemImage: "trash", title: "Remove server…", tint: tint, titleTint: tint)
                    }
                    .buttonStyle(.plain)
                    .disabled(!servers.canRemoveServers || isWorking)
                }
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
        } else if status.offersRetry || retrying {
            MagHopSecondaryButton(title: "Disconnect", action: disconnect)
            .disabled(isWorking)
            .accessibilityHint("Your chats and contacts stay on this device")
        } else {
            MagHopPrimaryButton(title: "Disconnect", action: disconnect)
            .disabled(isWorking)
            .accessibilityHint("Your chats and contacts stay on this device")
        }
    }

    /// Whether Disconnect stands where Connect or, in the Mac pane, "Connecting…" stands at other
    /// times. On iPhone and iPad "Connecting…" is a button above it and never shares its place.
    private var disconnectStandsLast: Bool {
        let status = servers.status(of: serverID)
        if status == .disconnected { return false }
        return !(settingsPane && (status.offersRetry || servers.isRetrying(serverID)))
    }

    /// Retry now: one attempt on this server.
    private func retry() {
        Task { await servers.retry(serverID) }
    }

    /// Turns this server on.
    private func connect() {
        run { await servers.connect(serverID) }
    }

    /// Turns this server off and announces it. A tap within a second after the button took the
    /// place of another one was meant for that one and does nothing.
    private func disconnect() {
        if let disconnectMoved, Date.now.timeIntervalSince(disconnectMoved) < 1 { return }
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
