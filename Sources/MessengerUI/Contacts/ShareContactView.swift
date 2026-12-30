// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// Share contact on iPhone, iPad and iPhone Duo (`mvp-contact-share`, `contacts-share`): the public
/// card exactly as it is sent, and the one saved contact who gets it. Nobody is chosen at first, and
/// only Send sends.
struct ShareContactView: View {
    let contacts: ContactsModel
    /// The contact to share.
    let destination: Data
    /// Opens the chat with the recipient, once the card is in its queue.
    let sent: (Data) -> Void
    /// Goes back to where Share contact was chosen.
    let close: () -> Void

    @ViewState private var share: ContactShareModel?

    /// The picker; a contact that cannot be shared any more goes back at once.
    var body: some View {
        ZStack {
            if let share {
                ShareContactScreen(share: share, sent: sent, close: close)
            } else {
                MagHopSurface.background.ignoresSafeArea()
            }
        }
        .onAppear {
            guard share == nil else { return }
            share = ContactShareModel(sharing: destination, contacts: contacts)
            if share == nil { close() }
        }
    }
}

/// The picker of `ShareContactView`.
private struct ShareContactScreen: View {
    @Bindable var share: ContactShareModel
    let sent: (Data) -> Void
    let close: () -> Void

    /// Why the last Send sent nothing.
    @ViewState private var problem: String?
    @ViewState private var marked: ActivePeerFocus?
    /// The height the card and the people have together.
    @ViewState private var listHeight: CGFloat = .infinity
    @FocusState private var keyboard: ActivePeerFocus?
    @AccessibilityFocusState private var spoken: ActivePeerFocus?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.isDuo) private var isDuo
    @Environment(\.activePeerSplit) private var split

    /// The top of the list, where an edit goes.
    private static let top = "top"
    /// Send to, which an edit brings to the top where the card scrolls with the list, so that the
    /// people found are not under the keyboard.
    private static let sendTo = "sendTo"

    /// The device.
    private var surface: ActivePeerSurface { ActivePeerSurface(isDuo: isDuo) }

    /// The focus of the list, which marks a row while the field has the keyboard.
    private var focus: ActivePeerListFocus {
        ActivePeerListFocus(keyboard: $keyboard, voiceOver: $spoken, marked: $marked)
    }

    /// Whether the search has the keyboard.
    private var isTyping: Bool { keyboard == .field }

    /// Whether the card stays in place over the list; on iPhone and with the largest text they
    /// scroll together.
    private var pinsCard: Bool { surface != .phone && !dynamicTypeSize.isAccessibilitySize }

    /// Whether the pinned card makes room for the people while iPad types with the keyboard on the
    /// screen, which in landscape leaves little more than the card.
    private var hidesCard: Bool { surface == .wide && pinsCard && isTyping && listHeight < 420 }

    /// The space at the sides.
    private var inset: CGFloat {
        switch surface {
        case .phone: MagHopStyle.screenInset
        case .duo: split == nil ? 18 : 24
        case .wide: 18
        }
    }

    /// The card, the recipients and Send, each where the device has them.
    var body: some View {
        let results = share.results()
        Group {
            if surface == .duo {
                ContactTaskPanes(split: split, isTyping: isTyping) { split in
                    overview(split)
                } task: {
                    list(results)
                        .safeAreaInset(edge: .bottom, spacing: 0) {
                            if split?.isSeated != true || split?.raisesList(whileTyping: isTyping) == true { sendBar }
                        }
                }
            } else {
                list(results)
                    .safeAreaInset(edge: .bottom, spacing: 0) { sendBar }
            }
        }
        .background(MagHopSurface.background.ignoresSafeArea())
        .modifier(ContactTaskBar(title: ContactShareText.share, surface: surface, hasOwnHeader: split != nil, close: leave))
        .onChange(of: share.announcement) { _, announcement in
            guard let announcement else { return }
            var words = AttributedString(announcement.text)
            words.accessibilitySpeechAnnouncementPriority = .low
            AccessibilityNotification.Announcement(words).post()
        }
        .onChange(of: share.recipient) { _, recipient in
            if recipient != nil {
                problem = nil
            } else if share.dropUnavailableRecipient() {
                report(.recipientUnavailable)
            }
        }
        .onChange(of: results.destinations) {
            if share.dropUnavailableRecipient() { report(.recipientUnavailable) }
        }
        .onAppear { share.open() }
        .onDisappear { share.close() }
        #if DEBUG
        .task {
            if await SharedContactBoard.play(share) { keyboard = .field }
        }
        #endif
    }

    // MARK: - The card

    /// The card and its note beside the list on the opened iPhone Duo, or above the fold with Send.
    private func overview(_ split: ActivePeerSplit) -> some View {
        VStack(spacing: 0) {
            ContactTaskHeader(title: ContactShareText.share, close: leave)
                .padding(.top, split.isSeated ? 6 : 24)
            if split.isSeated {
                // Send right under the card, or at the fold where large text fills the space.
                ViewThatFits(in: .vertical) {
                    VStack(spacing: 0) {
                        offer(split)
                        sendBar.frame(maxWidth: 420)
                    }
                    VStack(spacing: 0) {
                        ScrollView { offer(split) }
                        sendBar.frame(maxWidth: 420)
                    }
                }
            } else {
                ScrollView { offer(split) }
                    .scrollBounceBehavior(.basedOnSize)
            }
        }
        .padding(.horizontal, split.isSeated ? 32 : 24)
        .duoTextColors()
    }

    /// The public card and what is sent, on the opened or half-folded iPhone Duo.
    private func offer(_ split: ActivePeerSplit) -> some View {
        VStack(spacing: 12) {
            DuoContactCard(card: share.offer.card, isStacked: !split.isSeated)
            note.multilineTextAlignment(.center)
        }
        .padding(.top, split.isSeated ? 10 : 36)
        .padding(.bottom, 12)
        .frame(maxWidth: split.isSeated ? 420 : 360)
        .frame(maxWidth: .infinity)
    }

    /// The card over the list, with the title on iPhone.
    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            if surface == .phone {
                Text(ContactShareText.share)
                    .magHopLargeTitle()
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, 16)
            }
            if surface == .duo {
                DuoCompactContactCard(card: share.offer.card)
            } else {
                SharedContactPreview(card: share.offer.card, splitsAddress: surface == .phone)
            }
            note
                .padding(.horizontal, 5)
                .padding(.top, 9)
        }
    }

    /// What leaves the device.
    private var note: some View {
        Text(ContactShareText.note(share.offer.card))
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - The list

    /// The recipients under Send to and the field.
    private func list(_ results: SavedContactResults) -> some View {
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                if pinsCard { heading(results, proxy: proxy) }
                ScrollView {
                    VStack(spacing: 0) {
                        Color.clear.frame(height: 0).id(Self.top)
                        if !pinsCard { heading(results, proxy: proxy) }
                        recipients(results, proxy: proxy)
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                .scrollBounceBehavior(.basedOnSize)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
            .onChange(of: share.text) {
                marked = nil
                proxy.scrollTo(pinsCard ? Self.top : Self.sendTo, anchor: .top)
            }
            .onChange(of: results.focus(keeping: focus.current)) { _, kept in
                if focus.current != kept { focus.move(to: kept) }
            }
            .background {
                Button(ContactShareText.fieldLabel) { _ = press(.find, in: proxy) }
                    .keyboardShortcut("f", modifiers: .command)
                    .disabled(!results.showsField)
                    .frame(width: 0, height: 0)
                    .opacity(0)
                    .accessibilityHidden(true)
                // The first Tab on iPad goes to the search; then the system moves the focus.
                Button(ContactShareText.fieldLabel) { _ = press(.find, in: proxy) }
                    .keyboardShortcut(.tab, modifiers: [])
                    .disabled(surface != .wide || !results.showsField || focus.current != nil)
                    .frame(width: 0, height: 0)
                    .opacity(0)
                    .accessibilityHidden(true)
            }
        }
        .duoTextColors()
    }

    /// The card where it is not in a pane, Send to and the field.
    private func heading(_ results: SavedContactResults, proxy: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if split == nil, !hidesCard {
                card.padding(.bottom, surface == .phone ? 24 : 16)
            }
            Text(ContactShareText.sendTo)
                .font(surface == .wide ? .headline : .title3.weight(.bold))
                .accessibilityAddTraits(.isHeader)
                .id(Self.sendTo)
            if results.showsField {
                HStack(spacing: 12) {
                    ContactSearchField(
                        label: ContactShareText.fieldLabel, prompt: SavedContactText.prompt, text: $share.text, focus: $keyboard,
                        showsOutline: focus.current == .field
                    )
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .submitLabel(.done)
                    .onSubmit { keyboard = nil }
                    .modifier(ActivePeerSearchFieldKeys(
                        opensFirstMatch: surface == .wide, isOnRow: focus.current != .field
                    ) { press($0, in: proxy) })
                    if isDuo, isTyping {
                        Button(ActivePeerSearchText.done) { keyboard = nil }
                            .fontWeight(.semibold)
                            .foregroundStyle(MagHopThemedStyle.accent)
                            .buttonStyle(.plain)
                            .frame(minWidth: MagHopStyle.minimumTarget, minHeight: MagHopStyle.minimumTarget)
                    }
                }
                .padding(.top, 12)
            }
        }
        .padding(.horizontal, inset)
        .padding(.top, headingTop)
        .padding(.bottom, 2)
    }

    /// The space over the heading.
    private var headingTop: CGFloat {
        guard let split else { return surface == .phone ? 4 : 16 }
        return split.isSeated ? 10 : 46
    }

    /// The people by section, or why there is nobody.
    @ViewBuilder
    private func recipients(_ results: SavedContactResults, proxy: ScrollViewProxy) -> some View {
        if results.state == .people {
            RecipientList(
                results: results, share: share, surface: surface, keyboard: $keyboard, marked: focus.current,
                choose: { choose($0) }, press: { press($0, in: proxy) }
            )
            .padding(.horizontal, inset)
            .padding(.bottom, 20)
        } else {
            RecipientsEmptyView(results: results, surface: surface, keyboard: $keyboard, isMarked: focus.current == .offer) {
                share.text = ""
                keyboard = .field
            }
            .padding(.top, 12)
        }
    }

    // MARK: - Actions

    /// Why nothing was sent, over the only button that sends.
    private var sendBar: some View {
        VStack(spacing: 6) {
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(MagHopStyle.error)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // Interpolated, so that a name is never read as Markdown.
            MagHopPrimaryButton(title: "\(share.sendTitle(on: surface))", systemImage: "paperplane.fill", action: send)
                .disabled(share.recipient == nil || share.isSending)
                // Return chooses the recipient, so Send takes Command-Return.
                .keyboardShortcut(.return, modifiers: .command)
                .accessibilityLabel(share.spokenSendTitle)
        }
        .padding(.horizontal, split?.isSeated == true ? 0 : inset)
        .padding(.vertical, 8)
        .frame(maxWidth: surface == .duo && split != nil ? 468 : .infinity)
        .frame(maxWidth: .infinity)
        .background(MagHopSurface.background.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) {
            if split == nil { Divider() }
        }
    }

    /// Chooses a recipient; the software keyboard leaves.
    private func choose(_ destination: Data) {
        share.choose(destination, on: surface)
        keyboard = nil
    }

    /// Goes back without sending; a Send under way opens no chat.
    private func leave() {
        share.close()
        close()
    }

    /// Hands the card over and opens the chat with the recipient, or says why it could not.
    private func send() {
        guard let recipient = share.recipient else { return }
        keyboard = nil
        Task { @MainActor in
            switch await share.send() {
            case .success?: sent(recipient)
            case .failure(let refusal)?: report(refusal)
            case nil: break
            }
        }
    }

    /// Says over Send why the card cannot go out, also to VoiceOver.
    private func report(_ refusal: ContactShareRefusal) {
        problem = ContactShareText.refusal(refusal)
        AccessibilityNotification.Announcement(ContactShareText.refusal(refusal)).post()
    }

    /// Answers a hardware key; false leaves it to the system.
    private func press(_ key: ActivePeerKey, in proxy: ScrollViewProxy) -> Bool {
        switch share.press(key, focus: focus.current, on: surface, in: share.results()) {
        case .ignored: return false
        case .focus(.row(let destination)):
            // A row out of view is not built, so it cannot take the focus yet.
            proxy.scrollTo(destination)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(30))
                focus.move(to: .row(destination))
            }
        case .focus(.screen): focus.move(to: nil)
        case .focus(let target): focus.move(to: target)
        // Only chooses: a key held or pressed again does not take the choice back.
        case .open(let destination): share.select(destination)
        case .close: leave()
        case .handled, .cancelConfirmation, .addContact, .back: break
        }
        return true
    }
}

