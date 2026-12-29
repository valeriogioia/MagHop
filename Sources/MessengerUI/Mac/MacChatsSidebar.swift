// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import MessengerCore
import SwiftUI

/// The Mac chats list (`chat`, `search`, `unread` and `empty` boards): the Chats heading with
/// the transport status and the one plus menu (New chat, Add contact, Show my code), the
/// search field, the All and Unread filters with Contacts and Check for messages, the
/// conversations, and the profile footer with Show my code and Settings.
///
/// The status describes the whole transport: one healthy server keeps it Connected while
/// another backs off. The avatar dot needs an established direct link. Rows are selected with
/// a click or the arrow keys while the list has focus; the selected address survives a
/// collapse of the sidebar. Search matches names, addresses and visible message text, never
/// transcripts or hidden bodies (the model's message search already excludes them).
struct MacChatsSidebar: View {
    @Bindable var model: MessengerModel
    /// The selected conversation's destination.
    @Binding var selection: Data?
    /// The search field's text, owned by the window so ⇧⌘F can focus it.
    @Binding var query: String
    /// Whether the search field has focus.
    var searchFocused: FocusState<Bool>.Binding
    /// Opens a sheet or window of the main window.
    let perform: (MacCommand) -> Void
    /// Opens a message found by the search in its conversation.
    let openMessage: (Data, UUID, String) -> Void
    /// Opens Settings.
    let openSettings: () -> Void

    @ViewState private var unreadOnly = false
    @ViewState private var messageHits: [MessageSearchHit] = []
    @ViewState private var hitsQuery = ""
    /// The message result chosen with the pointer or the arrow keys, if any: the one selected
    /// item of the results while a message is chosen (audit 10).
    @ViewState private var activeHit: UUID?
    @ViewState private var safetyRequest: SafetyRequest?
    /// Moves the list when arrivals reorder it, so the chats being read keep their place.
    @ViewState private var listPosition = ScrollPosition()
    @ViewState private var listScroll = MacListScroll()
    /// The sidebar's width, which decides where the plus menu sits.
    @ViewState private var width = MacLayout.sidebarIdeal
    @FocusState private var listFocused: Bool
    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme

    /// The active palette: text colors come from it, so they follow the app's scheme.
    private var themePalette: MagHopPalette {
        theme.palette(for: scheme)
    }

