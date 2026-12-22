// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import RNSKit
import SwiftUI

/// Settings → Privacy → Blocked contacts (`mvp-blocked-list` boards): Block by address, the
/// blocked destinations with saved names and address-only entries together, each with an
/// abbreviated address and Unblock, or the empty state. Opens even offline.
struct BlockedContactsView: View {
    let model: MessengerModel
    /// Opens a screen: the retained transcript, a contact's details or Block by address.
    let open: (MainRoute) -> Void

    private let contacts: ContactsModel
    @ViewState private var request: SafetyRequest?
    @AccessibilityFocusState private var emptyFocused: Bool
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// Creates the screen.
    init(model: MessengerModel, open: @escaping (MainRoute) -> Void) {
        self.model = model
        self.open = open
        contacts = ContactsModel.shared(for: model)
    }

    /// The list or the empty state.
    var body: some View {
        // Reading the blocked set keeps the rows current after a change.
        let rows = model.blockedDestinations.isEmpty ? [] : contacts.blockedContacts()
        Group {
            #if os(macOS)
            if settingsPane {
                paneBody(rows)
            } else {
                standardBody(rows)
            }
            #else
            standardBody(rows)
            #endif
        }
        .safetyPresentations(model: model, request: $request, report: .constant(nil)) { outcome in
            if case .unblocked = outcome, model.blockedDestinations.isEmpty {
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 600_000_000)
                    emptyFocused = true
                }
            }
        }
    }

    #if os(macOS)
    /// The Mac Settings pane (`blocked` board): what blocking does, then each blocked contact
    /// with Unblock…, or the empty state; Block by address stays below.
    private func paneBody(_ rows: [BlockedContactRow]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("Blocked contacts")
                    .magHopLargeTitle()
                    .accessibilityAddTraits(.isHeader)
                if rows.isEmpty {
                    MacSettingsHero(systemImage: "nosign", title: "No blocked contacts", subtitle: "Block someone from their contact details.")
                        .accessibilityFocused($emptyFocused)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("You won’t receive messages from blocked contacts. Unblocking won’t recover messages they sent while blocked.")
                            .magHopSettingsNote()
                        RowGroup {
                            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                                if index > 0 {
                                    Divider().magHopGroupDividerInsets(leading: 16)
                                }
                                paneRow(row)
                            }
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    RowGroup {
                        Button {
                            open(.blockByAddress)
                        } label: {
                            CardRow(systemImage: nil, title: "Block by address…", showsChevron: true)
                        }
                        .buttonStyle(.plain)
                    }
                    if !rows.isEmpty {
                        Text("Your identity backup includes this list.")
                            .magHopSettingsNote()
                            .padding(.top, 4)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .magHopScreenInsets(top: 12)
            .padding(.bottom, 24)
        }
        .background(MagHopSurface.background.ignoresSafeArea())
        .magHopNavigationTitle()
    }

    /// One blocked contact in the Mac pane: the 30 pt avatar and name, which open the history or
    /// the details, and Unblock… on the trailing edge.
    private func paneRow(_ row: BlockedContactRow) -> some View {
        let name = model.titleName(row.destination)
        return HStack(spacing: 10) {
            Button {
                open(row.hasHistory ? .chat(row.destination) : .contact(row.destination))
            } label: {
                HStack(spacing: 10) {
                    PeerAvatar(peer: StoredPeer(destination: row.destination, displayName: row.alias ?? row.announcedName), size: 30, tones: .candidates)
                    Text(name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("\(name), blocked, address ending \(Text(verbatim: String(row.destination.hex.suffix(4))).speechSpellsOutCharacters())"))
            .accessibilityHint(row.hasHistory ? "Opens the read-only chat history" : "Opens contact details")
            Button("Unblock…") {
                request = .unblock(row.destination)
            }
            .buttonStyle(.macPanel(.plain))
            .accessibilityLabel("Unblock \(name)")
        }
        .magHopGroupRowInsets(minHeight: 52)
    }
    #endif

    /// The list or the empty state on iPhone and iPad, and outside the Mac Settings window.
    private func standardBody(_ rows: [BlockedContactRow]) -> some View {
        ContactScreen(title: "Blocked contacts") {
            if rows.isEmpty {
                VStack(spacing: 10) {
                    ContactHero(systemImage: "nosign")
                    Text("No blocked contacts")
                        .font(.title3.weight(.bold))
                        .multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityFocused($emptyFocused)
                    Text("Block an address here or open a contact’s details to block them.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
                blockByAddress
            } else {
                blockByAddress
                ContactSection(title: "Blocked on this device") {
                    RowGroup {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                            if index > 0 { ContactRowDivider() }
                            BlockedContactRowView(row: row, name: model.titleName(row.destination)) {
                                open(row.hasHistory ? .chat(row.destination) : .contact(row.destination))
                            } unblock: {
                                request = .unblock(row.destination)
                            }
                        }
                    }
                }
                ReportHint("Blocked contacts can’t message or call you here. They won’t be notified.")
                ReportHint("Your identity backup includes this list.")
            }
        }
    }

    /// The Block by address row.
    private var blockByAddress: some View {
        RowGroup {
            Button {
                open(.blockByAddress)
            } label: {
                ContactRow(systemImage: "plus", title: "Block by address")
            }
            .buttonStyle(.plain)
        }
    }
}

/// One blocked destination: avatar, name, abbreviated address and Unblock. At accessibility
/// sizes Unblock moves below the address.
private struct BlockedContactRowView: View {
    let row: BlockedContactRow
    let name: String
    let openRow: () -> Void
    let unblock: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.magHopTheme) private var theme

    /// The row.
    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 10))
        layout {
            Button(action: openRow) {
                HStack(spacing: 14) {
                    PeerAvatar(peer: StoredPeer(destination: row.destination, displayName: row.alias ?? row.announcedName), size: 40, tones: .candidates)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name)
                            .font(.headline)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(ContactFormatting.shortAddress(row.destination))
                            .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("\(name), blocked, address ending \(Text(verbatim: String(row.destination.hex.suffix(4))).speechSpellsOutCharacters())"))
            .accessibilityHint(row.hasHistory ? "Opens the read-only chat history" : "Opens contact details")
            Button(action: unblock) {
                Text("Unblock")
                    .font(.headline)
                    .foregroundStyle(MagHopThemedStyle.accent)
                    .frame(minWidth: MagHopStyle.minimumTarget, minHeight: MagHopStyle.minimumTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Unblock \(name)")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

/// Block by address (`mvp-blocked-address` boards): system paste, Paste address or manual entry
/// of exactly 32 hexadecimal digits, validated in place, then the full address reviewed in Block
/// this address? before the block applies. The text stays editable after an error and is never
/// truncated; the clipboard is read only on Paste address.
struct BlockByAddressView: View {
    let model: MessengerModel

    @Environment(\.dismiss) private var dismiss
    @ViewState private var text: String
    @ViewState private var request: SafetyRequest?
    @FocusState private var focused: Bool
    @Environment(\.magHopSettingsPane) private var settingsPane
    /// Whether the confirmation opens at once for the starting text (screenshots).
    private let confirmsAtOnce: Bool

    /// Creates the screen with a starting text (empty, except for screenshots).
    init(model: MessengerModel, initialText: String = "", confirmsAtOnce: Bool = false) {
        self.model = model
        _text = ViewState(initialValue: initialText)
        self.confirmsAtOnce = confirmsAtOnce
    }

    /// The field, its validation and Continue.
    var body: some View {
        let result = model.validateBlockAddress(text)
        let error = errorMessage(result)
        SettingsContactScreen(
            title: "Block by address",
            message: "Enter the LXMF address you want to block on this device.",
            actions: ScreenActions(
                primary: ScreenAction(title: "Continue", isEnabled: isValid(result), isDefault: true) {
                    if case .success(let destination) = result {
                        focused = false
                        request = .blockAddress(destination)
                    }
                },
                secondary: settingsPane ? ScreenAction(title: "Cancel") { dismiss() } : nil,
                secondaryIsCancel: true
            )
        ) {
            #if os(macOS)
            if settingsPane {
                paneField(error: error)
            } else {
                field(error: error)
            }
            #else
            field(error: error)
            #endif
            if settingsPane {
                Text(Self.hint)
                    .magHopSettingsNote()
            } else {
                ReportHint(Self.hint)
            }
        }
        .task {
            if confirmsAtOnce, case .success(let destination) = model.validateBlockAddress(text) {
                try? await Task.sleep(nanoseconds: 600_000_000)
                request = .blockAddress(destination)
            }
        }
        .safetyPresentations(model: model, request: $request, report: .constant(nil)) { outcome in
            if case .blocked = outcome {
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 450_000_000)
                    dismiss()
                }
            }
        }
    }

    /// Under the field: an unknown address can be blocked too.
    private static let hint = "You can block an address even if you’ve never exchanged messages."

    /// Fills the field with the address on the clipboard.
    private func paste() {
        if let pasted = Clipboard.pastedText() {
            text = pasted
        }
    }

    /// The label, the monospaced field, its validation and Paste address.
    private func field(error: String?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("LXMF address")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)
            TextField("LXMF address", text: $text, prompt: Text("32 hexadecimal digits"), axis: .vertical)
                .font(.system(.body, design: .monospaced))
                .lineLimit(2...4)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .focused($focused)
                .padding(14)
                .background(MagHopSurface.field, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(error == nil ? AnyShapeStyle(MagHopThemedStyle.groupStroke) : AnyShapeStyle(MagHopTone.badText), lineWidth: 1)
                }
                .accessibilityLabel("LXMF address")
                .accessibilityValue(error.map { "\(text). \($0)" } ?? text)
            if let error {
                ReportError(error)
            }
            Button(action: paste) {
                Text("Paste address")
                    .font(.headline)
                    .foregroundStyle(MagHopThemedStyle.accent)
                    .frame(minHeight: MagHopStyle.minimumTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.leading, 4)
        }
    }

    #if os(macOS)
    /// The Mac pane's one-line field, its validation and Paste address.
    private func paneField(error: String?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("LXMF address", text: $text, prompt: Text("32 hexadecimal digits"))
                .autocorrectionDisabled()
                .focused($focused)
                .environment(\.layoutDirection, .leftToRight)
                .macSettingsPaneTextField(isInvalid: error != nil)
                .fontDesign(.monospaced)
                .accessibilityLabel("LXMF address")
                .accessibilityValue(error.map { "\(text). \($0)" } ?? text)
            if let error {
                SettingsPaneError(text: error)
            }
            Button("Paste address", action: paste)
                .buttonStyle(.macPanel(.link))
        }
        .onAppear { focused = true }
    }
    #endif

    /// Whether the entry can be blocked.
    private func isValid(_ result: Result<Data, BlockAddressError>) -> Bool {
        if case .success = result { return true }
        return false
    }

    /// The message under the field: shown once the entry is complete or clearly wrong, never
    /// while a valid address is still being typed.
    private func errorMessage(_ result: Result<Data, BlockAddressError>) -> String? {
        guard case .failure(let error) = result else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let hasNonHex = trimmed.contains { !$0.isHexDigit }
        if hasNonHex || trimmed.count >= ContactAddress.byteCount * 2 || !focused {
            return error.message
        }
        return nil
    }
}