// MARK: - Parts for every platform

/// The initials of a card in a circle. A photo never travels with a card, so none shows here, also
/// when this device has one for the address.
struct SharedContactAvatar: View {
    let card: SharedContact
    let size: CGFloat
    /// Whether a line in the color of the initials keeps the circle apart from our bubble, whose color
    /// can be close to its own.
    var isOutlined = false

    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme

    /// The initials.
    var body: some View {
        PeerAvatar(peer: StoredPeer(destination: card.destination, displayName: ActivePeerText.visibleName(card.name)), size: size)
            .environment(\.profilePhotoModel, nil)
            .overlay {
                if isOutlined {
                    let tone = theme.avatarTone(for: card.destination, dark: scheme == .dark)
                    Circle().strokeBorder(tone.text.opacity(0.6), lineWidth: 1)
                }
            }
    }
}

/// The card as the recipient gets it: initials, public name and the whole address.
struct SharedContactPreview: View {
    let card: SharedContact
    /// Whether the address stands in two halves, as on iPhone.
    let splitsAddress: Bool

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    #if os(macOS)
    private static let avatar: CGFloat = 46
    private static let nameFont = Font.system(size: 16, weight: .semibold)
    private static let addressFont = Font.system(size: 13, design: .monospaced)
    #else
    private static let avatar: CGFloat = 54
    private static let nameFont = Font.title3.weight(.bold)
    private static let addressFont = Font.system(.subheadline, design: .monospaced)
    #endif