    /// The header, the search, the list and the footer.
    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            content(now: context.date)
        }
        .background(sidebarBackground)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task(id: MacSearchKey(term: searchTerm, revision: searchTerm.isEmpty ? 0 : model.messagesRevision)) {
            await searchMessages(searchTerm)
        }
        .onChange(of: searchTerm) { _, _ in
            activeHit = nil
        }
        .safetyPresentations(model: model, request: $safetyRequest, report: .constant(nil))
    }

    /// The sidebar's surface: Pop's side surface (`#FFFFFF` / `#1D1E23`) under the title, the
    /// rows and the footer; Glass's sidebar material.
    @ViewBuilder
    private var sidebarBackground: some View {
        if theme == .pop {
            theme.palette(for: scheme).surface.ignoresSafeArea()
        } else {
            Color.clear
        }
    }

    /// Everything at one time.
    private func content(now: Date) -> some View {
        let all = allChats()
        let chats = filtered(all)
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Spacer()
                MacSidebarToggle(isSidebarShown: true, onHeader: false) { perform(.toggleSidebar) }
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            header
                .padding(.top, 10)
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            if all.isEmpty {
                filters
                    .padding(.horizontal, 12)
                emptyInbox
                Spacer(minLength: 0)
            } else {
                searchField
                    .padding(.horizontal, 12)
                filters
                    .padding(.horizontal, 12)
                    .padding(.top, 10)
                    .padding(.bottom, 6)
                list(chats: chats, now: now)
            }
            footer
                .overlay(alignment: .top) {
                    MacSyncResultNotice(model: model)
                        .alignmentGuide(.top) { $0[.bottom] + 12 }
                }
        }
        // The toggle shares the row of the window controls.
        .ignoresSafeArea(.container, edges: .top)
    }

    // MARK: Header

    /// The Chats heading with the transport and sync status, and the plus menu, under the row of
    /// the window controls and the sidebar toggle. The status is one line in every phase; in a
    /// narrow sidebar it runs below the plus menu, which then stays on the title's row.
    private var header: some View {
        let compact = width < MacLayout.compactStatusBelow
        return VStack(alignment: .leading, spacing: 0) {
            chatsTitle
            MacChatsStatus(model: model, isCompact: compact) { perform(.connection) }
                .padding(.trailing, compact ? -10 : 40)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: compact ? .topTrailing : .trailing) {
            plusMenu
        }
    }

    /// Pop: 32 pt black cobalt (ink in Dark) with the three strokes. Glass: the bold title.
    private var chatsTitle: some View {
        let pop = theme == .pop
        let palette = theme.palette(for: scheme)
        let size: CGFloat = 32
        return Text("Chats")
            .font(.system(size: size, weight: theme.chatsTitleWeight))
            .tracking(pop ? -0.05 * size : 0)
            .foregroundStyle(pop ? AnyShapeStyle(palette.chatsTitle) : AnyShapeStyle(.primary))
            .overlay(alignment: .topTrailing) {
                MacChatsTitleRays()
                    .stroke(theme.chatsRays(dark: scheme == .dark), style: StrokeStyle(lineWidth: size * 0.068, lineCap: .round))
                    .frame(width: size * 0.68, height: size * 0.6)
                    .offset(x: size * 0.51, y: -size * 0.09)
                    .opacity(pop ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .padding(.trailing, pop ? size * 0.51 : 0)
            .accessibilityAddTraits(.isHeader)
    }

    /// The one plus menu: New chat, Add contact and Show my code. Pop: lime with dark ink;
    /// Glass: the accent with white.
    private var plusMenu: some View {
        let pop = theme == .pop
        let palette = theme.palette(for: scheme)
        return Menu {
            Button("New Chat…", systemImage: "bubble.left") { perform(.newChat) }
            Button("Add Contact…", systemImage: "person.badge.plus") { perform(.addContact) }
            Divider()
            Button("Show My Code", systemImage: "qrcode") { perform(.showMyCode) }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 17, weight: pop ? .bold : .semibold))
                .foregroundStyle(pop ? palette.inkOnLime : .white)
                .frame(width: 36, height: 36)
                .background(pop ? palette.lime : MacFill.glassAction, in: Circle())
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .fixedSize()
        .help("New chat, add contact or show my code")
        .accessibilityLabel("New chat, add contact or show my code")
    }

    // MARK: Search and filters

    /// The search field: names, addresses and the visible text of every message.
    private var searchField: some View {
        let pop = theme == .pop
        let palette = theme.palette(for: scheme)
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(themePalette.muted)
                .accessibilityHidden(true)
            TextField("Search chats", text: $query)
                .textFieldStyle(.plain)
                .focused(searchFocused)
                .onSubmit(openFirstResult)
                .onKeyPress(.escape) {
                    guard !query.isEmpty else { return .ignored }
                    query = ""
                    return .handled
                }
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(themePalette.muted)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
        .background(pop ? AnyShapeStyle(palette.fill) : AnyShapeStyle(.quaternary), in: shape)
        .overlay {
            shape.strokeBorder(pop ? palette.hairline : Color.clear, lineWidth: 1)
        }
    }

    /// All, Unread with its count, and Check for messages.
    private var filters: some View {
        HStack(spacing: 6) {
            MacFilterChip(title: "All", count: nil, isSelected: !unreadOnly) {
                unreadOnly = false
            }
            MacFilterChip(title: "Unread", count: model.unreadChatCount, isSelected: unreadOnly) {
                unreadOnly = true
            }
            .accessibilityLabel("Unread chats, \(model.unreadChatCount)")
            Spacer(minLength: 0)
            contactsEntry
            MacCheckForMessagesButton(model: model) { perform(.checkForMessages) }
        }
        .frame(height: 30)
    }

    /// Contacts, which changes no filter: the address book and the word, or in a narrow sidebar
    /// the symbol alone.
    private var contactsEntry: some View {
        Button {
            perform(.contacts)
        } label: {
            HStack(spacing: 5) {
                ContactsSymbol(size: 17)
                if width >= MacLayout.contactsTitleFrom {
                    Text(SavedContactText.title)
                        .font(.system(size: 12, weight: .semibold))
                        .fixedSize()
                }
            }
            .foregroundStyle(MagHopThemedStyle.accent)
            .padding(.horizontal, 4)
            .frame(minWidth: 28, minHeight: 24)
        }
        .buttonStyle(MacSoftButtonStyle(radius: 8))
        .help(SavedContactText.title)
        .accessibilityLabel(SavedContactText.title)
    }

    // MARK: List

    /// The conversations, or the results of a search.
    @ViewBuilder
    private func list(chats: [ChatSummary], now: Date) -> some View {
        let term = searchTerm
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !term.isEmpty, !chats.isEmpty {
                        SectionTitle(text: "Chats")
                            .padding(.horizontal, 12)
                            .padding(.vertical, 4)
                    }
                    ForEach(chats) { chat in
                        row(chat, now: now)
                            .id(chat.peer.destination)
                    }
                    if !term.isEmpty {
                        searchHits(term: term, now: now)
                    }
                    if chats.isEmpty, term.isEmpty || (hitsQuery == term && messageHits.isEmpty) {
                        filteredEmptyState
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, MacListScroll.Geometry.bottomInset)
            }
            .scrollPosition($listPosition)
            .onScrollGeometryChange(for: MacListScroll.Geometry.self) {
                MacListScroll.Geometry(offset: $0.contentOffset.y, height: $0.contentSize.height)
            } action: { _, geometry in
                listScroll.geometry = geometry
            }
            .onChange(of: chats.map(\.peer.destination)) { old, new in
                guard term.isEmpty, let offset = listScroll.geometry.offset(keepingPlaceFrom: old, to: new) else { return }
                listPosition.scrollTo(y: offset)
            }
            .focusable()
            .focusEffectDisabled()
            .focused($listFocused)
            .onMoveCommand { direction in
                move(direction, in: chats, hits: term.isEmpty ? [] : currentHits(), proxy: proxy)
            }
            .onChange(of: selection) { _, destination in
                guard let destination else { return }
                proxy.scrollTo(destination)
            }
        }
    }

    /// Moves the selection one row up or down with the arrow keys, through the chats and then
    /// the message results of a search, as one list: a chat is selected, a message result opens
    /// at its message.
    private func move(_ direction: MoveCommandDirection, in chats: [ChatSummary], hits: [MessageSearchHit], proxy: ScrollViewProxy) {
        let count = chats.count + hits.count
        guard count > 0 else { return }
        let index: Int? = if let activeHit, let hit = hits.firstIndex(where: { $0.id == activeHit }) {
            chats.count + hit
        } else {
            chats.firstIndex { $0.peer.destination == selection }
        }
        let next: Int
        switch direction {
        case .up: next = max((index ?? 0) - 1, 0)
        case .down: next = min((index ?? -1) + 1, count - 1)
        default: return
        }
        if next < chats.count {
            activeHit = nil
            selection = chats[next].peer.destination
        } else {
            open(hits[next - chats.count])
            proxy.scrollTo(hits[next - chats.count].id)
        }
    }

    /// The message results of the words now in the field; none while they are still searched,
    /// so Return and the arrows never act on the results of earlier words.
    private func currentHits() -> [MessageSearchHit] {
        hitsQuery == searchTerm ? shownHits() : []
    }

    /// Opens a message result at its message, when it is still there and the chat not blocked.
    private func open(_ hit: MessageSearchHit) {
        activeHit = hit.id
        let current = model.messages(with: hit.peer).first { $0.id == hit.messageID }
        if current != nil, !model.isBlocked(hit.peer) {
            openMessage(hit.peer, hit.messageID, searchTerm)
        }
    }

    /// One conversation row; the selected one in the theme's selection color.
    private func row(_ chat: ChatSummary, now: Date) -> some View {
        let destination = chat.peer.destination
        let name = model.titleName(destination)
        let muted = model.isMuted(destination)
        // While a message result is chosen, it is the one selected item of the results.
        let selected = selection == destination && activeHit == nil
        return Button {
            activeHit = nil
            selection = destination
            listFocused = true
        } label: {
            MacChatRow(
                chat: chat,
                now: now,
                isLinkOpen: model.isDirectLinkOpen(destination),
                isMuted: muted,
                isSelected: selected
            )
        }
        .buttonStyle(MacRowButtonStyle(isSelected: selected))
        .contextMenu {
            MuteMenu(model: model, destination: destination, name: name)
            Divider()
            Button(role: .destructive) {
                safetyRequest = .block(destination)
            } label: {
                Label("Block \(name)…", systemImage: "nosign")
            }
            Button(role: .destructive) {
                safetyRequest = .deleteChat(destination)
            } label: {
                Label("Delete Chat…", systemImage: "trash")
            }
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// The Messages section of a search: visible text of every conversation, newest first.
    @ViewBuilder
    private func searchHits(term: String, now: Date) -> some View {
        let hits = currentHits()
        if !hits.isEmpty {
            SectionTitle(text: "Messages")
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 4)
            ForEach(hits) { hit in
                Button {
                    open(hit)
                    listFocused = true
                } label: {
                    MessageSearchRow(
                        hit: hit, peer: model.peerWithAlias(hit.peer), name: model.titleName(hit.peer), query: term, now: now
                    )
                    .padding(.vertical, 6)
                    .padding(.horizontal, 8)
                }
                .buttonStyle(MacRowButtonStyle(isSelected: activeHit == hit.id))
                .id(hit.id)
                .accessibilityAddTraits(activeHit == hit.id ? .isSelected : [])
            }
        }
    }

    /// Return in the search field opens the chosen message result, else the first chat, else
    /// the first message result of the words now in the field.
    private func openFirstResult() {
        let hits = currentHits()
        if let activeHit, let hit = hits.first(where: { $0.id == activeHit }) {
            open(hit)
        } else if let first = filtered(allChats()).first {
            activeHit = nil
            selection = first.peer.destination
            listFocused = true
        } else if let hit = hits.first {
            open(hit)
        }
    }

    // MARK: Footer

    /// The own profile, Show my code and Settings.
    private var footer: some View {
        let name = model.settings.displayName
        return HStack(spacing: 10) {
            Button {
                openSettings()
            } label: {
                HStack(spacing: 10) {
                    OwnProfileAvatar(model: model, size: 32, onCard: true)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(name.isEmpty ? "No public name" : name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(themePalette.ink)
                            .lineLimit(1)
                        Text("My profile")
                            .font(.caption)
                            .foregroundStyle(themePalette.muted)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("My profile, \(name)")
            Spacer(minLength: 4)
            footerButton("Show my code", systemImage: "qrcode") { perform(.showMyCode) }
            footerButton("Settings", systemImage: "gearshape", action: openSettings)
        }
        .padding(.horizontal, 14)
        .frame(height: 54)
        .overlay(alignment: .top) {
            Divider()
        }
    }

    /// A 32 pt icon button of the footer, with its tooltip.
    private func footerButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 15))
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(themePalette.muted)
        .help(title)
        .accessibilityLabel(title)
    }

    // MARK: Empty states

    /// A truly empty inbox: New chat and Show my code.
    private var emptyInbox: some View {
        VStack(spacing: 8) {
            EmptyStateView(
                systemImage: "text.bubble",
                title: "No chats yet",
                message: "Start a chat with a peer or someone whose address you know."
            )
            MagHopPrimaryButton(title: "New chat") { perform(.newChat) }
            MagHopSecondaryButton(title: "Show my code") { perform(.showMyCode) }
        }
        .controlSize(.small)
        .padding(.horizontal, 16)
        .padding(.top, 24)
    }

    /// No chat matches the search or the Unread filter.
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
        .padding(.top, 16)
    }

    // MARK: Data

    /// The trimmed search words.
    private var searchTerm: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Every chat: started threads without messages first, then conversations, most recent first.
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

    /// The chats matching the search (name, address or safe preview) and the Unread filter.
    private func filtered(_ chats: [ChatSummary]) -> [ChatSummary] {
        let term = searchTerm
        return chats.filter { chat in
            guard !unreadOnly || chat.peer.unreadCount > 0 else { return false }
            guard !term.isEmpty else { return true }
            let fields = [Formatting.peerName(chat.peer), chat.peer.destination.hex, chat.lastMessage == nil ? "" : chat.preview]
            return fields.contains {
                $0.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            }
        }
    }

    /// The message results to show: only those of unread chats with Unread selected.
    private func shownHits() -> [MessageSearchHit] {
        guard unreadOnly else { return messageHits }
        return messageHits.filter { model.peer($0.peer).unreadCount > 0 }
    }

    /// Searches the text of all chats after a 150 ms pause; newer words cancel older searches.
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
}