/// Settings → Help (`mvp-safety-help`, `mvp-safety-support` boards): Contact support opens the
/// website contact form on Help with the app in the browser, Report a problem shows a short
/// checklist before the same form, and the support page and the privacy policy open in the
/// browser. No mail app or email account is needed, and nothing is attached. Abuse goes through
/// Report on a person or a message instead.
struct HelpView: View {
    /// Opens Blocked contacts.
    let openBlockedContacts: () -> Void
    /// Opens the Report a problem checklist.
    let openReportProblem: () -> Void

    @Environment(\.openURL) private var openURL

    /// The rows.
    var body: some View {
        ContactScreen(title: "Help") {
            RowGroup {
                Button {
                    openURL(HelpAction.contactSupport.url)
                } label: {
                    ContactRow(
                        systemImage: "globe",
                        title: HelpAction.contactSupport.title,
                        subtitle: HelpAction.contactSupport.subtitle
                    )
                }
                .buttonStyle(.plain)
                .accessibilityHint(HelpText.contactFormHint)
                ContactRowDivider()
                Button(action: openReportProblem) {
                    ContactRow(
                        systemImage: "exclamationmark.bubble",
                        title: HelpAction.reportProblem.title,
                        subtitle: HelpAction.reportProblem.subtitle
                    )
                }
                .buttonStyle(.plain)
            }
            ContactSection(title: "Unwanted messages") {
                RowGroup {
                    Button(action: openBlockedContacts) {
                        ContactRow(systemImage: "nosign", title: "Blocked contacts")
                    }
                    .buttonStyle(.plain)
                }
                ReportHint(HelpText.reportHint)
            }
            ContactSection(title: "On the web") {
                RowGroup {
                    linkRow(.supportPage, systemImage: "globe")
                    ContactRowDivider()
                    linkRow(.privacyPolicy, systemImage: "checkmark.shield")
                }
            }
        }
    }