    /// The initials beside the words, or over them with the largest text.
    var body: some View {
        let isLarge = dynamicTypeSize.isAccessibilitySize
        let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 13))
        let hex = card.destination.hex
        RowGroup {
            layout {
                SharedContactAvatar(card: card, size: Self.avatar)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: card.title)
                        .font(Self.nameFont)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(verbatim: isLarge ? AddressCard.wrappable(hex) : splitsAddress ? "\(hex.prefix(16))\n\(hex.dropFirst(16))" : hex)
                        .font(Self.addressFont)
                        .foregroundStyle(.secondary)
                        .minimumScaleFactor(0.7)
                        .lineLimit(isLarge ? nil : splitsAddress ? 2 : 1)
                        .environment(\.layoutDirection, .leftToRight)
                }
            }
            .padding(15)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(card.title), LXMF address, \(ActivePeerText.spokenAddress(card.destination))")
    }
}

/// The recipients under **Recent** and their letters, as in Contacts, each with a check.
struct RecipientList: View {
    let results: SavedContactResults
    let share: ContactShareModel
    let surface: ActivePeerSurface
    let keyboard: FocusState<ActivePeerFocus?>.Binding
    /// The row or the offer with the ring.
    let marked: ActivePeerFocus?
    let choose: (Data) -> Void
    /// Answers a key; false leaves it to the system.
    let press: (ActivePeerKey) -> Bool

