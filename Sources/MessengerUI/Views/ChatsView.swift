// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import RNSKit
import SwiftUI

/// The chat list (`mvp-inbox-*`, `mvp-offline-inbox-*` and `mvp-manual-announce-*` boards).
///
/// The compact header puts "Chats" at the leading edge, the Settings gear and the plus at the
/// trailing edge (Pop: a heavy cobalt or ink heading with three strokes, a lime plus; Glass: the
/// original bold heading and blue plus), and the connection status (Connected, Reconnecting,
/// or Disconnected) right under the title. The plus opens one native menu: New chat, then Add contact. Below
/// the header: the Announce now receipt, the transient line of the check for offline
/// messages, then, when there are chats, the search field, the All / Unread filter, and one
/// row per conversation. A truly empty inbox offers New chat and Show my code instead.
///
/// The header stays in place while the chats scroll, so the plus is always reachable; at
/// accessibility text sizes it scrolls with the chats to leave them room. The sync line lives
/// in the header too, so a check never moves the chats, the search focus, or the scroll
/// position.
///
/// Pulling the chats down (`mvp-offline-refresh-*` boards), also when the list is short, empty
/// or filtered, checks for messages like Try again, with the system's threshold and control;
/// VoiceOver offers the same as Refresh messages. Search, focus and scroll position stay.
struct ChatsView: View {
    @Bindable var model: MessengerModel
    /// The chat shown beside Chats on iPad, highlighted in the list; nil on iPhone.
    var selection: Data? = nil
    /// Set to ask Search chats to take the keyboard once Chats shows (Shift-Command-F while
    /// the iPad sidebar was hidden); cleared when taken. nil on iPhone.
    var searchFocusRequest: Binding<Bool>? = nil
    /// Opens a screen.
    let navigate: (MainRoute) -> Void

    @ViewState private var query = ""
    @ViewState private var unreadOnly = false
    /// The messages of all chats matching `hitsQuery` (Chats search in message text).
    @ViewState private var messageHits: [MessageSearchHit] = []
    /// The trimmed words `messageHits` belong to; differs from the field while a search waits.
    @ViewState private var hitsQuery = ""
    /// The row whose swipe actions are open, if any.
    @ViewState private var swipedRow: Data?
    /// The Block or Delete chat confirmation of a row.
    @ViewState private var safetyRequest: SafetyRequest?
    /// Changes when a deadline of the sync line passes (400 ms of checking, end of a summary).
    @ViewState private var syncTick = 0
    /// Whether VoiceOver focus goes back to the plus when the chats reappear, after a trip to
    /// New chat or Add contact.
    @ViewState private var restoresPlusFocus = false
    /// VoiceOver focus on the plus.
    @AccessibilityFocusState private var isPlusFocused: Bool
    /// VoiceOver focus on the Settings gear, after Settings closed beside the conversation.
    @AccessibilityFocusState private var isSettingsFocused: Bool
    /// Where VoiceOver focus goes back after a sheet closed beside the conversation on iPad.
    @Environment(\.padFocusReturn) private var padFocusReturn
    /// Keyboard focus in Search chats, for Shift-Command-F on iPad.
    @FocusState private var isSearchFocused: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    /// The iPad window layout; nil on iPhone, where Chats stays exactly as it was.
    @Environment(\.windowLayout) private var windowLayout
    /// Pop's 43 pt Chats heading, scaled with the text size.
    @ScaledMetric(relativeTo: .largeTitle) private var popTitleSize: CGFloat = 43

