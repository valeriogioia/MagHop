// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import MessengerCore
import RNSKit
import SwiftUI

/// The frame of a Mac contact panel (`.mac-panel` on the `new` and `add` boards): one
/// centered title above a hairline, the content, and a footer bar of actions under another
/// hairline. The sheet window has no title bar of its own, so this is the only title.
struct MacPanel<Content: View, Footer: View>: View {
    let title: String
    /// Closes the panel from the board's button at the leading end of the title row; nil for a
    /// panel whose footer already has Cancel.
    var close: (() -> Void)?
    /// Goes back to the screen under the panel, in the place of Close.
    var back: MacNewChatBack?
    @ViewBuilder let content: () -> Content
    @ViewBuilder let footer: () -> Footer

    /// The title row, the content and the footer.
    var body: some View {
        VStack(spacing: 0) {
            MacPanelTitle(title: title, close: back == nil ? close : nil) {
                if let back { backButton(back) }
            } trailing: {}
            Divider()
            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            Divider()
            HStack(spacing: 8) {
                footer()
            }
            .padding(.horizontal, 19)
            .padding(.vertical, 13)
        }
        .background(MagHopSurface.background)
    }

    /// "Back" after its chevron, in the accent (`.peer-back`).
    private func backButton(_ back: MacNewChatBack) -> some View {
        Button(action: back.action) {
            HStack(spacing: 4) {
                Image(systemName: "chevron.left")
                Text("Back")
            }
        }
        .buttonStyle(.macPanel(.link))
        .keyboardShortcut("[", modifiers: .command)
        .help(back.title)
        .accessibilityLabel(back.title)
        .padding(.leading, 8)
    }
}

/// The title row of a Mac panel (`.panel-top`): the centered title, with a line under it where
/// there is one, Close at the leading end, and the panel's own controls.
struct MacPanelTitle<Leading: View, Trailing: View>: View {
    let title: String
    /// The line under the title, such as a count.
    var detail: String?
    var minHeight: CGFloat = 48
    /// Closes the panel; nil hides the button.
    var close: (() -> Void)?
    /// The controls beside Close.
    @ViewBuilder let leading: () -> Leading
    /// The controls at the trailing end.
    @ViewBuilder let trailing: () -> Trailing

    /// The row.
    var body: some View {
        VStack(spacing: 1) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            if let detail {
                Text(detail)
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, minHeight: minHeight)
        .overlay(alignment: .leading) {
            HStack(spacing: 4) {
                if let close {
                    MacHeaderButton(title: "Close", systemImage: "xmark", tint: .secondary, action: close)
                }
                leading()
            }
            .padding(.leading, 9)
        }
        .overlay(alignment: .trailing) {
            trailing()
                .padding(.trailing, 18)
        }
    }
}

/// A field of the Mac panels (`.mac-field` and `.mac-control`): 11 pt corners on the muted
/// fill with a hairline, 13.5 pt text, at least 33 pt tall, and the accent ring while focused.
/// With `systemImage` it leads with that symbol (the search fields).
///
/// Its focus is a flag of its own, or one place of a focus that a screen shares between several
/// controls (`focused` with `place`).
struct MacPanelField<Focus: Hashable>: View {
    let label: String
    let prompt: String
    @Binding var text: String
    var systemImage: String?
    var monospaced = false
    var isError = false
    /// The fill under the text; a Settings pane has the muted one of the boards.
    var fill: MagHopThemedStyle = MagHopSurface.group
    /// The label of the button that empties the field, which shows while there is text; nil for a
    /// field without one.
    var clearLabel: String?
    var focused: FocusState<Focus>.Binding
    /// The value of `focused` while this field has the focus.
    let place: Focus
    var submit: () -> Void = {}

    /// The field.
    var body: some View {
        HStack(spacing: 7) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            TextField(label, text: $text, prompt: Text(prompt))
                .textFieldStyle(.plain)
                .font(monospaced ? .system(size: 13.5, design: .monospaced) : .system(size: 13.5))
                .autocorrectionDisabled()
                .focused(focused, equals: place)
                .onSubmit(submit)
                .accessibilityLabel(label)
            if let clearLabel, !text.isEmpty {
                Button {
                    text = ""
                    focused.wrappedValue = place
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 21, height: 21)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.trailing, -6)
                .accessibilityLabel(clearLabel)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(minHeight: 33)
        .background(fill, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(isError ? AnyShapeStyle(MagHopStyle.error) : AnyShapeStyle(ConversationStyle.hairline), lineWidth: 1)
        }
        .overlay {
            if focused.wrappedValue == place {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(MagHopThemedStyle.accent, lineWidth: 2)
                    .padding(-1)
            }
        }
    }
}