    /// The support page or the privacy policy, in Safari.
    private func linkRow(_ action: HelpAction, systemImage: String) -> some View {
        Button {
            openURL(action.url)
        } label: {
            ContactRow(systemImage: systemImage, title: action.title)
        }
        .buttonStyle(.plain)
        .accessibilityHint(HelpText.webHint)
    }
}

/// Settings → Help → Report a problem (`brProblem` in the `mvp-safety-help` board): what to
/// include, then Open contact form opens the website form on Help with the app. MagHop attaches
/// no logs, chats or addresses.
struct ReportProblemView: View {
    @Environment(\.openURL) private var openURL

    /// The checklist and the footer action.
    var body: some View {
        SettingsContactScreen(
            title: "Report a problem",
            message: "Tell us what went wrong so we can help.",
            actions: ScreenActions(primary: ScreenAction(title: "Open contact form", hint: HelpText.contactFormHint) {
                openURL(HelpAction.reportProblem.url)
            })
        ) {
            ContactSection(title: "What to include") {
                RowGroup {
                    ContactRow(
                        systemImage: "point.3.connected.trianglepath.dotted",
                        title: "What you did",
                        subtitle: "The steps that led to the problem",
                        showsChevron: false
                    )
                    ContactRowDivider()
                    ContactRow(
                        systemImage: "exclamationmark.bubble",
                        title: "What happened",
                        subtitle: "What you saw and what you expected",
                        showsChevron: false
                    )
                    ContactRowDivider()
                    ContactRow(
                        systemImage: "info.circle",
                        title: "App version",
                        subtitle: "Optional, if you know it",
                        showsChevron: false
                    )
                }
                ReportHint("Keep passwords, private keys and backups out of your message. MagHop won’t attach logs or chats.")
            }
            ContactSection(title: "Reporting abuse?") {
                ReportHint("Open the person’s chat and choose More → Report.")
            }
        }
        .environment(\.magHopPanelActions, true)
    }
}

/// The platform words of Help: Safari and touch and hold on iPhone and iPad; the browser,
/// Control-click and Shift-F10 on the Mac (audit 20).
enum HelpText {
    #if os(macOS)
    /// How to report a person or a message.
    static let reportHint = "To report someone, open their chat and choose More → Report. To include a specific message, Control-click it or press Shift-F10 and choose Report message."
    /// The hint of the contact form.
    static let contactFormHint = "Opens the contact form in your browser"
    /// The hint of a web page.
    static let webHint = "Opens in your browser"
    #else
    /// How to report a person or a message.
    static let reportHint = "To report someone, open their chat and choose More → Report. To include a specific message, touch and hold it."
    /// The hint of the contact form.
    static let contactFormHint = "Opens the contact form in Safari"
    /// The hint of a web page.
    static let webHint = "Opens in Safari"
    #endif
}
