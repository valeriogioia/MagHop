// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// Contacts (`mvp-contacts*`, `contacts*`): everybody saved by this identity, in sections by name,
/// with a search by name or address. A row opens Contact details; only Message there opens the
/// chat. The plus opens Add contact.
///
/// iPhone pushes it over Chats and iPad shows it in a sheet. On iPhone Duo the list shares the
/// opened display with the details, which stand above the fold while the device is half open. The
/// list stays the same view in every pose, with its search, place and focus.
struct ContactsView: View {
    /// The address book: the search and the chosen person.
    @Bindable var book: SavedContactsModel
    /// What the main screens ask of the list.
    let place: ContactsPlace
    /// Whether a screen is pushed over the list.
    let isCovered: Bool
    /// Pushes a screen.
    let open: (MainRoute) -> Void
    /// Opens the conversation with an address.
    let openChat: (Data) -> Void
    /// Leaves Contacts.
    let close: () -> Void

    /// The search field, the row or the offer with the keyboard.
    @FocusState private var keyboard: ActivePeerFocus?
    /// The row or the offer that the arrows reached on iPad and iPhone, where the field keeps the
    /// keyboard.
    @ViewState private var marked: ActivePeerFocus?
    /// The question about the contact to remove, asked from its row.
    @ViewState private var removal: ContactRemovalQuestion?
    /// The row or the title with the VoiceOver focus.
    @AccessibilityFocusState private var spoken: ActivePeerFocus?
    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isDuo) private var isDuo
    @Environment(\.activePeerSplit) private var split

    /// The top of the list, where an edit goes.
    private static let top = "top"

    /// The device, which decides where the parts of the screen stand.
    private var surface: ActivePeerSurface { ActivePeerSurface(isDuo: isDuo) }

    /// The focus of the list, which on iPad and iPhone marks a row while the field has the keyboard.
    private var focus: ActivePeerListFocus {
        ActivePeerListFocus(keyboard: $keyboard, voiceOver: $spoken, marked: $marked)
    }

    /// Whether the search has the keyboard.
    private var isTyping: Bool { keyboard == .field }

    /// The screen, refreshed for statuses that expire.
    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            screen(book.results(now: context.date))
        }
        .contactRemoval($removal) { destination in
            // The keys stay in the list, on the row that takes the place of this one.
            let wasMarked = marked == .row(destination)
            guard place.remove(destination) else { return false }
            if wasMarked { marked = place.nextFocus }
            return true
        }
        .contactNotice(Bindable(place).notice)
        .onChange(of: keyboard) { previous, current in
            if current == .field { book.isEditing = true } else if previous == .field { book.endEditing() }
        }
        .onChange(of: book.announcement) { _, announcement in
            if let announcement { Self.speak(announcement.text) }
        }
        .onChange(of: place.nextFocus, initial: true) { _, target in
            if let target { returnFocus(to: target) }
        }
        .onDisappear { book.cancelAnnouncement() }
        #if DEBUG
        .task {
            if await SavedContactBoard.play(book) { keyboard = .field }
            if let person = await SharedContactBoard.sharedPerson(in: book.contacts) { open(.shareContact(person)) }
        }
        #endif
    }

    /// The list, and on the opened iPhone Duo the details in their own pane.
    private func screen(_ results: SavedContactResults) -> some View {
        let hidesPane = split?.raisesList(whileTyping: isTyping) == true
        return ActivePeerSplitLayout(split: split, isTyping: isTyping) {
            ScrollViewReader { proxy in
                list(results, proxy: proxy)
            }
            if let split {
                ContactsPane(
                    contacts: book.contacts, destination: book.selection, split: split,
                    openChat: openChat, remove: place.remove, share: { open(.shareContact($0)) }, close: { place.choose(nil) }
                )
                .opacity(hidesPane ? 0 : 1)
                .accessibilityHidden(hidesPane)
            }
        }
        .background(MagHopSurface.background.ignoresSafeArea())
        .modifier(ContactsBar(
            surface: surface, hasOwnHeader: split != nil, count: results.countText,
            add: results.showsField ? { addContact() } : nil, close: close, spoken: $spoken
        ))
    }

    // MARK: - The list

    /// The header with the field in place over the results. With the largest text they scroll
    /// together, since the header alone would fill the screen.
    private func list(_ results: SavedContactResults, proxy: ScrollViewProxy) -> some View {
        let scrollsHeader = dynamicTypeSize.isAccessibilitySize
        return VStack(spacing: 0) {
            if !scrollsHeader { header(results, proxy: proxy) }
            ScrollView {
                VStack(spacing: 0) {
                    Color.clear.frame(height: 0).id(Self.top)
                    if scrollsHeader { header(results, proxy: proxy) }
                    if results.state == .people {
                        people(results, proxy: proxy)
                    } else if scrollsHeader {
                        empty(results)
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollBounceBehavior(.basedOnSize)
            // Under the title on iPhone, in the middle of the free space elsewhere.
            .overlay(alignment: surface == .phone ? .top : .center) {
                if !scrollsHeader, results.state != .people {
                    empty(results).padding(.top, surface == .phone ? 36 : 0)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { findShortcut(results, proxy: proxy) }
        .onChange(of: book.text) {
            // Typing goes back from the row to the field.
            marked = nil
            proxy.scrollTo(Self.top, anchor: .top)
        }
        .onChange(of: results.focus(keeping: focus.current)) { _, kept in
            if focus.current != kept { focus.move(to: kept) }
        }
        .onChange(of: place.saved, initial: true) { _, saved in
            if let saved { show(saved, in: proxy) }
        }
        // The row of the details beside the list is chosen, so it has to be in view, also after
        // unfolding. A tapped row already is.
        .onChange(of: split?.isSeated, initial: true) { keepChosenInView(in: proxy) }
        .onChange(of: book.selection) { keepChosenInView(in: proxy) }
        .accessibilityElement(children: .contain)
    }

    /// The title, the field and the count, each where the device has them.
    private func header(_ results: SavedContactResults, proxy: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            switch surface {
            case .phone: phoneTitle(results)
            case .duo: duoTitle(hasPlus: results.showsField)
            case .wide: EmptyView()
            }
            if results.showsField {
                field(proxy: proxy)
                    .padding(.top, 10)
                if surface == .duo {
                    count(results)
                        .padding(.top, 10)
                        .padding(.leading, 5)
                }
            }
        }
        .padding(.horizontal, inset)
        .padding(.bottom, 4)
        .overlay(alignment: .bottom) {
            if split?.isSeated == true { Divider().padding(.horizontal, inset) }
        }
    }

    /// The space at the sides.
    private var inset: CGFloat {
        switch surface {
        case .phone: MagHopStyle.screenInset
        case .duo: 20
        case .wide: 18
        }
    }

    /// "Contacts" with the count at its baseline, or under it when they do not fit.
    private func phoneTitle(_ results: SavedContactResults) -> some View {
        let title = Text(SavedContactText.title)
            .magHopLargeTitle()
            .accessibilityAddTraits(.isHeader)
            .accessibilityFocused($spoken, equals: .screen)
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                title.fixedSize()
                Spacer(minLength: 0)
                count(results).fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                title
                count(results)
            }
        }
        .padding(.top, 4)
    }

    /// "12 contacts" or "2 of 12 contacts"; nothing while nobody is saved.
    @ViewBuilder
    private func count(_ results: SavedContactResults) -> some View {
        if let countText = results.countText {
            Text(countText)
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .duoTextColors()
        }
    }

    /// The header on iPhone Duo: Back and the title over each other beside the details, in one row
    /// below the fold, and only the title on the closed device, where Back is in the system's
    /// column. While searching the title is small, and the plus leaves.
    @ViewBuilder
    private func duoTitle(hasPlus: Bool) -> some View {
        let isSeated = split?.isSeated == true
        if isTyping, split == nil || isSeated {
            duoHeading(font: .headline, isInk: true)
                .frame(maxWidth: .infinity, minHeight: MagHopStyle.minimumTarget)
                .overlay(alignment: .leading) {
                    if isSeated { back(showsTitle: false) }
                }
        } else if isSeated {
            let isLarge = dynamicTypeSize.isAccessibilitySize
            let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(ContactsHeaderRow())
            layout {
                back(showsTitle: true)
                duoHeading(font: .title2.weight(theme.titleWeight), isInk: false)
                if hasPlus { ContactsPlus(size: 44, action: addContact) }
            }
            .padding(.top, 6)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                if split != nil { back(showsTitle: true) }
                HStack(spacing: 8) {
                    duoHeading(font: .largeTitle.weight(theme.titleWeight), isInk: false)
                    Spacer(minLength: 0)
                    if hasPlus { ContactsPlus(size: 44, action: addContact) }
                }
            }
            // Closed, the empty navigation bar already leaves room above.
            .padding(.top, split == nil ? 0 : 12)
        }
    }

    /// "Contacts" on iPhone Duo, in the color of the Chats heading or in ink.
    private func duoHeading(font: Font, isInk: Bool) -> some View {
        let palette = theme.palette(for: scheme)
        return Text(SavedContactText.title)
            .font(font)
            .foregroundStyle(isInk ? palette.ink : palette.chatsTitle)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
            .accessibilityFocused($spoken, equals: .screen)
    }

    /// Back to Chats, where the navigation bar is hidden.
    private func back(showsTitle: Bool) -> some View {
        Button(action: close) {
            HStack(spacing: 7) {
                Image(systemName: "chevron.left").fontWeight(.semibold)
                if showsTitle { Text("Chats").fontWeight(.semibold) }
            }
            .foregroundStyle(MagHopThemedStyle.accent)
            .frame(minWidth: MagHopStyle.minimumTarget, minHeight: MagHopStyle.minimumTarget, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut("[", modifiers: .command)
        .accessibilityLabel("Back to Chats")
    }

    /// The field, on iPhone Duo with Done beside it while typing.
    private func field(proxy: ScrollViewProxy) -> some View {
        HStack(spacing: 12) {
            ContactSearchField(
                label: SavedContactText.fieldLabel, prompt: SavedContactText.prompt, text: $book.text, focus: $keyboard,
                showsOutline: focus.current == .field
            )
            #if os(iOS)
            .textInputAutocapitalization(.never)
            #endif
            .submitLabel(.done)
            .onSubmit { keyboard = nil }
            .modifier(ActivePeerSearchFieldKeys(
                opensFirstMatch: !MagHopDevice.isPhone, isOnRow: focus.current != .field
            ) { press($0, in: proxy) })
            if isDuo, isTyping {
                Button(ActivePeerSearchText.done) { keyboard = nil }
                    .fontWeight(.semibold)
                    .foregroundStyle(MagHopThemedStyle.accent)
                    .buttonStyle(.plain)
                    .frame(minWidth: MagHopStyle.minimumTarget, minHeight: MagHopStyle.minimumTarget)
            }
        }
    }

    /// The people by letter, built as they scroll into view.
    private func people(_ results: SavedContactResults, proxy: ScrollViewProxy) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(results.sections) { section in
                Text(verbatim: section.letter)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isDuo ? AnyShapeStyle(MagHopThemedStyle.accent) : AnyShapeStyle(.secondary))
                    .padding(.leading, 4)
                    .padding(.top, 14)
                    .padding(.bottom, 7)
                    .accessibilityAddTraits(.isHeader)
                ForEach(section.rows) { row in
                    ContactsRow(
                        row: row, isFirst: row.id == section.rows.first?.id, isLast: row.id == section.rows.last?.id,
                        model: book.contacts.messenger, surface: surface,
                        isChosen: split != nil && book.selection == row.id, keyboard: $keyboard,
                        isMarked: focus.current == .row(row.id), open: { choose(row.id) }, press: { press($0, in: proxy) },
                        perform: { perform($0, on: row.id) }
                    )
                    .accessibilityFocused($spoken, equals: .row(row.id))
                }
            }
        }
        .padding(.horizontal, inset)
        .padding(.bottom, 20)
    }

    /// No contacts yet or No matching contacts.
    private func empty(_ results: SavedContactResults) -> some View {
        ContactsEmptyView(results: results, surface: surface, keyboard: $keyboard, isMarked: focus.current == .offer, add: addContact) {
            book.clear()
            keyboard = .field
        }
    }

    // MARK: - Actions

    /// Opens the details of a person: pushed, or in the pane of iPhone Duo. The keyboard leaves.
    ///
    /// - Parameter byKey: Whether a hardware key chose the person, who then has the focus again
    ///   after the details.
    private func choose(_ destination: Data, byKey: Bool = false) {
        guard book.contacts.isSaved(destination) else { return place.notice = .unavailable }
        marked = byKey ? .row(destination) : nil
        keyboard = nil
        if split != nil {
            place.choose(destination)
        } else {
            open(.contact(destination, offersMessage: true))
        }
    }

    /// Carries out a command of a row's menu.
    private func perform(_ command: SavedContactCommand, on destination: Data) {
        switch command {
        case .message:
            keyboard = nil
            openChat(book.contacts.startConversation(with: destination))
        case .share:
            keyboard = nil
            guard book.contacts.shareOffer(for: destination) != nil else { return place.notice = .notShareable }
            open(.shareContact(destination))
        case .copyAddress:
            if Clipboard.copy(destination.hex) { place.notice = ContactNotice(text: SavedContactText.addressCopied) }
        case .remove:
            removal = book.contacts.removalQuestion(for: destination)
        }
    }

    /// Opens Add contact, the same steps as from Chats.
    private func addContact() {
        keyboard = nil
        open(.addContact)
    }

    /// Answers a hardware key with the people listed now.
    ///
    /// - Returns: Whether the key was for the list; false leaves it to the system.
    private func press(_ key: ActivePeerKey, in proxy: ScrollViewProxy) -> Bool {
        switch book.press(key, focus: focus.current, in: book.results(now: Date())) {
        case .ignored: return false
        case .handled, .cancelConfirmation: break
        case .focus(.row(let destination)):
            // A row out of view is not built, so it cannot take the focus yet.
            proxy.scrollTo(destination)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(30))
                focus.move(to: .row(destination))
            }
        case .focus(.screen):
            focus.move(to: nil)
            spoken = .screen
        case .focus(let target): focus.move(to: target)
        case .open(let destination): choose(destination, byKey: true)
        case .addContact: addContact()
        case .back: place.choose(nil)
        case .close: close()
        }
        return true
    }

    /// Command-F: the keyboard goes to the field.
    private func findShortcut(_ results: SavedContactResults, proxy: ScrollViewProxy) -> some View {
        Button(SavedContactText.fieldLabel) { _ = press(.find, in: proxy) }
            .keyboardShortcut("f", modifiers: .command)
            .disabled(!results.showsField || isCovered)
            .frame(width: 0, height: 0)
            .opacity(0)
            .accessibilityHidden(true)
    }

    /// Moves the focus to the row whose details closed, once the list is in front again. The
    /// software keyboard never opens by itself: only a hardware key had marked the row.
    private func returnFocus(to target: ActivePeerFocus) {
        place.nextFocus = nil
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            guard book.selection == nil else { return }
            if case .row = target {
                if marked != nil {
                    focus.move(to: target)
                } else if !MagHopDevice.isPhone || split != nil {
                    keyboard = target
                }
                spoken = target
            } else {
                spoken = .screen
            }
        }
    }

    /// Scrolls to a contact that was just saved, which Review contact has already announced.
    private func show(_ destination: Data, in proxy: ScrollViewProxy) {
        place.saved = nil
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(100))
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { proxy.scrollTo(destination, anchor: .center) }
        }
    }

    /// On iPhone Duo, scrolls as little as needed to show the chosen row, once the list has the size
    /// of the new pose.
    private func keepChosenInView(in proxy: ScrollViewProxy) {
        guard split != nil, let chosen = book.selection else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(100))
            proxy.scrollTo(chosen)
        }
    }

    /// Speaks after what VoiceOver is saying.
    private static func speak(_ text: String) {
        var words = AttributedString(text)
        words.accessibilitySpeechAnnouncementPriority = .low
        AccessibilityNotification.Announcement(words).post()
    }
}