extension MacPanelField where Focus == Bool {
    /// A field with a focus of its own.
    init(
        label: String, prompt: String, text: Binding<String>, systemImage: String? = nil, monospaced: Bool = false,
        isError: Bool = false, clearLabel: String? = nil, focused: FocusState<Bool>.Binding, submit: @escaping () -> Void = {}
    ) {
        self.init(
            label: label, prompt: prompt, text: text, systemImage: systemImage, monospaced: monospaced, isError: isError,
            clearLabel: clearLabel, focused: focused, place: true, submit: submit
        )
    }
}

/// The small group heading of the panels (`.mini-heading`): 12 pt semibold secondary text.
struct MacPanelHeading: View {
    let title: String

    /// The heading.
    var body: some View {
        Text(title)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)
            .accessibilityAddTraits(.isHeader)
    }
}

/// New chat on the Mac (`new` board, UI review 08), 440 × 560 pt: one title, the search for a
/// name or an LXMF address, then one scrolling list, **Contacts and known peers** (saved
/// contacts, peers active now, then peers heard earlier), and the footer with **Show my code**
/// and **Add contact**. A complete address that is not in the list opens its chat from a row at
/// the top; Return opens the first result. Close, Escape and a click outside close the sheet.
///
/// Opened over the search of the active peers it starts with the same words, and Back and Escape
/// return to that search, which keeps its own words. A complete address
/// that is not in the list then shows in full, and only its **Message** opens the conversation.
struct MacNewChatPanel: View {
    let model: MessengerModel
    /// The search that opened the panel; nil from every other place.
    let search: NewChatSearch?
    /// Opens the conversation with a destination and closes the sheet.
    let openConversation: (Data) -> Void
    /// Replaces this sheet with Show my code.
    let showMyCode: () -> Void
    /// Replaces this sheet with Add contact.
    let addContact: () -> Void
    /// Goes back to the search that opened the panel; nil from every other place.
    let back: MacNewChatBack?
    let close: () -> Void

    private let contacts: ContactsModel

    @ViewState private var query = ""
    @FocusState private var searchFocused: Bool
    /// Whether the panel is the screen in front, and not one under a contact's details.
    @ViewState private var isShown = false

    /// Creates the panel.
    init(
        model: MessengerModel,
        search: NewChatSearch? = nil,
        openConversation: @escaping (Data) -> Void,
        showMyCode: @escaping () -> Void,
        addContact: @escaping () -> Void,
        back: MacNewChatBack? = nil,
        close: @escaping () -> Void
    ) {
        self.model = model
        self.openConversation = openConversation
        self.showMyCode = showMyCode
        self.addContact = addContact
        self.back = back
        self.close = close
        self.search = search
        contacts = ContactsModel.shared(for: model)
        _query = ViewState(initialValue: search?.fieldText ?? "")
    }

