// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Carries out the keys of a searched list of active peers (`ActivePeerSearchModel.press`).
@MainActor
struct ActivePeerSearchKeys {
    let search: ActivePeerSearchModel
    let peers: ActivePeerActionsModel
    let focus: ActivePeerListFocus
    /// Opens New chat with the words of the search.
    let openNewChat: (NewChatSearch) -> Void

    /// Answers a key with the people listed now.
    ///
    /// - Returns: Whether the key was for the list; false leaves it to the system.
    func press(_ key: ActivePeerKey) -> Bool {
        let result = search.press(
            key, focus: focus.current, isChoiceOpen: peers.selection != nil, in: search.results(now: Date())
        )
        switch result {
        case .ignored: return false
        case .handled: break
        case .focus(.screen):
            // The title takes no keys, so the focus only leaves the list.
            focus.move(to: nil)
            focus.voiceOver.wrappedValue = .screen
        case .focus(let target): focus.move(to: target)
        case .open(let row):
            // The focus comes back to this person after the choice.
            focus.marked.wrappedValue = .row(row.destination)
            peers.open(row)
        case .newChat(let words): openNewChat(words)
        case .stepBack: peers.stepBack()
        }
        return true
    }
}

/// The card in place of the rows (`peer-search-none`, `-address`, `-zero`, `-offline`): why
/// nobody is listed, and New chat for words or an address that match nobody.
struct ActivePeersEmptyCard: View {
    let results: ActivePeerResults
    let focus: ActivePeerListFocus
    /// Opens New chat with the words of the search.
    let openNewChat: (NewChatSearch) -> Void

    @Environment(\.magHopSettingsPane) private var settingsPane
    @Environment(\.isDuo) private var isDuo
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// A row on iPhone while there are no people, a centered card in every other case.
    var body: some View {
        let surface = ActivePeerSurface(isDuo: isDuo)
        RowGroup {
            if surface == .phone, results.offer == nil {
                CardRow(
                    systemImage: Self.networkSymbol, title: results.title ?? "", subtitle: results.message(on: surface)
                )
                .accessibilityElement(children: .combine)
            } else {
                card(surface)
            }
        }
    }

    /// The symbol of the network.
    private static let networkSymbol = "point.3.connected.trianglepath.dotted"

    /// The title, the reason or the full address, and the offer.
    private func card(_ surface: ActivePeerSurface) -> some View {
        VStack(spacing: 4) {
            VStack(spacing: 4) {
                if surface == .duo, !dynamicTypeSize.isAccessibilitySize {
                    Image(systemName: symbol)
                        .font(.system(size: 24))
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 4)
                        .accessibilityHidden(true)
                }
                Text(results.title ?? "")
                    .font(settingsPane ? .system(size: 14, weight: .bold) : .headline)
                if surface == .phone, let address = results.fullAddress {
                    fullAddress(address)
                } else if let message = results.message(on: surface) {
                    Text(message)
                        .font(settingsPane ? .system(size: 13) : .subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            if let words = results.offer {
                offer(words, surface: surface)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
        .padding(.top, 20)
        .padding(.bottom, results.offer != nil && surface != .wide ? 8 : 18)
    }

    /// The symbol over the title on iPhone Duo.
    private var symbol: String {
        switch results.state {
        case .noPeers, .people: "person.2"
        case .noMatch, .unlistedAddress: "magnifyingglass"
        case .connecting, .disconnected: Self.networkSymbol
        }
    }

    /// The 32 digits in two lines, which read left to right and are spoken in groups of four.
    private func fullAddress(_ address: String) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                Text(AddressCard.wrappable(address))
            } else {
                Text(verbatim: "\(address.prefix(16))\n\(address.dropFirst(16))")
            }
        }
        .font(.system(.subheadline, design: .monospaced))
        .foregroundStyle(.secondary)
        .environment(\.layoutDirection, .leftToRight)
        .padding(.top, 4)
        .accessibilityLabel(Data(hex: address).map(ActivePeerText.spokenAddress) ?? address)
    }

    /// Search in New chat, or Review in New chat for a complete address.
    @ViewBuilder
    private func offer(_ words: NewChatSearch, surface: ActivePeerSurface) -> some View {
        if surface == .wide {
            Button(words.actionTitle) { openNewChat(words) }
                .buttonStyle(ActivePeerCommandStyle(isMain: false))
                .fixedSize()
                #if os(macOS)
                .modifier(MacPeerOfferKeyboard(keyboard: focus.keyboard) { openNewChat(words) })
                #endif
                .overlay { offerRing }
                .focused(focus.keyboard, equals: .offer)
                .padding(.top, 8)
        } else {
            Button { openNewChat(words) } label: {
                QuietButtonLabel(title: words.actionTitle)
            }
            .buttonStyle(.plain)
            .overlay { offerRing }
            .focused(focus.keyboard, equals: .offer)
        }
    }

    /// The ring of the offer that the arrows reached from the field.
    @ViewBuilder
    private var offerRing: some View {
        if focus.marked.wrappedValue == .offer, focus.current == .offer {
            Capsule()
                .strokeBorder(MagHopThemedStyle.accent, lineWidth: 2.5)
                .padding(-4)
        }
    }
}

extension ActivePeerSearchModel {
    /// Whether the field stands below the navigation bar with only the results under it: on
    /// iPhone from the first tap on the field to Done, also while a choice is open.
    var isPinned: Bool { isEditing && MagHopDevice.isPhone }
}

extension ActivePeerResults {
    /// What the empty pane beside the list of iPhone Duo says.
    var paneGuide: String {
        if total == 0 { return "You can still find people you heard earlier in New chat." }
        return matches.isEmpty
            ? "New chat can also find people you heard earlier." : "Choose a person to check their address."
    }
}

extension View {
    /// Keeps the first person in view in place, by address, while people come, go and move in
    /// the list that this scroll view holds. New words start at the top again. The content needs
    /// `activePeerRowSpace()`.
    func keepsActivePeerInPlace(_ results: ActivePeerResults) -> some View {
        modifier(ActivePeerPlaceKeeper(results: results))
    }