    /// The header and the conversations, refreshed every 30 seconds for the times and at each
    /// deadline of the sync line.
    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            // Reading the tick makes a passed deadline of the sync line refresh the screen.
            screen(now: syncTick >= 0 ? max(context.date, Date()) : context.date)
        }
        .background(MagHopSurface.background.ignoresSafeArea())
        .navigationTitle("Chats")
        .navigationBarHiddenOnIOS()
        .task(id: model.inboxSync) {
            await waitForSyncDeadline()
        }
        // The revision is read only while searching, so the chats do not re-render for every
        // conversation change otherwise.
        .task(id: MessageSearchKey(term: searchTerm, revision: searchTerm.isEmpty ? 0 : model.messagesRevision)) {
            await searchMessages(searchTerm)
        }
        .onAppear {
            restorePlusFocusIfNeeded()
        }
        .onChange(of: padFocusReturn) { _, request in
            returnFocus(request?.target)
        }
        .onChange(of: searchFocusRequest?.wrappedValue == true, initial: true) { _, requested in
            guard requested else { return }
            searchFocusRequest?.wrappedValue = false
            Task { @MainActor in
                // After Chats slid in.
                try? await Task.sleep(nanoseconds: 250_000_000)
                isSearchFocused = true
            }
        }
        .safetyPresentations(model: model, request: $safetyRequest, report: .constant(nil)) { _ in
            swipedRow = nil
        }
        .onChange(of: safetyRequest) { _, request in
            if request == nil { swipedRow = nil }
        }
    }

    /// The screen at a given time: the header pinned above the chats, or scrolling with them
    /// at accessibility text sizes.
    private func screen(now: Date) -> some View {
        let pinsHeader = !dynamicTypeSize.isAccessibilitySize
        return VStack(alignment: .leading, spacing: 0) {
            if pinsHeader {
                header(now: now)
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .padding(.bottom, 12)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !pinsHeader {
                        header(now: now)
                            .padding(.top, 8)
                    }
                    inbox(now: now)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .modifier(PullToRefreshMessages(isEnabled: model.usesRelays, refresh: refreshMessages))
            if windowLayout?.isSplit == true {
                profileFooter
            }
        }
    }

    /// Pull to refresh and Refresh messages: the same check as Try again. The system's refresh
    /// control is released as soon as the check is handed over (or at once while
    /// disconnected); the sync line in the header follows the check from there.
    private func refreshMessages() async {
        await model.retryInboxSync()
    }

    /// The title with the gear and the plus, the connection status, the Announce now receipt,
    /// and the sync line.
    private func header(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    chatsTitle
                    connectionStatus
                }
                Spacer(minLength: 8)
                settingsButton
                creationMenu
            }
            .background {
                if windowLayout != nil {
                    keyboardShortcuts
                }
            }
            AnnounceReceiptLine(model: model, now: now)
            InboxSyncLineView(model: model, now: now)
        }
    }

    /// The Chats heading. Pop: 43 pt black, tight, cobalt in Light and ink in Dark, with the
    /// three strokes at its top trailing corner. Glass: the original bold large title. One view
    /// for both themes, so switching keeps the scroll position and focus.
    private var chatsTitle: some View {
        let pop = theme == .pop
        let palette = theme.palette(for: scheme)
        let size = popTitleSize
        return Text("Chats")
            .font(pop ? .system(size: size, weight: theme.chatsTitleWeight) : .largeTitle.weight(theme.chatsTitleWeight))
            .tracking(pop ? -0.05 * size : 0)
            .foregroundStyle(pop ? AnyShapeStyle(palette.chatsTitle) : AnyShapeStyle(.primary))
            .overlay(alignment: .topTrailing) {
                // The strokes: 0.68 × 0.6 em, 0.51 em past the trailing edge, 0.19 em above
                // the line box of the reference, which sets them on a 1.0 line height.
                ChatsTitleRays()
                    .stroke(theme.chatsRays(dark: scheme == .dark), style: StrokeStyle(lineWidth: size * 0.068, lineCap: .round))
                    .frame(width: size * 0.68, height: size * 0.6)
                    .offset(x: size * 0.51, y: -size * 0.09)
                    .opacity(pop ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .padding(.trailing, pop ? size * 0.51 : 0)
            .accessibilityAddTraits(.isHeader)
            .accessibilityActions {
                refreshAction
            }
    }

    /// The Refresh messages VoiceOver action, offered while connected.
    @ViewBuilder
    private var refreshAction: some View {
        if model.canRefreshInbox {
            Button("Refresh messages") {
                Task { await refreshMessages() }
            }
        }
    }

    /// The search, the filters and the conversations, or the empty states.
    @ViewBuilder
    private func inbox(now: Date) -> some View {
        let all = allChats()
        let chats = filtered(all)
        if let error = model.storageError {
            Label(error, systemImage: "exclamationmark.triangle")
                .font(.footnote)
                .foregroundStyle(MagHopTone.badText)
        }
        if all.isEmpty {
            emptyInbox
        } else {
            searchField
            filters
            let term = searchTerm
            if term.isEmpty {
                if chats.isEmpty {
                    filteredEmptyState
                } else {
                    chatList(chats, now: now)
                }
            } else {
                searchResults(chats: chats, term: term, now: now)
            }
        }
    }

    /// The conversation rows.
    private func chatList(_ chats: [ChatSummary], now: Date) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(chats.enumerated()), id: \.element.id) { index, chat in
                if index > 0 {
                    // Aligned with the names: the avatar plus the 14 pt gap.
                    rowSeparator
                }
                chatRow(chat, now: now)
            }
        }
    }

    /// The words of the search field, trimmed.
    private var searchTerm: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The results of a search (`mvp-chat-search-*` boards): the matching chats under Chats,
    /// then Messages with the messages of all chats whose visible text matches, newest first;
    /// empty sections are omitted. Nothing replaces the chats while the first message search
    /// for new words is still running, so No matches never flashes.
    @ViewBuilder
    private func searchResults(chats: [ChatSummary], term: String, now: Date) -> some View {
        let hits = hitsQuery == term ? shownHits() : nil
        let hasHits = !(hits ?? []).isEmpty
        if chats.isEmpty, hits?.isEmpty == true {
            filteredEmptyState
        } else {
            if !chats.isEmpty {
                SectionTitle(text: "Chats")
                chatList(chats, now: now)
            }
            if let hits, hasHits {
                SectionTitle(text: "Messages")
                    .padding(.top, chats.isEmpty ? 0 : 8)
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(hits.enumerated()), id: \.element.id) { index, hit in
                        if index > 0 {
                            rowSeparator
                        }
                        messageRow(hit, term: term, now: now)
                    }
                }
            }
        }
    }

    /// The message results to show: with Unread selected, only those of unread chats.
    private func shownHits() -> [MessageSearchHit] {
        guard unreadOnly else { return messageHits }
        return messageHits.filter { model.peer($0.peer).unreadCount > 0 }
    }

    /// One message result; a tap opens its chat at the message, after checking that it is
    /// still there and searchable, else the results are refreshed.
    private func messageRow(_ hit: MessageSearchHit, term: String, now: Date) -> some View {
        Button {
            let current = model.messages(with: hit.peer).first { $0.id == hit.messageID }
            if let current, !model.isBlocked(hit.peer), SignatureNotice(current) != .invalid {
                navigate(.chatMessage(hit.peer, hit.messageID, query: term))
            } else {
                Task {
                    messageHits = await model.searchMessages(term)
                    hitsQuery = term
                }
            }
        } label: {
            MessageSearchRow(
                hit: hit, peer: model.peerWithAlias(hit.peer), name: model.titleName(hit.peer), query: term, now: now
            )
            .padding(.vertical, theme == .pop ? 11 : 9)
            .background(MagHopSurface.background)
        }
        .buttonStyle(.plain)
    }

    /// Searches the text of all chats for `term` after a 150 ms pause in typing; a new term or
    /// a changed conversation cancels a search still waiting or running.
    private func searchMessages(_ term: String) async {
        guard !term.isEmpty else {
            messageHits = []
            hitsQuery = ""
            return
        }
        try? await Task.sleep(nanoseconds: 150_000_000)
        guard !Task.isCancelled else { return }
        let hits = await model.searchMessages(term)
        guard !Task.isCancelled else { return }
        messageHits = hits
        hitsQuery = term
    }

    /// One conversation row with its trailing swipe actions (Mute or Unmute, Block, Delete chat),
    /// the same actions in the context menu (`blRowMenu`) and as VoiceOver actions. Block and
    /// Delete chat open their confirmations; muting applies at once.
    private func chatRow(_ chat: ChatSummary, now: Date) -> some View {
        let destination = chat.peer.destination
        let name = model.titleName(destination)
        let muted = model.isMuted(destination)
        return SwipeActionsRow(id: destination, openRow: $swipedRow, actions: [
            SwipeAction(
                title: muted ? "Unmute" : "Mute", label: muted ? "Unmute \(name)" : "Mute \(name)",
                systemImage: muted ? "bell" : "bell.slash", role: .normal
            ) {
                MuteActions.setMuted(!muted, for: destination, name: name, model: model)
            },
            SwipeAction(title: "Block", label: "Block \(name)", systemImage: "nosign", role: .caution) {
                safetyRequest = .block(destination)
            },
            SwipeAction(title: "Delete", label: "Delete chat with \(name)", systemImage: "trash", role: .destructive) {
                safetyRequest = .deleteChat(destination)
            },
        ], onTap: {
            navigate(.chat(destination))
        }) {
            // Not a Button: a Button would fire on touch-up after a horizontal swipe and open the
            // chat under the revealed actions. The row's tap is handled by SwipeActionsRow.
            ChatRow(chat: chat, now: now, isLinkOpen: model.isDirectLinkOpen(destination), isMuted: muted)
                .padding(.vertical, theme == .pop ? 11 : 9)
                // The chat beside Chats on iPad: light text on the selected filter's fill.
                .environment(\.colorScheme, selection == destination ? .dark : scheme)
                .background {
                    if selection == destination {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(selectedRowFill)
                            .padding(.horizontal, -10)
                    } else {
                        Rectangle().fill(MagHopSurface.background)
                    }
                }
                .accessibilityAddTraits(selection == destination ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction { navigate(.chat(destination)) }
                .contextMenu {
                    MuteMenu(model: model, destination: destination, name: name)
                    Button(role: .destructive) {
                        safetyRequest = .block(destination)
                    } label: {
                        Label("Block \(name)", systemImage: "nosign")
                    }
                    Button(role: .destructive) {
                        safetyRequest = .deleteChat(destination)
                    } label: {
                        Label("Delete chat", systemImage: "trash")
                    }
                }
        }
    }

    /// The selected chat's opaque fill beside the conversation (design/ipad/README.md): Pop's
    /// cobalt in both schemes, Glass's blue (#145BBC Light, #22559C Dark), never translucent.
    private var selectedRowFill: Color {
        PadSelection.fill(theme: theme, scheme: scheme)
    }

    /// The line between two rows, inset to the names: Pop's hairline, Glass's system divider.
    private var rowSeparator: some View {
        Divider()
            .overlay(theme == .pop ? theme.palette(for: scheme).hairline : .clear)
            .padding(.leading, theme.listAvatarSize + 14)
    }

    /// Every chat: the threads started from New chat or Add contact that have no message yet
    /// first, then the conversations, most recent first. Names show the local aliases.
    private func allChats() -> [ChatSummary] {
        let conversations = model.chats().map { chat in
            ChatSummary(peer: model.withAlias(chat.peer), lastMessage: chat.lastMessage)
        }
        let started = ContactsModel.shared(for: model).startedConversations
            .filter { model.lastMessage(with: $0) == nil && !model.isBlocked($0) }
            .sorted { $0.lexicographicallyPrecedes($1) }
            .map { ChatSummary(peer: model.peerWithAlias($0), lastMessage: nil) }
        return started + conversations
    }

    /// The chats matching the search (name or safe preview, ignoring case and diacritics) and
    /// the Unread filter.
    private func filtered(_ chats: [ChatSummary]) -> [ChatSummary] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return chats.filter { chat in
            guard !unreadOnly || chat.peer.unreadCount > 0 else { return false }
            guard !term.isEmpty else { return true }
            return [Formatting.peerName(chat.peer), chat.lastMessage == nil ? "" : chat.preview].contains {
                $0.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            }
        }
    }

    /// The classic Settings gear: a 44 pt circle on the surface. Pop: an ink gear with a
    /// hairline; Glass: the original accent gear.
    private var settingsButton: some View {
        let pop = theme == .pop
        let palette = theme.palette(for: scheme)
        return Button {
            navigate(.settings)
        } label: {
            Image(systemName: "gearshape")
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(pop ? AnyShapeStyle(palette.ink) : AnyShapeStyle(MagHopThemedStyle.accent))
                .frame(width: MagHopStyle.minimumTarget, height: MagHopStyle.minimumTarget)
                .background(MagHopSurface.group, in: Circle())
                .overlay {
                    Circle().strokeBorder(pop ? palette.hairline : Color.secondary.opacity(0.2), lineWidth: 1)
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Open Settings")
        .accessibilityFocused($isSettingsFocused)
        .padKeyboardShortcut(",")
    }

    /// The prominent plus (48 pt) with its native menu: New chat, then Add contact. Pop: lime
    /// with dark ink; Glass: the original blue with white. It stays available with an empty or
    /// filtered inbox and while disconnected.
    private var creationMenu: some View {
        let pop = theme == .pop
        let palette = theme.palette(for: scheme)
        return Menu {
            Button {
                open(.newChat)
            } label: {
                Label("New chat", systemImage: "bubble.left")
            }
            Button {
                open(.addContact)
            } label: {
                Label("Add contact", systemImage: "person.badge.plus")
            }
            if windowLayout?.isSplit == true {
                Divider()
                Button {
                    open(.myCard)
                } label: {
                    Label("Show my code", systemImage: "qrcode")
                }
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 22, weight: pop ? .bold : .semibold))
                .foregroundStyle(pop ? palette.inkOnLime : .white)
                .frame(width: Self.plusSize, height: Self.plusSize)
                .background(pop ? palette.lime : MagHopStyle.accent, in: Circle())
                .contentShape(Circle())
        }
        .menuOrder(.fixed)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .accessibilityLabel("New chat or add contact")
        .accessibilityFocused($isPlusFocused)
    }

    /// The iPad hardware keyboard shortcuts of the header: Command-N for New chat (the plus
    /// menu's items are not reachable from the keyboard while it is closed), Shift-Command-F
    /// for Search chats, and Command-R for Refresh where no refresh button is shown. With relay
    /// selection Off there is nothing to refresh.
    private var keyboardShortcuts: some View {
        ZStack {
            Button("New chat") { open(.newChat) }
                .keyboardShortcut("n", modifiers: .command)
            Button("Search chats") { isSearchFocused = true }
                .keyboardShortcut("f", modifiers: [.command, .shift])
            if windowLayout?.isSplit != true, model.usesRelays {
                Button("Refresh messages") { Task { await refreshMessages() } }
                    .keyboardShortcut("r", modifiers: .command)
            }
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }

    /// The footer pinned below the chats beside the conversation (design/ipad/README.md, Chats
    /// footer): the 40 pt avatar, the public name and My profile open Profile; the QR button
    /// opens Show my code.
    private var profileFooter: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 8) {
                Button {
                    navigate(.myProfile)
                } label: {
                    HStack(spacing: 12) {
                        OwnProfileAvatar(model: model, size: 40)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(model.settings.displayName.isEmpty ? "No public name" : model.settings.displayName)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                            Text("My profile")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: MagHopStyle.minimumTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityHint("Opens Profile")
                Button {
                    navigate(.myCard)
                } label: {
                    Image(systemName: "qrcode")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: MagHopStyle.minimumTarget, height: MagHopStyle.minimumTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Show my code")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .background(MagHopSurface.background)
    }

    /// The diameter of the plus.
    private static let plusSize: CGFloat = 48

    /// Opens New chat or Add contact from the plus menu; VoiceOver focus returns to the plus
    /// when the chats reappear.
    private func open(_ route: MainRoute) {
        restoresPlusFocus = true
        navigate(route)
    }

    /// Moves VoiceOver focus back to the plus after a trip to New chat or Add contact, once the
    /// push back has settled.
    private func restorePlusFocusIfNeeded() {
        guard restoresPlusFocus else { return }
        restoresPlusFocus = false
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            isPlusFocused = true
        }
    }

    /// Moves VoiceOver focus back to the plus or the gear once a sheet beside the conversation
    /// has finished closing.
    private func returnFocus(_ target: PadFocusReturn.Target?) {
        guard target == .plus || target == .settings else { return }
        restoresPlusFocus = false
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            if target == .plus {
                isPlusFocused = true
            } else {
                isSettingsFocused = true
            }
        }
    }

    /// Sleeps until the sync line must change by itself, then refreshes the screen.
    private func waitForSyncDeadline() async {
        guard let deadline = model.inboxSyncLineDeadline() else { return }
        let wait = deadline.timeIntervalSinceNow
        if wait > 0 {
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000) + 10_000_000)
        }
        guard !Task.isCancelled else { return }
        syncTick += 1
    }

    /// The compact connection status under the title: a dot and Connected, Reconnecting, or
    /// Disconnected, from the combined state of the servers. A tap opens Connection, where the
    /// peer count and the last announce belong. A long press offers Announce now
    /// (`mvp-manual-announce-*`), which runs only once chosen; VoiceOver gets it as a custom
    /// action while connected.
    private var connectionStatus: some View {
        let summary = model.connectionPhase.summary
        return Button {
            navigate(.connection)
        } label: {
            HStack(spacing: 7) {
                Circle()
                    .fill(Self.tone(of: summary).color)
                    .frame(width: 8, height: 8)
                Text(summary.label)
                    .font(.subheadline.weight(theme == .pop ? .semibold : .regular))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.trailing, 8)
            .frame(minHeight: 28, alignment: .leading)
            // A 44 pt tall target without pushing the search field down.
            .contentShape(Rectangle().inset(by: -8))
        }
        .buttonStyle(.plain)
        .contextMenu {
            AnnounceNowButton(model: model)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Connection, \(summary.label)")
        .accessibilityHint("Opens Connection")
        .accessibilityAddTraits(.isButton)
        .accessibilityActions {
            if model.canAnnounce {
                Button("Announce now") {
                    Task { await model.announceNow() }
                }
            }
            refreshAction
        }
    }

    /// The dot color of a status: green, amber, or gray (the word always carries the meaning).
    private static func tone(of summary: ConnectionSummary) -> MagHopTone {
        switch summary {
        case .connected: .good
        case .reconnecting: .warning
        case .disconnected: .neutral
        }
    }

    /// The search pill: matches chat names and the safe preview, and the text of every
    /// message (Chats search in message text). Pop: a gray fill with a 24 pt
    /// radius; Glass: the original field.
    private var searchField: some View {
        let pop = theme == .pop
        let palette = theme.palette(for: scheme)
        let shape = RoundedRectangle(cornerRadius: pop ? 24 : 16, style: .continuous)
        return HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Search chats", text: $query)
                .autocorrectionDisabled()
                .focused($isSearchFocused)
                .accessibilityLabel("Search chats")
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(width: MagHopStyle.minimumTarget, height: MagHopStyle.minimumTarget)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.leading, 18)
        .padding(.trailing, 4)
        .frame(minHeight: MagHopStyle.fieldHeight)
        .background(pop ? AnyShapeStyle(palette.fill) : AnyShapeStyle(MagHopSurface.field), in: shape)
        .overlay {
            shape.strokeBorder(pop ? palette.hairline : Color.secondary.opacity(0.2), lineWidth: 1)
        }
    }

    /// The All / Unread chips; Unread carries the number of unread chats.
    private var filters: some View {
        HStack(spacing: 8) {
            MagHopFilterChip(title: "All", count: nil, isSelected: !unreadOnly) {
                unreadOnly = false
            }
            MagHopFilterChip(title: "Unread", count: model.unreadChatCount, isSelected: unreadOnly) {
                unreadOnly = true
            }
            .accessibilityLabel("Unread chats, \(model.unreadChatCount)")
            if windowLayout?.isSplit == true, model.usesRelays {
                Spacer(minLength: 8)
                refreshButton
            }
        }
    }

    /// Refresh beside the filters on iPad, the same check as pulling the chats down (Command-R).
    private var refreshButton: some View {
        Button {
            Task { await refreshMessages() }
        } label: {
            Image(systemName: "arrow.clockwise")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: MagHopStyle.minimumTarget, height: MagHopStyle.minimumTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Refresh messages")
        .keyboardShortcut("r", modifiers: .command)
    }

    /// A truly empty inbox: one obvious way to start the first conversation, and Show my code
    /// so that others can start one.
    private var emptyInbox: some View {
        VStack(spacing: 8) {
            EmptyStateView(
                systemImage: "text.bubble",
                title: "No chats yet",
                message: "Start a chat with a peer or someone whose address you know."
            )
            MagHopPrimaryButton(title: "New chat") {
                navigate(.newChat)
            }
            MagHopSecondaryButton(title: "Show my code") {
                navigate(.myCard)
            }
        }
        .padding(.top, 24)
    }

    /// No chat matches the search or the Unread filter: keep the controls and offer a reset.
    private var filteredEmptyState: some View {
        VStack(spacing: 4) {
            EmptyStateView(
                systemImage: "magnifyingglass",
                title: searchTerm.isEmpty ? (unreadOnly ? "No unread chats" : "No matching chats") : "No matches",
                message: searchTerm.isEmpty ? "Try another search or show all chats." : "Try another name or message, or show all chats."
            )
            MagHopSecondaryButton(title: "Show all chats") {
                query = ""
                unreadOnly = false
            }
        }
    }
}