    /// The panel, refreshed every 30 seconds for the network tiers.
    var body: some View {
        MacPanel(title: "New chat", close: close, back: back) {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                content(now: context.date)
            }
        } footer: {
            Button("Show my code", action: showMyCode)
                .buttonStyle(.macPanel(.link))
            Spacer(minLength: 0)
            Button("Add contact", action: addContact)
                .buttonStyle(.macPanel(.main))
        }
        .onExitCommand(perform: close)
        // Over a search Escape is read before the window, whose Done has the same key.
        .macPeerSearchKeys(isEnabled: isShown && back != nil) { key in
            guard key == .escape, let back else { return false }
            back.action()
            return true
        }
        .onAppear {
            isShown = true
            searchFocused = true
        }
        .onDisappear { isShown = false }
        .task {
            // Coming in over another screen, the panel loses the focus to the window at first.
            try? await Task.sleep(for: .milliseconds(300))
            if search != nil, !Task.isCancelled { searchFocused = true }
        }
    }

    /// The search field above the list.
    private func content(now: Date) -> some View {
        let sections = contacts.newChatSections(matching: query, now: now)
        let rows = sections.saved + sections.active + sections.earlier
        let hidden = sections.activeHiddenCount + sections.earlierHiddenCount
        let review = search == nil ? nil : contacts.newChatAddressReview(for: query, in: sections)
        let typed = search == nil ? typedAddress(in: rows) : nil
        return VStack(alignment: .leading, spacing: 0) {
            MacPanelField(
                label: "Search by name or LXMF address", prompt: "Search by name or LXMF address", text: $query,
                systemImage: "magnifyingglass", clearLabel: ActivePeerSearchText.clearLabel, focused: $searchFocused
            ) {
                if review == nil { submit(rows: rows, typed: typed) }
            }
            .padding(.horizontal, 17)
            .padding(.top, 15)
            .padding(.bottom, 9)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    MacPanelHeading(title: "Contacts and known peers")
                        .padding(.top, 9)
                        .padding(.bottom, 7)
                    if let typed {
                        addressRow(typed)
                        if !rows.isEmpty { ContactRowDivider() }
                    }
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, candidate in
                        if index > 0 {
                            ContactRowDivider()
                        }
                        row(candidate, now: now)
                    }
                    if let review {
                        addressReview(review)
                    } else if rows.isEmpty, typed == nil {
                        noMatch
                    }
                    if hidden > 0 {
                        Text(hiddenNote(hidden))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4)
                            .padding(.top, 8)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 17)
                .padding(.bottom, 12)
            }
        }
    }

    /// A complete, valid address typed in the search that no row shows yet.
    private func typedAddress(in rows: [ContactCandidate]) -> Data? {
        guard let destination = try? contacts.parseAddress(query).get(),
              !rows.contains(where: { $0.destination == destination }) else { return nil }
        return destination
    }

    /// The row that opens a chat with the typed address, before its first announce.
    private func addressRow(_ destination: Data) -> some View {
        Button {
            openConversation(contacts.startConversation(with: destination))
        } label: {
            ContactRow(
                systemImage: "at",
                title: "Open chat with \(ContactFormatting.shortAddress(destination))",
                subtitle: "Not heard yet"
            )
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the conversation")
    }

    /// A complete address from the search of the active peers, to check before Message, which
    /// opens the conversation and sends nothing (`.ap-address` in design/shared/peers-wide.css).
    private func addressReview(_ review: NewChatAddressReview) -> some View {
        VStack(spacing: 0) {
            VStack(spacing: 4) {
                Text(NewChatAddressReview.label)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                // Broken here, since the system breaks it with a hyphen. Pasting an address drops
                // the line break.
                Text(verbatim: "\(review.fullAddress.prefix(16))\n\(review.fullAddress.dropFirst(16))")
                    .font(.system(size: 14, design: .monospaced))
                    .multilineTextAlignment(.center)
                    .fixedSize()
                    .textSelection(.enabled)
                    .environment(\.layoutDirection, .leftToRight)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .overlay(alignment: .top) { Divider() }
            .overlay(alignment: .bottom) { Divider() }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(NewChatAddressReview.label), \(ActivePeerText.spokenAddress(review.destination))")
            Text(review.note)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
            if review.canMessage {
                Button(NewChatAddressReview.actionTitle) {
                    if let destination = contacts.openReviewedAddress(review) { openConversation(destination) }
                }
                .buttonStyle(ActivePeerCommandStyle(isMain: false))
                .accessibilityHint("Opens the conversation")
                .padding(.top, 16)
            }
        }
        .padding(.top, 5)
    }

    /// One candidate: a chat, or for a blocked match its read-only history or contact details.
    @ViewBuilder
    private func row(_ candidate: ContactCandidate, now: Date) -> some View {
        if candidate.isBlocked {
            if model.messages(with: candidate.destination).isEmpty {
                NavigationLink(value: MainRoute.contact(candidate.destination, offersMessage: true)) {
                    CandidateRow(candidate: candidate, now: now)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens contact details")
            } else {
                Button {
                    openConversation(candidate.destination)
                } label: {
                    CandidateRow(candidate: candidate, now: now)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens the read-only chat history")
            }
        } else {
            Button {
                openConversation(contacts.startConversation(with: candidate.destination))
            } label: {
                CandidateRow(candidate: candidate, now: now, status: model.personalStatus(for: candidate.destination, at: now))
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the conversation")
        }
    }

    /// No peers, or no match: what to try, with Add contact in the footer.
    private var noMatch: some View {
        Group {
            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                ContactEmptyState(
                    systemImage: "person.2",
                    title: "No peers yet",
                    message: "Peers appear here after they announce. You can still write to an address you know."
                )
            } else {
                ContactEmptyState(
                    systemImage: "magnifyingglass",
                    title: "No matching peers",
                    message: "Try a different name, or enter all 32 digits of an LXMF address."
                )
            }
        }
        .padding(.top, 8)
    }

    /// The note under the list: how many matching peers are left out and how to reach them.
    private func hiddenNote(_ hidden: Int) -> String {
        let others = hidden == 1 ? "1 more peer" : "\(hidden) more peers"
        return "Showing the most recent peers. Search by name or address to find \(others)."
    }

    /// Return: the typed address, else the first result that starts a chat.
    private func submit(rows: [ContactCandidate], typed: Data?) {
        if let typed {
            openConversation(contacts.startConversation(with: typed))
        } else if let first = rows.first(where: { !$0.isBlocked }) {
            openConversation(contacts.startConversation(with: first.destination))
        }
    }
}
#endif