    /// The content of a scroll view, in which the rows measure their places.
    func activePeerRowSpace() -> some View {
        coordinateSpace(.named(ActivePeerRowPlaces.space))
    }

    /// Reports the place of a row to the scroll view that keeps it.
    func activePeerRowPlace(_ destination: Data) -> some View {
        modifier(ActivePeerRowPlaceReporter(destination: destination))
    }
}

/// See `keepsActivePeerInPlace(_:)`.
private struct ActivePeerPlaceKeeper: ViewModifier {
    let results: ActivePeerResults
    @ViewState private var position = ScrollPosition()

    /// The scroll view, which moves with the person at its top.
    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .modifier(ActivePeerPlaceFollower(results: results, position: $position))
            .onChange(of: results.query) { position.scrollTo(edge: .top) }
    }
}

/// Scrolls `position` with the first person in view when the list changes above them.
private struct ActivePeerPlaceFollower: ViewModifier {
    let results: ActivePeerResults
    @Binding var position: ScrollPosition
    @ViewState private var places = ActivePeerRowPlaces()

    /// The scroll view, whose rows report their places.
    func body(content: Content) -> some View {
        content
            .environment(\.activePeerRowPlaces, places)
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, offset in
                places.offset = offset
            }
            .onScrollPhaseChange { _, phase in
                places.isMoving = phase.isScrolling
            }
            .onChange(of: results) { previous, results in
                places.keep(among: previous.query == results.query ? results.destinations : [])
            }
            .onAppear {
                places.move = { position.scrollTo(y: $0) }
            }
    }
}

/// See `activePeerRowPlace(_:)`.
private struct ActivePeerRowPlaceReporter: ViewModifier {
    let destination: Data
    @Environment(\.activePeerRowPlaces) private var places

    /// The row, measured in the content of its scroll view.
    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .named(ActivePeerRowPlaces.space))
        } action: { frame in
            places?.report(frame, of: destination)
        }
    }
}

/// Where the rows of a list stand in its scroll view, so that the list can follow one of them.
/// Not observed: the rows report their places while they are laid out.
@MainActor
final class ActivePeerRowPlaces {
    /// The name of the coordinate space of the content.
    nonisolated static let space = "activePeerRows"