/// What restarts the message search: new words, or a change of any conversation.
private struct MacSearchKey: Equatable {
    let term: String
    let revision: Int
}

/// One conversation of the Mac list: a 40 pt (Pop) or 36 pt (Glass) avatar, the name and the
/// time on one baseline, the safe preview and the unread badge. The selected row uses the
/// theme's selection: cobalt with white text in Pop, the accent in Glass.
struct MacChatRow: View {
    let chat: ChatSummary
    let now: Date
    var isLinkOpen = false
    var isMuted = false
    var isSelected = false

    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The avatar and the two lines.
    var body: some View {
        let pop = theme == .pop
        let palette = theme.palette(for: scheme)
        let primary: Color = isSelected ? .white : palette.ink
        let secondary: Color = isSelected ? MacFill.selectionSecondary : palette.muted
        let large = dynamicTypeSize.isAccessibilitySize
        HStack(alignment: .center, spacing: 11) {
            LinkedPeerAvatar(peer: chat.peer, size: MacLayout.rowAvatar(pop: pop), isLinkOpen: isLinkOpen, hasHeavyInitials: true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(Formatting.peerName(chat.peer))
                        .font(.system(size: 14.5, weight: pop ? .bold : .semibold))
                        .foregroundStyle(primary)
                        .lineLimit(large ? 3 : 1)
                    Spacer(minLength: 6)
                    if isMuted {
                        Image(systemName: "bell.slash.fill")
                            .font(.caption2)
                            .foregroundStyle(secondary)
                            .accessibilityHidden(true)
                    }
                    if let date = chat.time {
                        Text(Formatting.listTime(date, now: now))
                            .font(.system(size: 11.5).monospacedDigit())
                            .foregroundStyle(secondary)
                    }
                }
                HStack(alignment: .center) {
                    preview
                        .font(.system(size: 13))
                        .foregroundStyle(secondary)
                        .lineLimit(large ? 3 : 1)
                    Spacer(minLength: 6)
                    if chat.peer.unreadCount > 0 {
                        MagHopUnreadBadge(count: chat.peer.unreadCount)
                            .scaleEffect(0.8)
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 11)
        .frame(minHeight: MacLayout.chatRowMinimum)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(.isButton)
    }

    /// The preview, after a semibold "Connected · " while a direct link is open.
    private var preview: Text {
        guard isLinkOpen else { return Text(chat.preview) }
        return Text("\(Text("Connected").fontWeight(.semibold)) · \(chat.preview)")
    }

    /// The contact, the link or unread state, the time and the latest safe preview, in one item.
    private var accessibilityText: String {
        var parts = [Formatting.peerName(chat.peer)]
        if isLinkOpen { parts.append("Connected") }
        if isMuted { parts.append("muted") }
        let unread = chat.peer.unreadCount
        if unread > 0 { parts.append(unread == 1 ? "1 unread message" : "\(unread) unread messages") }
        if let date = chat.time { parts.append(Formatting.listTime(date, now: now)) }
        parts.append(chat.preview)
        return parts.joined(separator: ", ")
    }
}

/// The Mac filter chip of the chats list (Boards.html#system, `chat` board): a 24 pt capsule.
/// Pop fills the selected chip with cobalt and the others with the quiet fill; Glass tints the
/// selected chip with the accent. The selected state is a VoiceOver trait.
struct MacFilterChip: View {
    let title: String
    var count: Int?
    let isSelected: Bool
    let select: () -> Void

    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme

    /// The capsule with the title and the optional count.
    var body: some View {
        let pop = theme == .pop
        let palette = theme.palette(for: scheme)
        Button(action: select) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                if let count, count > 0, !isSelected {
                    Text("\(count)")
                        .font(.system(size: 11, weight: .semibold))
                        .monospacedDigit()
                }
            }
            .foregroundStyle(isSelected ? Color.white : palette.ink)
            .padding(.horizontal, 15)
            .frame(minWidth: 46, minHeight: 24)
            .background(isSelected ? MacFill.selection(theme, scheme) : palette.fill, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The press and selection feedback of a sidebar row: immediate, with a rounded fill.
struct MacRowButtonStyle: ButtonStyle {
    let isSelected: Bool

    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme

    /// The row on its selection or pressed fill.
    func makeBody(configuration: Configuration) -> some View {
        let palette = theme.palette(for: scheme)
        let fill: Color = if isSelected {
            MacFill.selection(theme, scheme)
        } else if configuration.isPressed {
            palette.ink.opacity(0.08)
        } else {
            .clear
        }
        configuration.label
            .background(fill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// The three strokes beside Pop's Chats heading (the same artwork as on iOS).
struct MacChatsTitleRays: Shape {
    /// The three strokes scaled into the rectangle.
    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 32
        let sy = rect.height / 28
        var path = Path()
        for (start, end) in [((4.0, 15.0), (7.0, 3.0)), ((11.0, 18.0), (22.0, 5.0)), ((17.0, 24.0), (29.0, 17.0))] {
            path.move(to: CGPoint(x: rect.minX + start.0 * sx, y: rect.minY + start.1 * sy))
            path.addLine(to: CGPoint(x: rect.minX + end.0 * sx, y: rect.minY + end.1 * sy))
        }
        return path
    }
}
#endif
