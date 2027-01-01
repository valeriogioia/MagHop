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
    @Environment(\.magHopSettingsPane) private var settingsPane

    @Bindable var model: MessengerModel
    /// Leaves for the chat list.
    let openChats: () -> Void
    /// Opens the server form.
    let editServer: () -> Void
    /// Opens the choice of another server.
    let chooseServer: () -> Void
    /// Whether the Mac layout ends with Disconnect and Open chats; false in the sheet, whose
    /// Done goes back to the chats and whose bar has Disconnect.
    private let offersOpenChats: Bool
    /// Whether this is the end of the first setup: it has no chats to go back to, and a radio only when one
    /// is saved beside the server (see `FirstRadioView` for a radio alone).
    private let isFirstSetup: Bool
    /// Whether Open chats closes the sheet, which has no Done then.
    private let endsSheet: Bool

    @ViewState private var servers: ServersModel
    /// What a row of the active peers opens.
    @ViewState private var peers: ActivePeerActionsModel
    /// The search of the active peers.
    @ViewState private var search: ActivePeerSearchModel
    /// Whether the form of a server is open from Connection with no route.
    @ViewState private var addsServer = false
    /// The search field or the active peer with the keyboard focus.
    @FocusState private var focusedPeer: ActivePeerFocus?
    /// Where VoiceOver returns to when the choice of a peer closes.
    @AccessibilityFocusState private var spokenPeer: ActivePeerFocus?
    /// The active peer that the arrows reached from the search field.
    @ViewState private var markedPeer: ActivePeerFocus?
    @Environment(\.openURL) private var openURL
    /// How the list shares iPhone Duo with the choice of a peer; nil on every other device.
    @Environment(\.activePeerSplit) private var split
    @Environment(\.pushRoute) private var pushRoute
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Creates the screen for the app model.
    ///
    /// - Parameters:
    ///   - model: The app model.
    ///   - openChats: Leaves for the chat list.
    ///   - editServer: Opens the server form.
    ///   - chooseServer: Opens the choice of another server.
    ///   - offersOpenChats: Whether the Mac layout ends with Disconnect and Open chats.
    ///   - isFirstSetup: Whether this is the end of the first setup.
    ///   - endsSheet: Whether Open chats takes the place of Done in a sheet, with Escape.
    init(
        model: MessengerModel,
        openChats: @escaping () -> Void,
        editServer: @escaping () -> Void,
        chooseServer: @escaping () -> Void,
        offersOpenChats: Bool = true,
        isFirstSetup: Bool = false,
        endsSheet: Bool = false
    ) {
        _model = Bindable(model)
        self.openChats = openChats
        self.editServer = editServer
        self.chooseServer = chooseServer
        self.offersOpenChats = offersOpenChats
        self.isFirstSetup = isFirstSetup
        self.endsSheet = endsSheet
        _servers = ViewState(initialValue: ServersModel(model: model))
        _peers = ViewState(initialValue: ActivePeerActionsModel(contacts: .shared(for: model)))
        _search = ViewState(initialValue: ActivePeerSearchModel(contacts: .shared(for: model)))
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
        .firstServerForm(isPresented: $addsServer, servers: servers)
        .activePeerChoice(peers, focus: peerFocus, search: search) {
            settingsPane || showsPeers(model.overallPhase) || search.isEditing
        }
    }

    /// The keyboard and VoiceOver focus of the people.
    private var peerFocus: ActivePeerListFocus {
        ActivePeerListFocus(keyboard: $focusedPeer, voiceOver: $spokenPeer, marked: $markedPeer)
    }

    /// The color of the overall status; a radio that may only receive is neither good nor bad, and without
    /// any route the status is the plain Disconnected.
    private func tone(of phase: ConnectionPhase) -> MagHopTone {
        model.isListeningOnly || model.isWithoutAnyRoute ? .neutral : MagHopTone(phase)
    }

    /// Whether the active peers are on screen; a failure takes their place, unless a radio still hears
    /// people.
    private func showsPeers(_ phase: ConnectionPhase) -> Bool {
        if model.isListeningOnly { return true }
        switch phase {
        case .connected, .connecting, .delayed, .lost, .off: return true
        case .unreachable, .localNetworkDenied: return false
        }
    }

    /// The screen at a given time.
    private func content(now: Date) -> some View {
        let phase = model.overallPhase
        let isSeated = split?.isSeated == true
        // Beside the choice on iPhone Duo the search has its title over the list, not in the bar,
        // which spans both panes.
        let hasOwnHeader = isSeated || (split != nil && search.isPinned)
        return ActivePeerSearchScreen(
            title: "Connection", search: search, peers: peers, focus: peerFocus, now: now,
            showsSection: showsPeers(phase) && !hasNoRoutes, margins: (top: isSeated ? 0 : 12, bottom: 24)
        ) {
            VStack(alignment: .leading, spacing: 8) {
                if !isSeated {
                    Text("Connection")
                        .font(.largeTitle.bold())
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityFocused($spokenPeer, equals: .screen)
                    StatusLabel(tone: tone(of: phase), text: model.overallLabel(now: now))
                }
                if let summary = serversSummary(phase: phase, now: now) {
                    Text(summary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                AnnounceReceiptLine(model: model, now: now)
            }
            if let setup = radioSetup {
                if hasNoRoutes {
                    newRoutesSection(setup: setup, now: now)
                } else {
                    routesSection(setup: setup, now: now)
                }
            } else {
                serversSection(now: now)
            }
            // Beside the choice on iPhone Duo the people come first (`peer-open`).
            if split == nil, !hasNoRoutes {
                relaySection(now: now)
            }
            if Self.noticePlace(in: model) == .page {
                ForEach(serverNotices(now: now)) { callout($0) }
            }
        } below: {
            if split != nil, !hasNoRoutes {
                relaySection(now: now)
            }
            if showsPeers(phase), !hasNoRoutes {
                lastAnnounceSection(now: now)
            }
            if let error = model.storageError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(MagHopTone.badText)
            }
            if scrollsActions(phase) {
                actions(for: phase)
            }
        }
        .background(MagHopSurface.background.ignoresSafeArea())
        .toolbar {
            // While searching on iPhone, Done stands here.
            if !search.isPinned {
                ToolbarItem(placement: .primaryAction) {
                    ConnectionActionsMenu(model: model)
                }
            }
        }
        .activePeerSeatedBar(hasOwnHeader)
        .safeAreaInset(edge: .top, spacing: 0) {
            if hasOwnHeader {
                ActivePeerSeatedHeader(
                    parent: "Chats", title: "Connection", titleFocus: $spokenPeer, isSearching: search.isPinned
                ) {
                    StatusLabel(tone: tone(of: phase), text: model.overallLabel(now: now))
                    ConnectionActionsMenu(model: model)
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !search.isPinned, split == nil || offersRecovery(phase), !scrollsActions(phase) {
                actions(for: phase)
                    .padding(.horizontal, MagHopStyle.screenInset)
                    .padding(.vertical, 8)
                    .bottomActionsBackground()
            }
        }
    }

    /// Whether the actions of a problem scroll with the page: at accessibility sizes they would cover
    /// most of it. Everywhere else, and under the list of people, they stay at the bottom.
    private func scrollsActions(_ phase: ConnectionPhase) -> Bool {
        typeSize.isAccessibilitySize && !showsPeers(phase)
    }

    /// Whether the actions at the end do more than open the chats, which Back does on iPhone Duo.
    private func offersRecovery(_ phase: ConnectionPhase) -> Bool {
        // Without a server the way back is in the rows: the radio, or Add radio and Add server.
        guard hasServers else { return false }
        return switch phase {
        case .connected, .connecting, .delayed: false
        case .off, .lost, .unreachable, .localNetworkDenied: true
        }
    }

    /// "Messaging": the Offline delivery row, which opens the relay choice (`mvp-offline-relay-*`):
    /// "Automatic · North Ridge", "Manual · Home Relay", "Off", or the chosen relay's problem.
    private func relaySection(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            SectionTitle(text: "Messaging")
            RowGroup {
                // Not a link: the path of the setup, which shows this screen too, has no routes.
                Button {
                    pushRoute?(.offlineDelivery)
                } label: {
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
        // With a radio, the TCP servers row has the count.
        guard total > 1, radioSetup == nil else { return nil }
        let summary = "Connected to \(connected) of \(total) servers"
        guard phase == .connected else { return summary }
        let count = servers.activePeers(now: now).count
        return "\(summary) · \(ServerStatus.peerCountText(count))"
    }

    /// "Servers": every saved server in this device's display order, with its status and the active peers
    /// or retry schedule, each opening its detail; then Add server, as in Settings → Servers.
    /// With one server the heading is left out, as on the boards.
    private func serversSection(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            if servers.namesServers {
                SectionTitle(text: "Servers")
            }
            RowGroup {
                ServerReorderList(servers: servers) { server in
                    ServerRow(
                        server: server,
                        status: servers.status(of: server.id),
                        activePeerCount: servers.activePeerCount(on: server.id, now: now),
                        now: now
                    )
                }
            }
            RowGroup {
                NavigationLink {
                    ServerFormView(servers: servers, mode: .add)
                        .clearOfDuoFold(.above)
                } label: {
                    CardRow(systemImage: "plus.circle", title: "Add server", showsChevron: true)
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// The setup of the radio, where the device can use one and the screen offers it.
    private var radioSetup: RadioSetupModel? {
        isFirstSetup && !model.hasSavedRadio ? nil : model.radioSetup
    }

    /// Whether a server is saved. Without one MagHop relies on its radio.
    private var hasServers: Bool { !model.settings.servers.isEmpty }

    /// Whether no server and no radio is saved (`no-routes` boards of design/radio). The chats stay.
    private var hasNoRoutes: Bool { !hasServers && !model.hasSavedRadio }

    /// Add radio and Add server, while MagHop has no way into the network.
    private func newRoutesSection(setup: RadioSetupModel, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            RowGroup {
                RadioRows(setup: setup, now: now)
                Divider().magHopGroupDividerInsets(leading: 56)
                Button { addsServer = true } label: {
                    RouteRow(
                        systemImage: "server.rack", title: "Add server", detail: "Host or IP address and port",
                        status: nil, tone: .neutral
                    )
                }
                .buttonStyle(.plain)
            }
            Text("Add a radio or a server to send and receive messages.")
                .magHopSettingsNote()
        }
    }

    /// The servers and our radio in one card (`mvp-connection-radio`): the servers behind one row,
    /// the radio, or Add radio, under it.
    private func routesSection(setup: RadioSetupModel, now: Date) -> some View {
        let connected = model.connectedServerCount.connected
        let phase = model.connectionPhase
        return RowGroup {
            Button {
                pushRoute?(.servers)
            } label: {
                RouteRow(
                    systemImage: "server.rack", title: "TCP servers",
                    detail: hasServers ? "\(model.settings.servers.servers.count) saved" : "None saved",
                    status: !hasServers ? nil : connected > 0 ? "\(connected) connected" : phase == .connecting ? phase.label : "Disconnected",
                    tone: connected > 0 ? .good : phase == .connecting ? .progress : .neutral
                )
            }
            .buttonStyle(.plain)
            let notices = Self.noticePlace(in: model) == .row ? serverNotices(now: now) : []
            ForEach(notices) { notice in
                Divider()
                RadioNote(systemImage: Self.symbol(of: notice.kind), text: AttributedString(notice.text), look: .neutral, route: "TCP servers")
            }
            // Under a note the line has its whole width, as the one above it.
            Divider().magHopGroupDividerInsets(leading: notices.isEmpty ? 56 : 0)
            RadioRows(setup: setup, now: now)
        }
        // The notes under the rows follow the corners of the card.
        .clipShape(RoundedRectangle(
            cornerRadius: settingsPane ? MagHopStyle.settingsGroupRadius : MagHopStyle.groupRadius, style: .continuous
        ))
    }

    /// Where Connection says what is wrong with the servers.
    enum NoticePlace {
        /// Under all the rows, where the servers are the only way.
        case page
        /// Under the row of the servers, as the problem of a radio stands under that of the radio.
        case row
        /// Only in TCP servers, at the server: a radio works.
        case servers
    }

    /// Where the problems of the servers stand now.
    static func noticePlace(in model: MessengerModel) -> NoticePlace {
        !model.hasSavedRadio ? .page : model.radio?.canSend == true ? .servers : .row
    }

    /// The notices of problems with the servers: the retry countdown, the first-attempt failure, or the
    /// blocked local network. With one server, the notice of the overall phase; with several, one per
    /// affected server, each starting with the server's name.
    private func serverNotices(now: Date) -> [ServerNotice] {
        guard !servers.namesServers else { return servers.notices(now: now) }
        return [ServerNotice.notice(
            for: model.connectionPhase, server: model.settings.servers.primary, namesServer: false, now: now
        )].compactMap(\.self)
    }

    /// The symbol of one kind of problem.
    private static func symbol(of kind: ServerNotice.Kind) -> String {
        switch kind {
        case .retry: "clock"
        case .unreachable: "exclamationmark.triangle"
        case .localNetworkDenied: "wifi"
        }
    }

    /// The callout of a problem.
    private func callout(_ notice: ServerNotice) -> CalloutBox {
        let symbol = Self.symbol(of: notice.kind)
        return notice.kind == .retry
            ? CalloutBox(systemImage: symbol, text: notice.text, tone: .warning) : CalloutBox(systemImage: symbol, text: notice.text)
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

    /// What the buttons at the end do.
    enum EndAction: Hashable {
        case openChats, connect, retryNow, tryAgain, editServer, openSystemSettings, chooseAnotherServer
    }

    /// Whether the sheet of Connection has only Open chats, without Done: at the end of the first setup with a
    /// server and a radio, and while no server is saved (`first-both`, `no-servers` and `no-routes` in
    /// design/radio). Open chats is there in every state then.
    static func endsSheet(of model: MessengerModel, afterSetup: Bool) -> Bool {
        afterSetup && model.hasBothRoutes || model.radioSetup != nil && model.settings.servers.isEmpty
    }

    /// The actions of a state: the primary one, then the quiet ones.
    ///
    /// The boards of a server never reached and of blocked local network access have no way to the
    /// chats. Elsewhere Back leads there; the first setup has nothing to go back to, so it gets Open
    /// chats as well, and so does every state with a radio saved beside the server. The engine goes on
    /// trying to connect behind the chats.
    ///
    /// Without a saved server there is nothing to connect here: the radio has its own row.
    static func endActions(
        for phase: ConnectionPhase, isFirstSetup: Bool, hasServers: Bool = true, hasRadio: Bool = false
    ) -> [EndAction] {
        guard hasServers else { return [.openChats] }
        let wayOut: [EndAction] = isFirstSetup || hasRadio ? [.openChats] : []
        switch phase {
        case .connected, .connecting, .delayed: return [.openChats]
        case .off: return [.connect, .openChats]
        case .lost: return [.retryNow, .openChats]
        case .unreachable: return [phase.isGuardWait ? .retryNow : .tryAgain, .editServer] + wayOut
        case .localNetworkDenied: return [.openSystemSettings, .chooseAnotherServer] + wayOut
        }
    }

    /// The primary action of the state and the quiet ones under it.
    private func actions(for phase: ConnectionPhase) -> some View {
        let actions = Self.endActions(
            for: phase, isFirstSetup: isFirstSetup, hasServers: isFirstSetup || hasServers,
            hasRadio: model.hasSavedRadio
        )
        return VStack(spacing: 4) {
            ForEach(Array(actions.enumerated()), id: \.offset) { index, action in
                Group {
                    if index == 0 {
                        MagHopPrimaryButton(title: Self.title(of: action)) { perform(action) }
                    } else {
                        MagHopSecondaryButton(title: Self.title(of: action)) { perform(action) }
                    }
                }
                .keyboardShortcut(endsSheet && action == .openChats ? .cancelAction : nil)
                .accessibilityLabel(spokenTitle(of: action))
            }
        }
    }

    /// The words on the button of an action.
    static func title(of action: EndAction) -> LocalizedStringKey {
        switch action {
        case .openChats: "Open chats"
        case .connect: "Connect"
        case .retryNow: "Retry now"
        case .tryAgain: "Try again"
        case .editServer: "Edit server"
        case .openSystemSettings: SystemSettingsLink.buttonTitle
        case .chooseAnotherServer: "Choose another server"
        }
    }

    /// The words that VoiceOver says: with a radio saved too, a new attempt names the server as what it is for.
    private func spokenTitle(of action: EndAction) -> Text {
        switch action {
        case .tryAgain where model.hasSavedRadio, .retryNow where model.hasSavedRadio:
            Text("\(Text(Self.title(of: action))), server")
        default: Text(Self.title(of: action))
        }
    }

    /// Runs an action.
    private func perform(_ action: EndAction) {
        switch action {
        case .openChats: openChats()
        case .connect: Task { await model.connect() }
        case .retryNow, .tryAgain: Task { await model.retryConnection() }
        case .editServer: editServer()
        case .chooseAnotherServer: chooseServer()
        case .openSystemSettings: openSystemSettings()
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

    /// The Mac pane at a given time: the state with its line and Announce now, the servers, the
    /// active peers, the offline delivery and the activity log, and Disconnect with Open chats.
    ///
    /// Nothing comes or goes above the search field when the connection changes, and the pane
    /// keeps its height during a search, so the field stays where it is.
    private func paneContent(now: Date) -> some View {
        let phase = model.overallPhase
        return SettingsPaneScroll(title: "Connection", keepsHeight: search.isEditing || !search.text.isEmpty) {
            if hasNoRoutes, let setup = radioSetup {
                StatusLabel(tone: tone(of: phase), text: model.overallLabel(now: now), font: .system(size: 12))
                newRoutesSection(setup: setup, now: now)
            } else {
                paneHero(phase: phase, now: now)
                paneRoutes(now: now)
                panePeers(now: now)
                paneDelivery(now: now)
            }
            if offersOpenChats || !paneRecovery(for: phase).isEmpty {
                paneEndActions(for: phase)
            }
        }
        .toolbar {
            // In the sheet Done goes back to the chats, and Disconnect sits beside it as on the
            // board.
            if !offersOpenChats && model.connectionPhase != .off {
                ToolbarItem(placement: .cancellationAction) {
                    // The place brings Escape with it, which belongs to Done.
                    paneDisconnectButton
                        .keyboardShortcut(nil)
                }
            } else if !offersOpenChats && phase == .connected && hasServers {
                ToolbarItem(placement: .cancellationAction) {
                    connectServersButton
                        .keyboardShortcut(nil)
                }
            }
        }
    }

    /// The servers with the radio under them. Without a server one card has both.
    @ViewBuilder private func paneRoutes(now: Date) -> some View {
        if let setup = radioSetup, !hasServers {
            routesSection(setup: setup, now: now)
        } else {
            paneServers(now: now)
            if let setup = radioSetup {
                VStack(alignment: .leading, spacing: 8) {
                    SectionTitle(text: "Radio")
                    RowGroup {
                        RadioRows(setup: setup, now: now)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: MagHopStyle.settingsGroupRadius, style: .continuous))
                }
            }
        }
    }

    /// The offline delivery and the activity log.
    private func paneDelivery(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: "Delivery and diagnostics")
            RowGroup {
                // Not links: the path of the setup, which shows this screen too, has no routes.
                Button {
                    pushRoute?(.offlineDelivery)
                } label: {
                    CardRow(
                        systemImage: "tray", title: "Offline delivery",
                        subtitle: model.offlineDeliverySummary(now: now), showsChevron: true
                    )
                }
                .buttonStyle(.plain)
                .accessibilityHint("Shows and changes the relay for offline messages")
                Divider().magHopGroupDividerInsets(leading: 56)
                Button {
                    pushRoute?(.activityLog)
                } label: {
                    CardRow(systemImage: "waveform.path.ecg", title: "Activity log", showsChevron: true)
                }
                .buttonStyle(.plain)
            }
            if let error = model.storageError {
                SettingsPaneError(text: error)
            }
        }
    }

    /// The state (`.net-face`): the status with how many servers are connected, Connect or Retry
    /// now, and Announce now, which reads "Announce requested." for a moment after a click.
    private func paneHero(phase: ConnectionPhase, now: Date) -> some View {
        let (connected, total) = model.connectedServerCount
        return MacConnectionHero(
            title: model.isListeningOnly || model.isConnectingToRadio || model.isReconnectingToRadio || model.isWithoutAnyRoute
                ? model.overallLabel(now: now) : MacConnectionLine.title(of: phase, now: now),
            line: !hasServers ? .count("Radio only") : model.hasSavedRadio && phase == .connected
                ? MacConnectionLine(besideRadioConnected: connected, total: total)
                : model.isConnectingToRadio || model.isReconnectingToRadio || !paneRecovery(for: phase).isEmpty
                ? .tcpCount(connected: connected, total: total)
                : MacConnectionLine(phase: phase, connected: connected, total: total),
            tone: tone(of: phase),
            serverCount: total,
            isAnnounced: model.showsAnnounceReceipt(now: now),
            canAnnounce: model.canAnnounce,
            connect: { Task { await model.connect() } },
            retry: { Task { await model.retryConnection() } },
            openSystemSettings: openSystemSettings,
            announce: { Task { await model.announceNow() } }
        )
    }

    /// What helps against the problem of the servers while a radio is saved and away too (`both-failed` in
    /// design/radio): it stands at the end, as under the line of the status it would seem to be for both.
    private func paneRecovery(for phase: ConnectionPhase) -> [EndAction] {
        guard hasServers, model.hasSavedRadio, phase.isProblem else { return [] }
        return Self.endActions(for: phase, isFirstSetup: isFirstSetup, hasRadio: true).filter { $0 != .openChats }
    }

    /// Disconnect while the connection is on, and Open chats, which is the primary action unless
    /// the line under the status has one. The first setup has only Open chats. With a radio that is away too,
    /// the recovery of the servers comes first, and Disconnect is in the details of each server; a sheet has
    /// that recovery alone.
    private func paneEndActions(for phase: ConnectionPhase) -> some View {
        let recovery = paneRecovery(for: phase)
        return HStack(spacing: 8) {
            ForEach(recovery, id: \.self) { action in
                Button(Self.title(of: action)) { perform(action) }
                    .buttonStyle(.macPanel(action == recovery.first ? .main : .plain))
                    .accessibilityLabel(spokenTitle(of: action))
            }
            Spacer(minLength: 0)
            if isFirstSetup || !recovery.isEmpty {
                EmptyView()
            } else if model.connectionPhase != .off {
                paneDisconnectButton
                    .buttonStyle(.macPanel(.plain))
            } else if phase == .connected, hasServers {
                connectServersButton
                    .buttonStyle(.macPanel(.plain))
            }
            if offersOpenChats {
                Button("Open chats", action: openChats)
                    .buttonStyle(.macPanel(offersRecovery(phase) ? .plain : .main))
            }
        }
    }

    /// Connect servers, while only the radio is connected.
    private var connectServersButton: some View {
        Button("Connect servers") { Task { await servers.connectAll() } }
    }

    /// Disconnect, or Disconnect all with several servers; with a radio it names the servers.
    private var paneDisconnectButton: some View {
        Button(model.radio?.configuration != nil ? "Disconnect servers" : servers.namesServers ? "Disconnect all" : "Disconnect") {
            Task {
                await servers.disconnectAll()
                AccessibilityNotification.Announcement("Disconnected").post()
            }
        }
        .accessibilityHint("Your chats and contacts stay on this device")
    }

    /// "Servers": every saved server in this device's display order with its status, each opening
    /// its details, then Add server in the same group. With a radio saved a server that failed only reads
    /// Disconnected, and while the radio is away too, the reason stands under it.
    private func paneServers(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: radioSetup == nil ? "Servers" : "TCP servers")
            RowGroup {
                ServerReorderList(servers: servers) { server in
                    let status = servers.status(of: server.id)
                    VStack(spacing: 0) {
                        ServerRow(
                            server: server,
                            status: model.hasSavedRadio && status.hasFailed ? .disconnected : status,
                            activePeerCount: servers.activePeerCount(on: server.id, now: now),
                            now: now
                        )
                        if let notice = paneNotice(of: server, status: status, now: now) {
                            Divider()
                            RadioNote(systemImage: Self.symbol(of: notice.kind), text: AttributedString(notice.text), look: .neutral)
                        }
                    }
                }
                Divider().magHopGroupDividerInsets(leading: 56)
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

    /// Why a server is away, under its row, while the saved radio is away too.
    private func paneNotice(of server: ServerEntry, status: ServerStatus, now: Date) -> ServerNotice? {
        guard Self.noticePlace(in: model) == .row, case .connection(let phase) = status else { return nil }
        return ServerNotice.notice(for: phase, server: server, namesServer: false, now: now)
    }

    /// The search with the people heard in the last 30 minutes, each opening what can be done with
    /// them (`peer-search-*`), and when the last announce arrived.
    private func panePeers(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            MacActivePeersSection(
                search: search, results: search.results(now: now), now: now, peers: peers, focus: peerFocus,
                rowsHeight: MacActivePeersSection.RowsHeight.connection
            )
            Text("Last announce received: \(model.lastAnnounceAt.map { Formatting.heardAgo($0, now: now) } ?? "None yet")")
                .magHopSettingsNote()
        }
    }
    #endif
}