    /// How far the list is scrolled.
    var offset: CGFloat = 0
    /// Whether a finger moves the list or it still coasts: it then goes where the finger sent it.
    var isMoving = false
    /// The person to keep in place, with the top of the row before the change.
    var kept: (destination: Data, top: CGFloat)?
    /// Scrolls the list.
    var move: (CGFloat) -> Void = { _ in }
    /// The top and the height of each row, by address, measured from the top of the content.
    private var rows: [Data: (top: CGFloat, height: CGFloat)] = [:]

    /// Before a new list is laid out, chooses the first person in view who stays in it. While the
    /// top of the list shows, it stays there, so the newest person shows too.
    func keep(among destinations: [Data]) {
        let staying = Set(destinations)
        kept = nil
        if !isMoving, let first = rows.values.map(\.top).min(), first < offset {
            kept = rows.filter { $0.value.top + $0.value.height > offset && staying.contains($0.key) }
                .min { $0.value.top < $1.value.top }
                .map { ($0.key, $0.value.top) }
        }
        rows = rows.filter { staying.contains($0.key) }
    }

    /// Before a row changes its height, for a personal status that comes or goes, chooses the first
    /// person in view as a new list does. Everybody stays.
    func keepForNewHeight() {
        keep(among: Array(rows.keys))
    }

    /// Notes the place of a row, and scrolls by as much as the person kept in place moved.
    func report(_ frame: CGRect, of destination: Data) {
        rows[destination] = (frame.minY, frame.height)
        guard let kept, kept.destination == destination, abs(frame.minY - kept.top) > 0.5 else { return }
        self.kept = nil
        move(max(0, offset + frame.minY - kept.top))
    }
}

extension EnvironmentValues {
    /// Where the rows of the active peers report their places; nil in a list that keeps nobody
    /// in place.
    @Entry var activePeerRowPlaces: ActivePeerRowPlaces?
}

/// A screen with a list of active peers that can be searched in place, on iPhone and iPad:
/// Connection and a server's details (`mvp-peer-search*`, `peer-search-*`).
///
/// The search field stands above the list. On iPhone it moves below the navigation bar while it
/// is edited: what stands around the list leaves, and only the results scroll above the keyboard.
/// The field is the same view in both places, so the caret and the keyboard stay as they are.
struct ActivePeerSearchScreen<Above: View, Below: View>: View {
    /// The title in the bar while searching.
    let title: String
    let search: ActivePeerSearchModel
    let peers: ActivePeerActionsModel
    let focus: ActivePeerListFocus
    let now: Date
    /// Whether the section shows; a search that is going on keeps it.
    var showsSection = true
    /// The space between the groups.
    var spacing: CGFloat = MagHopStyle.groupGap
    /// The space over the first group and under the last one.
    var margins = (top: CGFloat(12), bottom: CGFloat(24))
    /// What stands above the list.
    @ViewBuilder let above: Above
    /// What stands below the list.
    @ViewBuilder let below: Below

    /// The place on the screen, restored after a search.
    @ViewState private var position = ScrollPosition()
    /// The place on the screen when the search began.
    @ViewState private var place = ActivePeerSearchPlace()
    /// How far the screen is scrolled while searching, to bring the field below the bar. The
    /// field keeps its place in the content, so only the scrolling moves it.
    @ViewState private var lift: CGFloat = 0
    /// The height between the bars and the keyboard.
    @ViewState private var viewport: CGFloat = 0
    @Environment(\.pushRoute) private var pushRoute
    @Environment(\.activePeerSplit) private var split
    @Environment(\.isDuo) private var isDuo
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The most the list grows to on iPad: its rows scroll inside the group.
    private var maxHeight: CGFloat? {
        MagHopDevice.isPhone ? nil : dynamicTypeSize.isAccessibilitySize ? 440 : 220
    }