    #if os(macOS)
    private static let headingFont = Font.system(size: 12, weight: .semibold)
    #else
    private static let headingFont = Font.subheadline.weight(.semibold)
    #endif

    /// The sections, built as they scroll into view.
    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(results.sections) { section in
                Text(verbatim: section.letter)
                    .font(Self.headingFont)
                    .foregroundStyle(surface == .duo ? AnyShapeStyle(MagHopThemedStyle.accent) : AnyShapeStyle(.secondary))
                    .padding(.leading, 4)
                    .padding(.top, 14)
                    .padding(.bottom, 7)
                    .accessibilityAddTraits(.isHeader)
                ForEach(section.rows) { row in
                    RecipientRow(
                        row: row, isFirst: row.id == section.rows.first?.id, isLast: row.id == section.rows.last?.id,
                        model: share.messenger, surface: surface, isChosen: share.recipient == row.id, keyboard: keyboard,
                        isMarked: marked == .row(row.id), choose: { choose(row.id) }, press: press
                    )
                }
            }
        }
    }
}

/// One recipient: photo or initials, the name with the short address of a namesake, and the check.
private struct RecipientRow: View {
    let row: SavedContactRow
    let isFirst: Bool
    let isLast: Bool
    let model: MessengerModel
    let surface: ActivePeerSurface
    let isChosen: Bool
    let keyboard: FocusState<ActivePeerFocus?>.Binding
    let isMarked: Bool
    let choose: () -> Void
    let press: (ActivePeerKey) -> Bool

    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The diameter of the check.
    private var checkSize: CGFloat {
        #if os(macOS)
        20
        #else
        surface == .phone ? 22 : 24
        #endif
    }