/// What starts Chats search in message text again: new words, or a change of any conversation.
private struct MessageSearchKey: Equatable {
    let term: String
    let revision: Int
}

/// One result of Chats search in message text (`mvp-chat-search-*` boards): the chat's avatar
/// and name aligned with `ChatRow`, the message time, and an excerpt of up to two lines with
/// the matched words in bold on the search highlight. "You: " starts our own messages. At
/// accessibility sizes everything wraps and the time moves below the excerpt.
struct MessageSearchRow: View {
    let hit: MessageSearchHit
    /// The chat's peer, with its local alias.
    let peer: StoredPeer
    /// The chat's title name.
    let name: String
    /// The words searched.
    let query: String
    let now: Date

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme

    /// The avatar, the name and time, and the excerpt.
    var body: some View {
        let excerpt = hit.excerpt(for: query)
        let time = Formatting.listTime(hit.date, now: now)
        HStack(alignment: .center, spacing: 14) {
            LinkedPeerAvatar(peer: peer, size: theme.listAvatarSize, isLinkOpen: false, tones: .chats)
            VStack(alignment: .leading, spacing: 4) {
                let large = dynamicTypeSize.isAccessibilitySize
                HStack(alignment: .firstTextBaseline) {
                    Text(name)
                        .font(.headline.weight(theme.listTitleWeight))
                        .foregroundStyle(.primary)
                        .lineLimit(large ? nil : 1)
                    Spacer(minLength: 8)
                    if !large {
                        Text(time)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(attributedExcerpt(excerpt))
                    .font(.subheadline)
                    .foregroundStyle(theme == .pop ? AnyShapeStyle(theme.palette(for: scheme).body) : AnyShapeStyle(.secondary))
                    .lineLimit(large ? nil : 2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                if large {
                    Text(time)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.accessibilityText(hit: hit, name: name, time: time, excerpt: excerpt.text))
        .accessibilityHint("Show this message in the conversation")
        .accessibilityAddTraits(.isButton)
    }

    /// The excerpt with the matched words highlighted, after "You: " for our own messages.
    private func attributedExcerpt(_ excerpt: (text: String, highlight: Range<String.Index>?)) -> AttributedString {
        let text = SearchHighlight.attributed(excerpt.text, highlight: excerpt.highlight, emphasises: true)
        guard hit.isOutgoing else { return text }
        return AttributedString("You: ") + text
    }

    /// "Message from Luca, 17:33: …excerpt…", or "Your message to Luca, …" for ours.
    static func accessibilityText(hit: MessageSearchHit, name: String, time: String, excerpt: String) -> String {
        let lead = hit.isOutgoing ? "Your message to \(name)" : "Message from \(name)"
        return "\(lead), \(time): \(excerpt)"
    }
}

/// One conversation: avatar, name, latest message, time, and unread badge.
struct ChatRow: View {
    let chat: ChatSummary
    let now: Date
    /// Whether a direct link to the peer is open: the avatar shows the green badge and the
    /// preview starts with "Connected · " (`mvp-contact-links-*`).
    var isLinkOpen = false
    /// Whether notifications of the chat are muted: a bell with a slash beside the time.
    var isMuted = false

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme

    /// The avatar and the two lines of text.
    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            LinkedPeerAvatar(peer: chat.peer, size: theme.listAvatarSize, isLinkOpen: isLinkOpen, tones: .chats)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(Formatting.peerName(chat.peer))
                        .font(.headline.weight(theme.listTitleWeight))
                        .foregroundStyle(.primary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                    Spacer(minLength: 8)
                    if isMuted {
                        Image(systemName: "bell.slash.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    if let date = chat.time {
                        Text(Formatting.listTime(date, now: now))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                HStack(alignment: .center) {
                    previewText
                        .font(.subheadline)
                        .foregroundStyle(previewStyle)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                    Spacer(minLength: 8)
                    if chat.peer.unreadCount > 0 {
                        MagHopUnreadBadge(count: chat.peer.unreadCount)
                    }
                }
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(.isButton)
    }

    /// The preview color: Pop's body text, Glass's secondary.
    private var previewStyle: AnyShapeStyle {
        theme == .pop ? AnyShapeStyle(theme.palette(for: scheme).body) : AnyShapeStyle(.secondary)
    }

    /// The safe preview, prefixed with a semibold "Connected · " while a direct link is open.
    private var previewText: Text {
        guard isLinkOpen else { return Text(chat.preview) }
        let connected = Text("Connected").fontWeight(.semibold).foregroundStyle(.primary)
        return Text("\(connected) · \(chat.preview)")
    }

    /// Name, the open link, unread count, time, and preview in one sentence for VoiceOver.
    private var accessibilityText: String {
        var parts = [Formatting.peerName(chat.peer)]
        if isLinkOpen {
            parts.append("direct link open")
        }
        if isMuted {
            parts.append("muted")
        }
        let unread = chat.peer.unreadCount
        if unread > 0 {
            parts.append(unread == 1 ? "1 unread message" : "\(unread) unread messages")
        }
        if let date = chat.time {
            parts.append(Formatting.listTime(date, now: now))
        }
        parts.append(chat.preview)
        return parts.joined(separator: ", ")
    }
}

/// The three strokes beside Pop's Chats heading, from the reference's 32 × 28 artwork.
private struct ChatsTitleRays: Shape {
    /// The three strokes scaled into the rectangle.
    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 32
        let sy = rect.height / 28
        /// A point of the artwork in the rectangle.
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * sx, y: rect.minY + y * sy)
        }
        var path = Path()
        for (start, end) in [((4.0, 15.0), (7.0, 3.0)), ((11.0, 18.0), (22.0, 5.0)), ((17.0, 24.0), (29.0, 17.0))] {
            path.move(to: point(start.0, start.1))
            path.addLine(to: point(end.0, end.1))
        }
        return path
    }
}

/// Pull to refresh in Chats, left out with relay selection Off, when no relay is checked.
private struct PullToRefreshMessages: ViewModifier {
    let isEnabled: Bool
    let refresh: () async -> Void

    /// The chats, refreshable while relays are used.
    func body(content: Content) -> some View {
        if isEnabled {
            content.refreshable { await refresh() }
        } else {
            content
        }
    }
}