    /// The groups in one scroll view, with the keys and the VoiceOver count of the search.
    var body: some View {
        let results = search.results(now: now)
        let isPinned = search.isPinned
        ScrollView {
            VStack(alignment: .leading, spacing: spacing) {
                if !isPinned {
                    VStack(alignment: .leading, spacing: spacing) { above }
                }
                if showsSection || search.isEditing {
                    section(results, isPinned: isPinned)
                }
                if !isPinned {
                    VStack(alignment: .leading, spacing: spacing) { below }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, MagHopStyle.screenInset)
            .padding(.top, isPinned ? lift + Self.fieldGap : margins.top)
            .padding(.bottom, isPinned ? 0 : margins.bottom)
            .frame(height: isPinned ? lift + viewport : nil, alignment: .top)
            // Fewer results must not pull the field down where it stays among the groups.
            .frame(minHeight: search.isEditing && !isPinned ? lift + viewport : nil, alignment: .top)
            // Room for the keyboard to go away: a shorter content would pull the field down.
            .padding(.bottom, isPinned ? 600 : 0)
            .coordinateSpace(.named(ActivePeerSearchPlace.space))
            .activePeerRowSpace()
        }
        .scrollPosition($position)
        .modifier(ActivePeerPlaceFollower(results: results, position: $position))
        .scrollDisabled(isPinned)
        // Nothing passes under the bar while the field stands below it.
        .scrollEdgeEffectHidden(isPinned, for: .top)
        .scrollDismissesKeyboard(.never)
        // The size of the scroll view leaves out what the bars and the keyboard cover.
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { viewport = $0 }
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top
        } action: { _, offset in
            place.offset = offset
            // On iPad the screen scrolls while searching too.
            if search.isPinned { holdField() }
        }
        .background { findShortcut(isOn: results.showsField) }
        .toolbar { searchBar(isPinned: isPinned) }
        .onChange(of: focus.keyboard.wrappedValue) { previous, current in
            follow(from: previous, to: current)
        }
        .onChange(of: peers.selection?.destination) { _, chosen in
            // The keyboard goes away under the choice; the results stay as they are.
            if chosen != nil, focus.keyboard.wrappedValue == .field { focus.keyboard.wrappedValue = nil }
        }
        .onChange(of: results.focus(keeping: focus.current)) { _, kept in
            if peers.selection == nil, focus.current != kept { focus.move(to: kept) }
        }
        // Typing goes back from the row to the field.
        .onChange(of: search.text) { focus.marked.wrappedValue = nil }
        .onChange(of: isPinned) { _, isPinned in
            if !isPinned { returnToPlace() }
        }
        .onChange(of: search.announcement) { _, announcement in
            if let announcement { Self.speak(announcement.text) }
        }
        .onDisappear { search.cancelAnnouncement() }
        .onAppear { place.isUnderNewChat = false }
        #if DEBUG
        .task {
            if await PeerSearchBoard.play(search) { focus.keyboard.wrappedValue = .field }
        }
        #endif
    }

    // MARK: - The section