/// The header below the fold of iPhone Duo: Back leading, the title in the middle, the plus
/// trailing.
private struct ContactsHeaderRow: Layout {
    /// The offered width and the tallest part.
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let height = subviews.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0
        return CGSize(width: proposal.replacingUnspecifiedDimensions().width, height: height)
    }

    /// Places Back, the title and, when there is one, the plus.
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let places: [(CGFloat, UnitPoint)] = [(bounds.minX, .leading), (bounds.midX, .center), (bounds.maxX, .trailing)]
        for (subview, place) in zip(subviews, places) {
            subview.place(at: CGPoint(x: place.0, y: bounds.midY), anchor: place.1, proposal: .unspecified)
        }
    }
}

/// The plus of Contacts, which opens Add contact: the disc of Chats, in Pop's lime or Glass's
/// blue, or the quiet one of the iPad's sheet.
struct ContactsPlus: View {
    /// The diameter.
    let size: CGFloat
    /// Whether it is the quiet disc.
    var isQuiet = false
    let action: () -> Void

    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme

    /// The disc.
    var body: some View {
        let palette = theme.palette(for: scheme)
        let pop = theme == .pop
        let symbol = isQuiet ? AnyShapeStyle(MagHopThemedStyle.accent) : AnyShapeStyle(pop ? palette.inkOnLime : .white)
        let fill = isQuiet ? AnyShapeStyle(MagHopThemedStyle.infoFill) : AnyShapeStyle(pop ? palette.lime : palette.action)
        Button(action: action) {
            Image(systemName: "plus")
                .font(.system(size: isQuiet ? 18 : 22, weight: .medium))
                .foregroundStyle(symbol)
                .frame(width: size, height: size)
                .background(fill, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(SavedContactText.add)
    }
}

/// The bar of Contacts: Back and the plus on iPhone; Close, the title with the count and the plus
/// in the sheet of iPad. On iPhone Duo the header is in the content.
private struct ContactsBar: ViewModifier {
    let surface: ActivePeerSurface
    /// Whether the list has a header with Back of its own.
    let hasOwnHeader: Bool
    /// The count under the title on iPad; nil without contacts.
    let count: String?
    /// Opens Add contact; nil without contacts, where the list offers it.
    let add: (() -> Void)?
    let close: () -> Void
    let spoken: AccessibilityFocusState<ActivePeerFocus?>.Binding

    /// The screen with its bar.
    func body(content: Content) -> some View {
        #if os(iOS)
        if surface == .wide {
            content
                .navigationTitle(SavedContactText.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        ContactsCloseButton(label: "Close", action: close)
                    }
                    .sharedBackgroundVisibility(.hidden)
                    ToolbarItem(placement: .principal) { sheetTitle }
                    if let add {
                        ToolbarItem(placement: .primaryAction) { ContactsPlus(size: 44, isQuiet: true, action: add) }
                            .sharedBackgroundVisibility(.hidden)
                    }
                }
        } else {
            content
                .contactNavigationTitle(SavedContactText.title)
                .toolbar {
                    if surface == .phone, let add {
                        ToolbarItem(placement: .primaryAction) { ContactsPlus(size: 48, action: add) }
                            .sharedBackgroundVisibility(.hidden)
                    }
                }
                .activePeerSeatedBar(hasOwnHeader)
        }
        #else
        content
        #endif
    }

    /// The title over the count.
    private var sheetTitle: some View {
        VStack(spacing: 1) {
            Text(SavedContactText.title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused(spoken, equals: .screen)
            if let count {
                Text(count)
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// The round muted Close of the iPad's sheet and of the details' pane on iPhone Duo.
struct ContactsCloseButton: View {
    /// What VoiceOver says.
    let label: String
    let action: () -> Void

    @Environment(\.isDuo) private var isDuo

    /// The disc with its cross.
    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(isDuo ? AnyShapeStyle(MagHopThemedStyle.accent) : AnyShapeStyle(.primary))
                .frame(width: MagHopStyle.minimumTarget, height: MagHopStyle.minimumTarget)
                .background(MagHopThemedStyle.mutedFill, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