    /// The row as one button.
    var body: some View {
        Button(action: choose) {
            HStack(spacing: ContactsRowMetrics.gap) {
                if !dynamicTypeSize.isAccessibilitySize {
                    LinkedPeerAvatar(
                        peer: StoredPeer(destination: row.id, displayName: row.name),
                        size: surface == .wide ? ContactsRowMetrics.avatar : 42, isLinkOpen: false
                    )
                }
                VStack(alignment: .leading, spacing: ContactsRowMetrics.lineGap) {
                    Text(verbatim: row.title)
                        .font(surface == .wide ? ContactsRowMetrics.name : .body.weight(.semibold))
                        .foregroundStyle(surface == .duo && isChosen ? AnyShapeStyle(MagHopThemedStyle.accent) : AnyShapeStyle(.primary))
                        .fixedSize(horizontal: false, vertical: true)
                    if let address = row.shortAddress, row.name != nil {
                        Text(verbatim: address)
                            .font(surface == .phone ? .system(.subheadline, design: .monospaced) : ContactsRowMetrics.details)
                            .foregroundStyle(.secondary)
                    }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                check
            }
            .padding(.horizontal, ContactsRowMetrics.inset)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: surface == .phone ? 64 : ContactsRowMetrics.minimumHeight, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(ContactsRowStyle(
            fill: AnyShapeStyle(MagHopSurface.group), stroke: MagHopThemedStyle.groupStroke,
            shape: ContactsCardPart(isFirst: isFirst, isLast: isLast, radius: surface == .wide ? 14 : MagHopStyle.groupRadius),
            isFocused: isMarked || keyboard.wrappedValue == .row(row.id), isTinted: isChosen
        ))
        .overlay(alignment: .bottom) {
            if !isLast { Divider().padding(.leading, surface == .phone ? 0 : ContactsRowMetrics.dividerInset) }
        }
        .modifier(ActivePeerRowKeyboard(isOn: !MagHopDevice.isPhone || surface == .duo, open: choose, press: press))
        .focused(keyboard, equals: .row(row.id))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.accessibilityLabel)
        .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { choose() }
    }

    /// Whether the check has the accent in place of the color of Send: on iPhone in the dark Pop look.
    private var isQuiet: Bool { surface == .phone && theme == .pop && scheme == .dark }

    /// The empty circle, or the check on its color.
    private var check: some View {
        ZStack {
            if isChosen {
                Circle().fill(isQuiet ? MagHopThemedStyle.accent : .action)
                Image(systemName: "checkmark")
                    .font(.system(size: checkSize * 0.5, weight: .bold))
                    .foregroundStyle(isQuiet ? AnyShapeStyle(.black) : AnyShapeStyle(MagHopThemedStyle.actionText))
            } else {
                Circle().strokeBorder(Color.secondary.opacity(0.55), lineWidth: 1.5)
            }
        }
        .frame(width: checkSize, height: checkSize)
    }
}

/// In place of the recipients: No other contacts, or No matching contacts, on iPad and Mac with
/// Clear search.
struct RecipientsEmptyView: View {
    let results: SavedContactResults
    let surface: ActivePeerSurface
    let keyboard: FocusState<ActivePeerFocus?>.Binding
    /// Whether the arrows reached Clear search while the field keeps the keyboard.
    var isMarked = false
    /// Shows everybody again.
    let clear: () -> Void

    /// The empty list of Contacts with other words, or on iPhone the message of a search.
    var body: some View {
        if results.state == .noMatch, surface == .wide {
            ContactsEmptyView(results: results, surface: surface, keyboard: keyboard, isMarked: isMarked, add: {}, clear: clear)
        } else {
            ContactEmptyState(
                systemImage: "magnifyingglass",
                title: results.state == .noMatch ? results.title ?? "" : ContactShareText.nobody,
                message: results.state == .noMatch ? "Try a different name or address." : ContactShareText.nobodyMessage(on: surface)
            )
            .padding(.horizontal, MagHopStyle.screenInset)
            .padding(.top, 12)
        }
    }
}

// MARK: - Panes and bars of the two tasks

/// The two parts of Share contact and Review contact on iPhone Duo: beside each other on the opened
/// display, or on the two sides of the fold. While the system keyboard fills the lower half the task
/// has the upper one. The task stays the same view in every pose, with its keyboard focus and scroll
/// position.
struct ContactTaskPanes<Overview: View, Task: View>: View {
    /// The split of the display; nil on the closed device, where the task has all of it.
    let split: ActivePeerSplit?
    let isTyping: Bool
    @ViewBuilder let overview: (ActivePeerSplit) -> Overview
    @ViewBuilder let task: () -> Task