    /// The field, the heading and the people; while the field is pinned, the last two scroll
    /// under it.
    private func section(_ results: ActivePeerResults, isPinned: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if results.showsField {
                field(isPinned: isPinned)
                    .onGeometryChange(for: CGFloat.self) { proxy in
                        proxy.frame(in: .named(ActivePeerSearchPlace.space)).minY
                    } action: { top in
                        if !search.isPinned { place.fieldTop = top }
                    }
            }
            if isPinned {
                ScrollView {
                    list(results)
                        .padding(.horizontal, MagHopStyle.screenInset)
                        .padding(.bottom, 16)
                        .activePeerRowSpace()
                }
                .scrollDismissesKeyboard(.never)
                .scrollsToMarkedPeer(focus)
                .keepsActivePeerInPlace(results)
                .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, offset in
                    // The list goes back to its top while it leaves the screen.
                    if search.isPinned { place.resultsOffset = max(0, offset) }
                }
                .padding(.horizontal, -MagHopStyle.screenInset)
            } else {
                list(results)
            }
        }
    }

    /// The field of New chat, on iPhone Duo with Done beside it.
    private func field(isPinned: Bool) -> some View {
        HStack(spacing: 12) {
            ContactSearchField(
                label: ActivePeerSearchText.fieldLabel, prompt: ActivePeerSearchText.prompt,
                text: Bindable(search).text, focus: focus.keyboard, showsOutline: focus.current == .field
            )
            #if os(iOS)
            .textInputAutocapitalization(.never)
            #endif
            .submitLabel(.done)
            .onSubmit(finish)
            .modifier(ActivePeerSearchFieldKeys(
                opensFirstMatch: !MagHopDevice.isPhone, isOnRow: focus.current != .field
            ) { keys.press($0) })
            if isPinned, isDuo {
                doneButton
            }
        }
    }

    /// The heading with the people, or why there are none.
    private func list(_ results: ActivePeerResults) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            ActivePeersHeading(results: results, focus: focus)
            if results.matches.isEmpty {
                ActivePeersEmptyCard(results: results, focus: focus, openNewChat: openNewChat)
            } else {
                ActivePeersGroup(results: results, now: now, peers: peers, focus: focus, maxHeight: maxHeight) { keys.press($0) }
                if isDuo {
                    ActivePeersNote()
                }
            }
        }
    }

    // MARK: - The search

    /// The title and, on iPhone, Done in the navigation bar while the field is pinned.
    @ToolbarContentBuilder
    private func searchBar(isPinned: Bool) -> some ToolbarContent {
        // "Contact saved" takes the place of the title. Beside the choice the bar spans both panes.
        if isPinned, peers.savedContact == nil, split == nil {
            ToolbarItem(placement: .principal) {
                Text(verbatim: title)
                    .font(.headline)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
            }
        }
        if isPinned, !isDuo {
            ToolbarItem(placement: .confirmationAction) { doneButton }
                .sharedBackgroundVisibility(.hidden)
        }
    }

    /// Done: hides the keyboard and keeps the words.
    private var doneButton: some View {
        Button(ActivePeerSearchText.done, action: finish)
            .fontWeight(.semibold)
            .foregroundStyle(MagHopThemedStyle.accent)
            .buttonStyle(.plain)
            .frame(minWidth: MagHopStyle.minimumTarget, minHeight: MagHopStyle.minimumTarget)
    }

    /// What the keys do.
    private var keys: ActivePeerSearchKeys {
        ActivePeerSearchKeys(search: search, peers: peers, focus: focus, openNewChat: openNewChat)
    }

    /// Opens New chat with the words, as a route of this stack.
    private func openNewChat(_ words: NewChatSearch) {
        place.isUnderNewChat = true
        pushRoute?(.newChatSearch(words))
    }

    /// Follows the focus: the field starts the search; leaving the list ends it, unless a choice
    /// or New chat opened over it.
    private func follow(from previous: ActivePeerFocus?, to current: ActivePeerFocus?) {
        if current == .field {
            begin()
        } else if current == nil, previous != nil, peers.selection == nil, !place.isUnderNewChat {
            finish()
        }
    }

    /// Starts the search. On iPhone what stands around the list leaves.
    private func begin() {
        guard !search.isEditing else { return }
        place.start = place.offset
        place.resultsOffset = 0
        let top = max(0, place.fieldTop - Self.fieldGap)
        // On iPad the field stays where it is when some results show under it too.
        let isInView = place.offset <= top && place.fieldTop + 260 <= place.offset + viewport
        lift = MagHopDevice.isPhone || !isInView ? top : place.offset
        withAnimation(animation) {
            search.isEditing = true
            if abs(lift - place.offset) > 1 { position.scrollTo(y: lift) }
        }
        holdField()
    }

    /// Ends the search and keeps the words.
    private func finish() {
        if focus.keyboard.wrappedValue == .field { focus.keyboard.wrappedValue = nil }
        guard search.isEditing else { return }
        withAnimation(animation) { search.endEditing() }
    }

    /// Brings the field back below the bar when the system scrolled it away, for example to make
    /// room for a keyboard while the screen comes back from New chat.
    private func holdField() {
        guard search.isEditing, abs(place.offset - lift) > 1, !place.isHolding else { return }
        place.isHolding = true
        Task { @MainActor in
            // The scrolling that starts the search passes here too. A layout that is still
            // changing can lose the request, so it is repeated until the field is there.
            try? await Task.sleep(for: .milliseconds(300))
            for _ in 0..<10 where search.isEditing && abs(place.offset - lift) > 1 {
                position.scrollTo(y: lift)
                try? await Task.sleep(for: .milliseconds(100))
            }
            place.isHolding = false
        }
    }

    /// Goes from the field below the bar to the people being read, or to where the search began
    /// when the field shows there. The whole content has to be laid out first.
    private func returnToPlace() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(50))
            guard !search.isEditing else { return }
            let destination = place.destination(viewport: viewport, gap: Self.fieldGap)
            guard abs(destination - place.offset) > 1 else { return }
            withAnimation(animation) { position.scrollTo(y: destination) }
        }
    }

    /// The space between the bar and the field while searching.
    private static var fieldGap: CGFloat { 8 }

    /// How the field moves.
    private var animation: Animation? {
        reduceMotion ? nil : .easeInOut(duration: 0.25)
    }

    /// Command-F: the keyboard goes to the field, with its words selected.
    private func findShortcut(isOn: Bool) -> some View {
        Button(ActivePeerSearchText.fieldLabel) {
            guard keys.press(.find) else { return }
            #if os(iOS)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(50))
                UIApplication.shared.sendAction(#selector(UIResponder.selectAll(_:)), to: nil, from: nil, for: nil)
            }
            #endif
        }
        .keyboardShortcut("f", modifiers: .command)
        .disabled(!isOn || peers.selection != nil)
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }

    /// Speaks the count after what VoiceOver is saying.
    private static func speak(_ text: String) {
        var words = AttributedString(text)
        words.accessibilitySpeechAnnouncementPriority = .low
        AccessibilityNotification.Announcement(words).post()
    }
}

