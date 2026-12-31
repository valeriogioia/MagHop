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
/// original bold heading and blue plus), and one line with the connection status and the check for
/// messages (Connected, Reconnecting or Disconnected; "Connected, checking for messages…",
/// "Connected, receiving 8 of 12") right under them. The plus opens one native menu: New chat,
/// then Add contact. Below the header: the Announce now receipt, the recovery of a failed check,
/// then, when there are chats, the search field, the All / Unread filter with Contacts at its end,
/// and one row per conversation. A truly empty inbox offers New chat, Contacts and Show my code
/// instead.
///
/// The header stays in place while the chats scroll, so the plus is always reachable; at
/// accessibility text sizes it scrolls with the chats to leave them room. A check only changes the
/// text of the status and shows its result over the list, so it never moves the chats, the search
/// focus, or the scroll position (`ChatsSyncViews.swift`).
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
    /// The search, the filter and the place in the list, kept by the main screens where Chats
    /// moves beside the conversation; nil keeps them with this view.
    var keptList: ChatsListState? = nil
    /// Opens a screen.
    let navigate: (MainRoute) -> Void

    /// The search, the filter and the place in the list when nothing else keeps them.
    @ViewState private var ownList = ChatsListState()
    /// The row whose swipe actions are open, if any.
    @ViewState private var swipedRow: Data?
    /// The frame of the rows in the scrolling content, for the fold of iPhone Duo.
    @ViewState private var listFrame = CGRect.zero
    /// The height of the first row on iPhone Duo.
    @ViewState private var rowHeight: CGFloat = 0
    /// The number of rows on iPhone Duo.
    @ViewState private var rowCount = 0
    /// The height of the visible part of the list on iPhone Duo.
    @ViewState private var listViewport: CGFloat = 0
    /// The height of the footer of iPhone Duo.
    @ViewState private var footerHeight: CGFloat = 0
    /// The Block or Delete chat confirmation of a row.
    @ViewState private var safetyRequest: SafetyRequest?
    /// Whether VoiceOver focus goes back to the plus when the chats reappear, after a trip to
    /// New chat or Add contact.
    @ViewState private var restoresPlusFocus = false
    /// VoiceOver focus on the plus.
    @AccessibilityFocusState private var isPlusFocused: Bool
    /// VoiceOver focus on a chat, which moves with Chats when iPhone Duo opens or closes.
    @AccessibilityFocusState private var spokenChat: Data?
    /// VoiceOver focus on the Settings gear, after Settings closed beside the conversation.
    @AccessibilityFocusState private var isSettingsFocused: Bool
    /// VoiceOver focus on Contacts, after Contacts closed.
    @AccessibilityFocusState private var isContactsFocused: Bool
    /// Whether VoiceOver focus goes back to Contacts when the chats reappear.
    @ViewState private var restoresContactsFocus = false
    /// Where VoiceOver focus goes back after a sheet closed beside the conversation on iPad.
    @Environment(\.padFocusReturn) private var padFocusReturn
    /// Keyboard focus in Search chats, for Shift-Command-F on iPad.
    @FocusState private var isSearchFocused: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.conversationColors) private var conversationColors
    /// The iPad window layout; nil on iPhone, where Chats stays exactly as it was.
    @Environment(\.windowLayout) private var windowLayout
    /// Whether the app runs on iPhone Duo.
    @Environment(\.isDuo) private var isDuo
    @Environment(\.isDuoCover) private var isDuoCover
    /// The seated halves of iPhone Duo; nil in every other pose.
    @Environment(\.duoSeating) private var duoSeating
    /// Whether the system puts bars at the side of the display (the closed iPhone Duo).
    @Environment(\.hasVerticalBar) private var hasVerticalBar
    @Environment(\.usesSideSurface) private var usesSideSurface
    /// Pop's 43 pt Chats heading, scaled with the text size.
    @ScaledMetric(relativeTo: .largeTitle) private var popTitleSize: CGFloat = 43

    /// The search, the filter and the place in the list.
    private var list: ChatsListState {
        keptList ?? ownList
    }

    /// The header and the conversations, refreshed every 30 seconds for the times.
    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            screen(now: max(context.date, Date()))
        }
        .background(MagHopSurface.background.ignoresSafeArea())
        // Beside the conversation on iPhone Duo, Pop's list is white (design/duo/list.css).
        .environment(\.usesSideSurface, isDuo && theme == .pop && windowLayout?.isSplit == true ? true : usesSideSurface)
        .navigationTitle("Chats")
        .modifier(ChatsBar(showsItems: hasBarItems, plus: { creationMenu }, settings: { settingsButton }))
        // The revision is read only while searching, so the chats do not re-render for every
        // conversation change otherwise.
        .task(id: MessageSearchKey(term: searchTerm, revision: searchTerm.isEmpty ? 0 : model.messagesRevision)) {
            await searchMessages(searchTerm)
        }
        .onAppear {
            restoreOpenerFocusIfNeeded()
            restoreSpokenChat()
        }
        .onChange(of: spokenChat) { _, chat in
            if isDuo { list.spokenChat.follow(chat) }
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
        .onChange(of: isSearchFocused) { _, isFocused in
            list.isSearchFocused = isFocused
        }
        .safetyPresentations(model: model, request: $safetyRequest, report: .constant(nil)) { _ in
            swipedRow = nil
        }
        .onChange(of: safetyRequest) { _, request in
            if request == nil { swipedRow = nil }
        }
    }

    /// Brings the VoiceOver focus back to its chat when Chats moved to another place on iPhone Duo.
    private func restoreSpokenChat() {
        guard isDuo, let chat = list.spokenChat.interrupted() else { return }
        Task { @MainActor in
            // After the system's own move to the changed screen.
            try? await Task.sleep(for: .milliseconds(600))
            spokenChat = chat
        }
    }

    /// The screen at a given time: the header pinned above the chats, or scrolling with them
    /// at accessibility text sizes.
    private func screen(now: Date) -> some View {
        let pinsHeader = !dynamicTypeSize.isAccessibilitySize
        let fold = listFold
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
                .padding(.bottom, Self.endMargin + (fold.map { $0.gap + $0.endPadding } ?? 0))
                .coordinateSpace(.named(Self.contentSpace))
            }
            .scrollDismissesKeyboard(.interactively)
            .modifier(ChatsListPlace(list: list, fold: fold))
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.containerSize.height - geometry.contentInsets.bottom
            } action: { _, height in
                // Only the fold needs it, so other devices never render Chats again for it.
                if isDuo { listViewport = height }
            }
            .modifier(PullToRefreshMessages(isEnabled: model.canUseRelays, refresh: refreshMessages))
            .overlay(alignment: .bottom) {
                ChatsSyncResultNotice(model: model)
            }
            if showsDuoFooter {
                duoFooter
                    .onGeometryChange(for: CGFloat.self, of: \.size.height) { footerHeight = $0 }
            } else if windowLayout?.isSplit == true {
                profileFooter
            }
        }
    }

    /// Pull to refresh and Refresh messages: the same check as Try again. The system's refresh
    /// control is released as soon as the check is handed over (or at once while
    /// disconnected); the connection status in the header follows the check from there.
    private func refreshMessages() async {
        await model.retryInboxSync()
    }

    /// The title with the gear and the plus, the connection status across the width below them,
    /// the Announce now receipt, and the recovery of a failed check.
    private func header(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: 10) {
                    chatsTitle
                        // Its descent lies over the 44 pt target of the status.
                        .allowsHitTesting(false)
                    Spacer(minLength: 8)
                    if !hasBarItems {
                        // Beside the conversation on iPhone Duo, Settings is in the footer.
                        if !showsDuoFooter {
                            settingsButton
                        }
                        creationMenu
                    }
                }
                .background {
                    if windowLayout != nil {
                        keyboardShortcuts
                    }
                }
                // The gear and the plus keep their whole targets where the status reaches them.
                .zIndex(1)
                ChatsConnectionButton(
                    model: model, openConnection: { navigate(.connection) }, refresh: refreshMessages
                )
                // The text sits close to the title and the search; its target takes the space.
                .padding(.top, -12)
                .padding(.bottom, -11)
            }
            AnnounceReceiptLine(model: model, now: now)
            ChatsRecovery(model: model)
        }
    }

    /// The Chats heading. Pop: 43 pt black, tight, cobalt in Light and ink in Dark, with the
    /// three strokes at its top trailing corner. Glass: the original bold large title. One view
    /// for both themes, so switching keeps the scroll position and focus.
    private var chatsTitle: some View {
        let pop = theme == .pop
        let palette = theme.palette(for: scheme)
        // iPhone Duo: 54 pt beside the conversation and 64 pt on its own, in both themes. At
        // accessibility text sizes the title grows enough by itself, and must stay on one line.
        let enlarged = isDuo && !dynamicTypeSize.isAccessibilitySize
        let size = enlarged ? popTitleSize * (windowLayout?.isSplit == true ? 54 : 64) / 43 : popTitleSize
        return Text("Chats")
            .font(pop || isDuo ? .system(size: size, weight: theme.chatsTitleWeight) : .largeTitle.weight(theme.chatsTitleWeight))
            .tracking(pop || isDuo ? -0.05 * size : 0)
            // At the largest text it shrinks beside the buttons instead of breaking the word.
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .foregroundStyle(pop ? AnyShapeStyle(palette.chatsTitle) : AnyShapeStyle(.primary))
            .overlay(alignment: .topTrailing) {
                // The strokes: 0.68 × 0.6 em, 0.51 em past the trailing edge, 0.19 em above
                // the line box of the reference, which sets them on a 1.0 line height.
                ChatsTitleRays()
                    .stroke(isDuo ? palette.ink : theme.chatsRays(dark: scheme == .dark), style: StrokeStyle(lineWidth: size * 0.068, lineCap: .round))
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

    /// Whether the plus and Settings are in the system's bar at the side of the closed iPhone Duo.
    /// Beside the conversation they stay with the list they act on.
    private var hasBarItems: Bool {
        isDuo && hasVerticalBar && windowLayout?.isSplit != true
    }

    /// Whether Settings and Show my code are under the chats: on the inner display of iPhone
    /// Duo, beside the conversation or alone, unless the system's bar holds the items.
    private var showsDuoFooter: Bool {
        isDuo && (windowLayout?.isSplit == true || (!isDuoCover && !hasBarItems))
    }

    /// The space after the last row.
    private static let endMargin: CGFloat = 24
    /// The coordinate space of the scrolling content.
    nonisolated private static let contentSpace = "chats-content"

    /// The fold that the rows keep clear of while iPhone Duo is seated; nil elsewhere, in the
    /// results of a search, and at accessibility text sizes, where the header scrolls too.
    private var listFold: DuoListFold? {
        guard let duoSeating, let listRows, searchTerm.isEmpty, !dynamicTypeSize.isAccessibilitySize else { return nil }
        let footer = showsDuoFooter ? footerHeight : 0
        // The list ends where the free space does, above the footer.
        let foldTop = listViewport + footer - (duoSeating.availableEnd - duoSeating.seats.above.maxY)
        return DuoListFold(
            rows: listRows, foldTop: foldTop, strip: duoSeating.seats.below.minY - duoSeating.seats.above.maxY,
            viewport: listViewport, margin: Self.endMargin
        )
    }

    /// The measured rows; nil before the first layout.
    private var listRows: DuoListFold.Rows? {
        guard rowHeight > 0, listFrame.height > 0 else { return nil }
        return DuoListFold.Rows(start: listFrame.minY, height: listFrame.height, rowHeight: rowHeight, count: rowCount)
    }

    /// Whether the refresh button is beside the filters: in the split window of the iPad and
    /// on the inner display of iPhone Duo. The cover display checks by pulling the chats down.
    private var showsRefreshButton: Bool {
        ((isDuo && !isDuoCover) || windowLayout?.isSplit == true) && model.canUseRelays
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
        let fold = listFold
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(chats.enumerated()), id: \.element.id) { index, chat in
                if index > 0, rowSizes.hasSeparators {
                    // Aligned with the names: the avatar plus the 14 pt gap.
                    rowSeparator
                        .clear(of: fold, isDuo: isDuo, isSeparator: true)
                }
                chatRow(chat, now: now)
                    .onGeometryChange(for: CGFloat.self, of: \.size.height) { height in
                        if isDuo, index == 0 { rowHeight = height }
                    }
                    .clear(of: fold, isDuo: isDuo)
            }
        }
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .named(Self.contentSpace))
        } action: { frame in
            if isDuo { listFrame = frame }
        }
        .onChange(of: chats.count, initial: true) { _, count in
            if isDuo { rowCount = count }
        }
    }

    /// The words of the search field, trimmed.
    private var searchTerm: String {
        list.query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The results of a search (`mvp-chat-search-*` boards): the matching chats under Chats,
    /// then Messages with the messages of all chats whose visible text matches, newest first;
    /// empty sections are omitted. Nothing replaces the chats while the first message search
    /// for new words is still running, so No matches never flashes.
    @ViewBuilder
    private func searchResults(chats: [ChatSummary], term: String, now: Date) -> some View {
        let hits = list.hitsQuery == term ? shownHits() : nil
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
        guard list.unreadOnly else { return list.messageHits }
        return list.messageHits.filter { model.peer($0.peer).unreadCount > 0 }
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
                    list.messageHits = await model.searchMessages(term)
                    list.hitsQuery = term
                }
            }
        } label: {
            MessageSearchRow(
                hit: hit, peer: model.peerWithAlias(hit.peer), name: model.titleName(hit.peer), query: term, now: now
            )
            .duoTextColors()
            .padding(.vertical, rowSizes.margin)
            .background(MagHopSurface.background)
        }
        .buttonStyle(.plain)
    }

    /// Searches the text of all chats for `term` after a 150 ms pause in typing; a new term or
    /// a changed conversation cancels a search still waiting or running.
    private func searchMessages(_ term: String) async {
        guard !term.isEmpty else {
            list.messageHits = []
            list.hitsQuery = ""
            return
        }
        try? await Task.sleep(nanoseconds: 150_000_000)
        guard !Task.isCancelled else { return }
        let hits = await model.searchMessages(term)
        guard !Task.isCancelled else { return }
        list.messageHits = hits
        list.hitsQuery = term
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
            ChatRow(chat: chat, now: now, isLinkOpen: model.isDirectLinkOpen(destination), isMuted: muted, toneScheme: scheme)
                .duoTextColors(isSelected: selection == destination)
                .padding(.vertical, rowSizes.margin)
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
                .accessibilityFocused($spokenChat, equals: destination)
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
            .padding(.leading, rowSizes.avatar + 14)
    }

    /// The sizes of the rows on this device.
    private var rowSizes: ChatRowSizes {
        ChatRowSizes(theme: theme, isDuo: isDuo, isSplit: windowLayout?.isSplit == true)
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
        let term = list.query.trimmingCharacters(in: .whitespacesAndNewlines)
        return chats.filter { chat in
            guard !list.unreadOnly || chat.peer.unreadCount > 0 else { return false }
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
            if hasBarItems {
                Label("Settings", systemImage: "gearshape")
            } else if showsDuoFooter {
                footerSymbol("gearshape")
            } else {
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
        }
        .modifier(HeaderButtonStyle(barTint: hasBarItems ? conversationColors.headerGlyph : nil))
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
            if hasBarItems {
                Label {
                    Text("New chat or add contact")
                } icon: {
                    barPlus(fill: plusFill, symbol: pop ? palette.inkOnLime : .white)
                }
            } else {
                Image(systemName: "plus")
                    .font(.system(size: 22, weight: pop ? .bold : .semibold))
                    .foregroundStyle(pop ? palette.inkOnLime : .white)
                    .frame(width: Self.plusSize, height: Self.plusSize)
                    .background(plusFill, in: Circle())
                    .contentShape(Circle())
            }
        }
        .menuOrder(.fixed)
        .menuIndicator(.hidden)
        .modifier(HeaderButtonStyle(barTint: hasBarItems ? plusFill : nil))
        .accessibilityLabel("New chat or add contact")
        .accessibilityFocused($isPlusFocused)
    }

    /// The plus on its disc for the system's bar, as a picture with its own colors: the bar
    /// paints symbols in the tint alone, and lime on a light bar is hard to see.
    private func barPlus(fill: Color, symbol: Color) -> Image {
        #if os(iOS)
        let side = MagHopStyle.minimumTarget
        let picture = UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { context in
            UIColor(fill).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 0, y: 0, width: side, height: side))
            let weight = UIImage.SymbolConfiguration(pointSize: 21, weight: .semibold)
            guard let plus = UIImage(systemName: "plus", withConfiguration: weight)?
                .withTintColor(UIColor(symbol), renderingMode: .alwaysOriginal) else { return }
            plus.draw(at: CGPoint(x: (side - plus.size.width) / 2, y: (side - plus.size.height) / 2))
        }
        return Image(uiImage: picture.withRenderingMode(.alwaysOriginal))
        #else
        return Image(systemName: "plus")
        #endif
    }

    /// The fill of the plus: Pop's lime, Glass's blue.
    private var plusFill: Color {
        let palette = theme.palette(for: scheme)
        if theme == .pop { return palette.lime }
        return isDuo ? palette.action : MagHopStyle.accent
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
            if !showsRefreshButton, model.canUseRelays {
                Button("Refresh messages") { Task { await refreshMessages() } }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(!model.canRefreshInbox)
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
                                .magHopSupportingText()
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
                        .magHopSupportingText()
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

    /// The footer beside the conversation on iPhone Duo (design/duo/list.css, `footer`): Settings,
    /// which has My profile, and Show my code.
    private var duoFooter: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 9) {
                settingsButton
                Button {
                    navigate(.myCard)
                } label: {
                    footerSymbol("qrcode")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Show my code")
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .background(MagHopSurface.background)
    }

    /// A symbol of the iPhone Duo footer in its 44 pt target: ink in Pop, the accent in Glass.
    private func footerSymbol(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 21, weight: .medium))
            .foregroundStyle(conversationColors.headerGlyph)
            .frame(width: MagHopStyle.minimumTarget, height: MagHopStyle.minimumTarget)
            .contentShape(Rectangle())
    }

    /// The diameter of the plus.
    private static let plusSize: CGFloat = 48

    /// Opens New chat or Add contact from the plus menu; VoiceOver focus returns to the plus
    /// when the chats reappear.
    private func open(_ route: MainRoute) {
        restoresPlusFocus = true
        navigate(route)
    }

    /// Opens the saved contacts; VoiceOver focus returns to the button when the chats reappear.
    private func openContacts() {
        restoresContactsFocus = true
        navigate(.contacts)
    }

    /// Moves VoiceOver focus back to the plus or Contacts after a trip to what they open, once
    /// the push back has settled.
    private func restoreOpenerFocusIfNeeded() {
        let restoresContacts = restoresContactsFocus
        guard restoresPlusFocus || restoresContacts else { return }
        restoresPlusFocus = false
        restoresContactsFocus = false
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            if restoresContacts {
                isContactsFocused = true
            } else {
                isPlusFocused = true
            }
        }
    }

    /// Moves VoiceOver focus back to the plus, the gear or Contacts once a sheet over the chats
    /// has finished closing.
    private func returnFocus(_ target: PadFocusReturn.Target?) {
        guard target == .plus || target == .settings || target == .contacts else { return }
        restoresPlusFocus = false
        restoresContactsFocus = false
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            switch target {
            case .plus: isPlusFocused = true
            case .contacts: isContactsFocused = true
            default: isSettingsFocused = true
            }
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
                .magHopSupportingText()
                .accessibilityHidden(true)
            TextField("Search chats", text: Bindable(list).query, prompt: searchPrompt)
                .autocorrectionDisabled()
                .focused($isSearchFocused)
                .accessibilityLabel("Search chats")
            if !list.query.isEmpty {
                Button {
                    list.query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .magHopSupportingText()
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

    /// The placeholder of the search field, in the color of supporting text.
    private var searchPrompt: Text {
        let prompt = Text("Search chats")
        let color = theme.supportingText(scheme: scheme, contrast: contrast, isPhone: MagHopDevice.isPhone)
        return color.map { prompt.foregroundStyle($0) } ?? prompt
    }

    /// The All / Unread chips, then Contacts and the refresh button at the trailing edge; at
    /// accessibility text sizes those two have a row of their own.
    private var filters: some View {
        let isLarge = dynamicTypeSize.isAccessibilitySize
        let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 0))
        return layout {
            filterChips
            if !isLarge { Spacer(minLength: 6) }
            HStack(spacing: 0) {
                contactsButton
                if showsRefreshButton {
                    if isLarge { Spacer(minLength: 8) }
                    ChatsRefreshButton(model: model, refresh: refreshMessages)
                }
            }
            .layoutPriority(1)
        }
    }

    /// The All / Unread chips; Unread carries the number of unread chats.
    private var filterChips: some View {
        // The iPad's column has room for the word Contacts only beside tighter chips.
        let isNarrow = windowLayout?.isSplit == true && !isDuo
        return HStack(spacing: isNarrow ? 6 : 8) {
            MagHopFilterChip(title: "All", count: nil, isSelected: !list.unreadOnly, isNarrow: isNarrow) {
                list.unreadOnly = false
            }
            MagHopFilterChip(title: "Unread", count: model.unreadChatCount, isSelected: list.unreadOnly, isNarrow: isNarrow) {
                list.unreadOnly = true
            }
            .accessibilityLabel("Unread chats, \(model.unreadChatCount)")
        }
        .layoutPriority(2)
    }

    /// Contacts, which opens the saved contacts and leaves the filters as they are. Only its
    /// symbol shows where the word has no room, and beside the conversation on iPhone Duo.
    private var contactsButton: some View {
        Button(action: openContacts) {
            ContactsEntryLabel(showsTitle: !(isDuo && windowLayout?.isSplit == true))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Contacts")
        .accessibilityFocused($isContactsFocused)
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
            // Also before the first conversation (`mvp-empty`).
            Button(action: openContacts) {
                ContactsEntryLabel(font: .headline)
                    .frame(maxWidth: .infinity, minHeight: MagHopStyle.actionHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Contacts")
            .accessibilityFocused($isContactsFocused)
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
                title: searchTerm.isEmpty ? (list.unreadOnly ? "No unread chats" : "No matching chats") : "No matches",
                message: searchTerm.isEmpty ? "Try another search or show all chats." : "Try another name or message, or show all chats."
            )
            MagHopSecondaryButton(title: "Show all chats") {
                list.query = ""
                list.unreadOnly = false
            }
        }
    }
}

/// The sizes of a row in Chats: Pop's and Glass's, and those of iPhone Duo in both themes
/// (design/duo/list.css: 56 pt avatars in 70 pt rows with separators when closed, 50 pt avatars in
/// 65 pt rows without them beside the conversation).
struct ChatRowSizes: Equatable {
    /// The diameter of the avatar.
    let avatar: CGFloat
    /// The space above and below the row.
    let margin: CGFloat
    /// Whether a line divides two rows.
    let hasSeparators: Bool

    /// The sizes on a device, beside the conversation when `isSplit` is set.
    init(theme: MagHopTheme, isDuo: Bool, isSplit: Bool) {
        avatar = isDuo ? (isSplit ? 50 : 56) : theme.listAvatarSize
        margin = isDuo ? (isSplit ? 7.5 : 7) : (theme == .pop ? 11 : 9)
        hasSeparators = !(isDuo && isSplit)
    }
}

/// The navigation bar of Chats: hidden, since Chats has a header of its own, except on the closed
/// iPhone Duo. There the plus and Settings are toolbar items, a title with a symbol each, for the
/// bar that the system puts at the side of the display.
private struct ChatsBar<Plus: View, Settings: View>: ViewModifier {
    let showsItems: Bool
    @ViewBuilder let plus: () -> Plus
    @ViewBuilder let settings: () -> Settings

    /// The content with the bar's items, or without a bar. Only values change when iPhone Duo is
    /// found, folded or opened, so the list keeps its place and the search its text.
    func body(content: Content) -> some View {
        #if os(iOS)
        content
            .toolbar(showsItems ? .visible : .hidden, for: .navigationBar)
            .toolbar(removing: showsItems ? .title : nil)
            .navigationBarTitleDisplayMode(showsItems ? .inline : .automatic)
            .toolbar {
                if showsItems {
                    // Its picture is the whole button.
                    ToolbarItem(placement: .primaryAction, content: plus)
                        .sharedBackgroundVisibility(.hidden)
                    ToolbarSpacer(.fixed, placement: .primaryAction)
                    ToolbarItem(placement: .primaryAction, content: settings)
                }
            }
        #else
        content
        #endif
    }
}

/// The style of the plus and Settings: plain in the header, where they draw their own circle, and
/// the system's in its bar.
private struct HeaderButtonStyle: ViewModifier {
    /// The tint in the system's bar; nil in the header.
    let barTint: Color?

    /// The button in its style.
    @ViewBuilder
    func body(content: Content) -> some View {
        if let barTint {
            content.tint(barTint)
        } else {
            content.buttonStyle(.plain)
        }
    }
}

extension EnvironmentValues {
    /// Whether the system puts the bars of this view at the side of the display, as on iPhone
    /// Duo from iOS 27.1; other iPhones and earlier systems never do.
    var hasVerticalBar: Bool {
        if #available(iOS 27.1, macOS 27.1, *) {
            return toolbarVerticalEdge != nil
        }
        return false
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

    @Environment(\.isDuo) private var isDuo
    @Environment(\.windowLayout) private var windowLayout
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme

    /// The avatar, the name and time, and the excerpt.
    var body: some View {
        let excerpt = hit.excerpt(for: query)
        let time = Formatting.listTime(hit.date, now: now)
        HStack(alignment: .center, spacing: 14) {
            LinkedPeerAvatar(peer: peer, size: avatarSize, isLinkOpen: false, hasHeavyInitials: true)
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
                            .magHopSupportingText()
                    }
                }
                Text(attributedExcerpt(excerpt))
                    .font(.subheadline)
                    .magHopSupportingText(otherwise: theme == .pop ? AnyShapeStyle(theme.palette(for: scheme).body) : AnyShapeStyle(.secondary))
                    .lineLimit(large ? nil : 2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                if large {
                    Text(time)
                        .font(.subheadline)
                        .magHopSupportingText()
                }
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.accessibilityText(hit: hit, name: name, time: time, excerpt: excerpt.text))
        .accessibilityHint("Show this message in the conversation")
        .accessibilityAddTraits(.isButton)
    }

    /// The diameter of the avatar, that of the chats.
    private var avatarSize: CGFloat {
        ChatRowSizes(theme: theme, isDuo: isDuo, isSplit: windowLayout?.isSplit == true).avatar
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
    /// The scheme of the avatar's tone: the app's, also in a selected row with light text.
    let toneScheme: ColorScheme

    @Environment(\.isDuo) private var isDuo
    @Environment(\.windowLayout) private var windowLayout
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme

    /// The avatar and the two lines of text.
    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            LinkedPeerAvatar(
                peer: chat.peer, size: avatarSize, isLinkOpen: isLinkOpen, hasHeavyInitials: true, toneScheme: toneScheme
            )
            VStack(alignment: .leading, spacing: isDuo ? 3 : 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(Formatting.peerName(chat.peer))
                        .font((isDuo ? Font.title3 : .headline).weight(theme.listTitleWeight))
                        .foregroundStyle(.primary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                    if !stacksDetails {
                        Spacer(minLength: 8)
                        mutedAndTime
                    }
                }
                HStack(alignment: .center) {
                    previewText
                        .font(isDuo ? .callout : .subheadline)
                        .magHopSupportingText(otherwise: previewStyle)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                    if !stacksDetails {
                        Spacer(minLength: 8)
                        unreadBadge
                    }
                }
                if stacksDetails {
                    HStack {
                        mutedAndTime
                        unreadBadge
                    }
                }
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(.isButton)
    }

    /// The diameter of the avatar.
    private var avatarSize: CGFloat {
        ChatRowSizes(theme: theme, isDuo: isDuo, isSplit: windowLayout?.isSplit == true).avatar
    }

    /// Whether the time and the unread count go under the preview, which leaves the name and the
    /// preview the whole width: at accessibility text sizes on iPhone Duo.
    private var stacksDetails: Bool {
        isDuo && dynamicTypeSize.isAccessibilitySize
    }

    /// The bell of a muted chat and the time of its latest message.
    @ViewBuilder
    private var mutedAndTime: some View {
        if isMuted {
            Image(systemName: "bell.slash.fill")
                .font(.caption)
                .magHopSupportingText()
                .accessibilityHidden(true)
        }
        if let date = chat.time {
            Text(Formatting.listTime(date, now: now))
                .font(.subheadline)
                .magHopSupportingText()
        }
    }

    /// The number of unread messages, if any.
    @ViewBuilder
    private var unreadBadge: some View {
        if chat.peer.unreadCount > 0 {
            MagHopUnreadBadge(count: chat.peer.unreadCount)
        }
    }

    /// The preview color outside Light on iPhone: Pop's body text, Glass's secondary, and the
    /// muted text of iPhone Duo.
    private var previewStyle: AnyShapeStyle {
        theme == .pop && !isDuo ? AnyShapeStyle(theme.palette(for: scheme).body) : AnyShapeStyle(.secondary)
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