    /// The card first and the task after it.
    var body: some View {
        let hidesOverview = split?.raisesList(whileTyping: isTyping) == true
        ContactTaskLayout(split: split, isTyping: isTyping) {
            ZStack(alignment: .top) {
                if let split { overview(split) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .opacity(hidesOverview ? 0 : 1)
            .accessibilityHidden(hidesOverview || split == nil)
            .accessibilityElement(children: .contain)
            task()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .leading) {
                    if case .columns(_, let gap) = split, gap == 0 { ColumnRule().ignoresSafeArea() }
                }
                .accessibilityElement(children: .contain)
        }
    }
}

/// Places the card where Chats is or above the fold, and the task in the rest or, without a split,
/// everywhere.
private struct ContactTaskLayout: Layout {
    let split: ActivePeerSplit?
    let isTyping: Bool

    /// The whole space offered.
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    /// Places the card and the task.
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = split?.frames(in: bounds.size, isTyping: isTyping) ?? (list: .zero, pane: CGRect(origin: .zero, size: bounds.size))
        let places = split?.isSeated == true ? [frames.pane, frames.list] : [frames.list, frames.pane]
        for (subview, place) in zip(subviews, places) {
            subview.place(at: CGPoint(x: bounds.minX + place.minX, y: bounds.minY + place.minY), proposal: ProposedViewSize(place.size))
        }
    }
}

/// The title of a task with Close at the trailing end, where iPhone Duo has no bar.
struct ContactTaskHeader: View {
    let title: String
    let close: () -> Void

    /// The title in the middle.
    var body: some View {
        Text(title)
            .font(.headline)
            .accessibilityAddTraits(.isHeader)
            .frame(maxWidth: .infinity, minHeight: MagHopStyle.minimumTarget)
            .padding(.horizontal, MagHopStyle.minimumTarget + 8)
            .overlay(alignment: .trailing) { ContactsCloseButton(label: "Close", action: close) }
    }
}

/// The bar of Share contact and Review contact: Back with the large title in the content on iPhone;
/// on iPad the title between Close and nothing, and on iPhone Duo Close at the trailing end.
struct ContactTaskBar: ViewModifier {
    let title: String
    let surface: ActivePeerSurface
    /// Whether the panes of iPhone Duo have a header of their own.
    let hasOwnHeader: Bool
    let close: () -> Void

    /// The screen with its bar.
    func body(content: Content) -> some View {
        #if os(iOS)
        if surface == .phone {
            content.contactNavigationTitle(title)
        } else {
            content
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .navigationBarBackButtonHidden(true)
                .toolbar {
                    ToolbarItem(placement: surface == .duo ? .primaryAction : .cancellationAction) {
                        ContactsCloseButton(label: "Close", action: close)
                    }
                    .sharedBackgroundVisibility(.hidden)
                }
                .toolbarVisibility(hasOwnHeader ? .hidden : .automatic, for: .navigationBar)
        }
        #else
        content
        #endif
    }
}

/// The public card on iPhone Duo: initials and name over the whole address with its copy button.
struct DuoContactCard: View {
    let card: SharedContact
    /// Whether the initials stand over the name, on the opened display.
    let isStacked: Bool
    /// The line under the name, such as who shared the card.
    var detail: String?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The card.
    var body: some View {
        let stacks = isStacked || dynamicTypeSize.isAccessibilitySize
        let layout = stacks ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 14))
        RowGroup {
            VStack(alignment: .leading, spacing: 10) {
                layout {
                    SharedContactAvatar(card: card, size: isStacked ? 72 : 50)
                    VStack(alignment: stacks ? .center : .leading, spacing: 4) {
                        Text(verbatim: card.title)
                            .font(.title3.weight(.bold))
                        if let detail {
                            Text(detail)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .multilineTextAlignment(stacks ? .center : .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    if !stacks { Spacer(minLength: 0) }
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
                Divider()
                SplitAddressRow(destination: card.destination)
            }
            // The largest text needs the width for eight digits in a line on the closed device.
            .padding(.horizontal, dynamicTypeSize.isAccessibilitySize ? 15 : 18)
            .padding(.vertical, isStacked ? 22 : 14)
        }
    }
}

/// The public card on the closed iPhone Duo (`contacts-cover-share`): the whole address with its copy
/// button right under the name, so that the recipients have the rest of the screen.
struct DuoCompactContactCard: View {
    let card: SharedContact

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The initials beside the words, or over them with the largest text.
    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 12))
        RowGroup {
            layout {
                SharedContactAvatar(card: card, size: 50)
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: card.title)
                        .font(.body.weight(.bold))
                        .fixedSize(horizontal: false, vertical: true)
                    SplitAddressRow(destination: card.destination, showsLabel: false)
                }
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 12)
        }
    }
}