/// Where the screen was before the search took it over. Not observed: it is only read when the
/// search ends.
@MainActor
final class ActivePeerSearchPlace {
    /// The name of the coordinate space of the groups.
    nonisolated static let space = "activePeerSearch"

    /// The scroll offset outside a search.
    var offset: CGFloat = 0
    /// The scroll offset when the search began.
    var start: CGFloat = 0
    /// The top of the field among the groups.
    var fieldTop: CGFloat = 0
    /// How far the results were scrolled.
    var resultsOffset: CGFloat = 0
    /// Whether New chat stands over this screen: the search goes on under it.
    var isUnderNewChat = false
    /// Whether the field is about to be brought back below the bar.
    var isHolding = false

    /// Where the screen goes when the search ends.
    ///
    /// - Parameters:
    ///   - viewport: The height between the bars.
    ///   - gap: The space between the bar and the field.
    func destination(viewport: CGFloat, gap: CGFloat) -> CGFloat {
        let top = max(0, fieldTop - gap)
        if resultsOffset > 0 { return top + resultsOffset }
        let isFieldInView = start <= top && fieldTop + MagHopStyle.fieldHeight <= start + viewport
        return isFieldInView ? start : top
    }
}

/// The hardware keys in the search field. An input method that is composing keeps them all.
struct ActivePeerSearchFieldKeys: ViewModifier {
    /// Whether Return opens the first match, as on iPad, instead of ending the search.
    let opensFirstMatch: Bool
    /// Whether the arrows reached a row or the offer: Return and Space open it, ↑ goes back.
    let isOnRow: Bool
    let press: (ActivePeerKey) -> Bool

    /// The field, answering ↓, Escape and Return.
    func body(content: Content) -> some View {
        content
            .onKeyPress(.downArrow) { answer(.down) }
            .onKeyPress(.upArrow) { isOnRow ? answer(.up) : .ignored }
            .onKeyPress(.escape) { answer(.escape) }
            .onKeyPress(keys: [.return]) { press in
                // Command-Return belongs to the screen, as Send in Share contact.
                (opensFirstMatch || isOnRow) && !press.modifiers.contains(.command) ? answer(.confirm) : .ignored
            }
            .onKeyPress(.space) { isOnRow ? answer(.confirm) : .ignored }
    }

    /// Answers a key unless text is being composed.
    private func answer(_ key: ActivePeerKey) -> KeyPress.Result {
        !Self.isComposing && press(key) ? .handled : .ignored
    }

    /// Whether the text field with the keyboard holds text of an input method.
    private static var isComposing: Bool {
        #if os(iOS)
        UIResponder.withKeyboard.flatMap { $0 as? any UITextInput }?.markedTextRange != nil
        #else
        false
        #endif
    }
}

#if os(iOS)
extension UIResponder {
    /// The responder found by the last search.
    private static weak var found: UIResponder?

    /// The view that has the keyboard now.
    static var withKeyboard: UIResponder? {
        found = nil
        UIApplication.shared.sendAction(#selector(reportKeyboard), to: nil, from: nil, for: nil)
        return found
    }

    /// Reached only by the first responder.
    @objc private func reportKeyboard() {
        UIResponder.found = self
    }
}
#endif
