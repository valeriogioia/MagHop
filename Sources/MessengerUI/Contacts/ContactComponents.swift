// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import RNSKit
import SwiftUI

/// A screen of the contact flows, as in the `mvp-add`, `mvp-save`, and `mvp-person` boards: an
/// optional hero icon, a large title with helper text, scrolling content, and an optional footer
/// (primary or quiet actions) anchored above the bottom safe area.
struct ContactScreen<Content: View, Footer: View>: View {
    let title: String?
    var message: String?
    var hero: String?
    /// The name of the screen for navigation and VoiceOver; the title by default.
    var barTitle: String?
    /// Whether the screen is in the iPad's sheet of Contacts: on the canvas, with the name of the
    /// screen in the bar.
    var isInContacts = false
    @ViewBuilder let content: () -> Content
    @ViewBuilder let footer: () -> Footer
    /// Whether the screen is in the iPad's 300 pt contact pane, with its 16 pt side margins.
    @Environment(\.isContactPane) private var isPane

    /// Whether the screen fills the Mac inspector, which takes one 15 pt side inset.
    @Environment(\.isMacInspector) private var isMacInspector

    /// The side inset: 15 pt in the Mac inspector (≈251 pt inside its divider), else the
    /// screen inset.
    private var sideInset: CGFloat {
        isMacInspector ? MagHopStyle.inspectorInset : MagHopStyle.screenInset
    }

    /// Whether the screen stands above the fold of iPhone Duo, without room for the symbol.
    @Environment(\.isAboveDuoFold) private var isAboveFold
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Whether the actions end the content instead of staying in place: above the fold a large
    /// button in place would cover the field.
    private var scrollsFooter: Bool { isAboveFold && typeSize.isAccessibilitySize }

    /// The scrolling content with the footer below.
    var body: some View {
        DuoFoldingPage(
            spacing: MagHopStyle.groupGap,
            insets: EdgeInsets(
                top: isMacInspector ? 0 : 12, leading: isPane ? 16 : sideInset, bottom: 24, trailing: isPane ? 16 : sideInset
            )
        ) {
            if let hero, !isAboveFold {
                ContactHero(systemImage: hero)
            }
            if let title {
                VStack(alignment: .leading, spacing: 8) {
                    Text(title)
                        .magHopLargeTitle()
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    if let message {
                        Text(message)
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            content()
            if scrollsFooter, Footer.self != EmptyView.self {
                VStack(spacing: 4) {
                    footer()
                }
            }
        } footer: {
            if !scrollsFooter, Footer.self != EmptyView.self {
                VStack(spacing: 4) {
                    footer()
                }
                .padding(.horizontal, isPane ? 16 : sideInset)
                .padding(.vertical, 8)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        // The iPad contact pane sits on the boards' raised surface (`.mh-inspect`, `--surface`),
        // under its muted groups; full screens keep the canvas.
        .background((isPane && !isInContacts ? MagHopSurface.group : MagHopSurface.background).ignoresSafeArea())
        .contactNavigationTitle(barTitle ?? title ?? "", isShown: isInContacts)
    }
}

extension ContactScreen where Footer == EmptyView {
    /// Creates a screen without a footer.
    init(
        title: String?,
        message: String? = nil,
        hero: String? = nil,
        barTitle: String? = nil,
        isInContacts: Bool = false,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.message = message
        self.hero = hero
        self.barTitle = barTitle
        self.isInContacts = isInContacts
        self.content = content
        self.footer = { EmptyView() }
    }
}

/// The environment key of `isMacInspector`.
private struct MacInspectorKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Whether the contact screens in this subtree fill the 282 pt Mac inspector: one 15 pt
    /// side inset, an 82 pt portrait with a 21 pt name, and one network panel. Off on iPhone
    /// and iPad.
    var isMacInspector: Bool {
        get { self[MacInspectorKey.self] }
        set { self[MacInspectorKey.self] = newValue }
    }
}

extension MagHopStyle {
    /// The single side inset of the Mac inspector (UI review, 05).
    static let inspectorInset: CGFloat = 15
}

/// The rounded tile with a symbol above the title of a step (`mvHero` in the HTML).
struct ContactHero<Symbol: View>: View {
    @ViewBuilder let symbol: Symbol

    @Environment(\.magHopTheme) private var theme

    /// The tinted tile.
    var body: some View {
        symbol
            .font(.system(size: 30, weight: .regular))
            .foregroundStyle(MagHopThemedStyle.accent)
            .frame(width: 72, height: 72)
            .background(
                // Pop: the soft cobalt tile of the boards; Glass: the original tint.
                theme == .pop ? AnyShapeStyle(MagHopThemedStyle.infoFill) : AnyShapeStyle(MagHopStyle.accent.opacity(0.12)),
                in: RoundedRectangle(cornerRadius: 20, style: .continuous)
            )
            .accessibilityHidden(true)
    }
}

extension ContactHero where Symbol == Image {
    /// Creates the tile with a system symbol.
    init(systemImage: String) {
        self.init { Image(systemName: systemImage) }
    }
}

/// A titled group of the contact screens (`mvSection` in the HTML).
struct ContactSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    /// The header above the content.
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }
}

/// One row of a group: a symbol or an avatar, a title, an optional subtitle, and a chevron when
/// it navigates. At accessibility text sizes the leading element moves above the text.
struct ContactRow<Leading: View>: View {
    let title: String
    var subtitle: String?
    var showsChevron = true
    var titleIsSecondary = false
    /// A peer's personal status, on its own line between the title and the subtitle: inert,
    /// direction-isolated text that truncates at standard sizes and wraps at accessibility sizes.
    var status: PeerPersonalStatus?
    @ViewBuilder let leading: () -> Leading

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The row content.
    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 14))
        HStack(alignment: .center, spacing: 10) {
            layout {
                leading()
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(titleIsSecondary ? .secondary : .primary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if let status {
                        Text(verbatim: status.isolatedText)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let subtitle {
                        subtitleText(subtitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Spacer(minLength: 0)
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: MagHopStyle.minimumTarget + 12, alignment: .leading)
        .contentShape(Rectangle())
    }

    /// The subtitle, led by "Public · " in the accent color when the status is public.
    private func subtitleText(_ subtitle: String) -> Text {
        guard status?.isPublic == true else { return Text(subtitle) }
        return Text("\(Text("Public").fontWeight(.semibold).foregroundStyle(MagHopThemedStyle.accent)) · \(subtitle)")
    }
}

extension ContactRow where Leading == ContactRowSymbol {
    /// Creates a row led by an SF Symbol.
    init(systemImage: String, title: String, subtitle: String? = nil, showsChevron: Bool = true) {
        self.title = title
        self.subtitle = subtitle
        self.showsChevron = showsChevron
        self.leading = { ContactRowSymbol(systemImage: systemImage) }
    }
}

/// The accent symbol at the start of a row, hidden from VoiceOver.
struct ContactRowSymbol: View {
    let systemImage: String

    /// The symbol in a fixed-width column.
    var body: some View {
        Image(systemName: systemImage)
            .font(.title3)
            .foregroundStyle(MagHopThemedStyle.accent)
            .frame(width: 28)
            .accessibilityHidden(true)
    }
}

/// The separator between the rows of a group, inset from the leading edge.
struct ContactRowDivider: View {
    /// The inset line.
    var body: some View {
        Divider()
            .padding(.leading, 16)
    }
}

/// A row for a saved contact or a heard peer: avatar, name, the personal status when there is one
/// (`mvp-status-contacts-*`), and the 4…4 address with the network activity tier, which tells
/// apart peers with the same name; a public status is marked "Public" on that line. VoiceOver
/// reads the name, the status with its source, the last four address digits one by one, and the
/// network activity.
struct CandidateRow: View {
    /// The active theme, for the list avatar size.
    @Environment(\.magHopTheme) private var theme

    let candidate: ContactCandidate
    let now: Date
    /// The peer's personal status, shown under the name; nil leaves no placeholder.
    var status: PeerPersonalStatus?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The row.
    var body: some View {
        ContactRow(
            title: candidate.label,
            subtitle: candidate.isBlocked ? blockedSubtitle : subtitle,
            showsChevron: !candidate.isBlocked,
            titleIsSecondary: candidate.name == nil,
            // A blocked contact shows no personal status or reachability (`bcContacts`).
            status: candidate.isBlocked ? nil : status
        ) {
            PeerAvatar(peer: StoredPeer(destination: candidate.destination, displayName: candidate.name), size: theme.listAvatarSize, tones: .candidates)
        }
        .overlay(alignment: .trailing) {
            if candidate.isBlocked {
                BlockedLabel()
                    .font(.subheadline)
                    .padding(.trailing, 16)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    /// The second line of a blocked contact: the address only, without reachability.
    private var blockedSubtitle: String {
        dynamicTypeSize.isAccessibilitySize
            ? ContactFormatting.compactAddress(candidate.destination)
            : ContactFormatting.shortAddress(candidate.destination)
    }

    /// The second line: the 4…4 address and the time since the peer was last heard, without a
    /// status time.
    private var subtitle: String {
        ContactFormatting.candidateLine(candidate.destination, lastHeard: candidate.lastHeard, now: now)
    }

    /// Name, status with its source, address ending, last time heard, and saved state for
    /// VoiceOver.
    private var accessibilityText: Text {
        let name = candidate.name ?? "Unnamed"
        let note = status.map { ", \($0.accessibilityDescription)" } ?? ""
        let ending = Text(verbatim: String(candidate.destination.hex.suffix(4))).speechSpellsOutCharacters()
        let heard = ContactFormatting.spokenElapsed(since: candidate.lastHeard, now: now)
        let saved = candidate.isSaved ? ", saved contact" : ""
        if candidate.isBlocked {
            return Text("\(Text(verbatim: name)), blocked, address ending \(ending)\(saved)")
        }
        return Text("\(Text(verbatim: name + note)), address ending \(ending), \(heard)\(saved)")
    }
}

/// The full 32-digit address in a monospaced, wrapping card that copies it when tapped
/// (`mvAddressCard` in the HTML). The copy is the unbroken lowercase address; the confirmation
/// is shown and announced after the clipboard was written.
///
/// In the iPad contact pane (`.mh-address` on the iPad boards) the card holds only the address,
/// in regular monospaced Footnote, and the copy symbol in the accent color, which turns into a
/// green checkmark once copied, on the pane's muted grey fill; the "Copy address" line is left
/// out.
struct AddressCopyCard: View {
    let address: Data

    @ViewState private var copied = false
    /// Whether the card is in the iPad inspector or contact sheet.
    @Environment(\.isContactPane) private var isPane
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The digits in a pane, and in the Contacts panel of the Mac, where Footnote is 10 pt.
    #if os(macOS)
    private static let paneFont = Font.system(size: 12.5, design: .monospaced)
    #else
    private static let paneFont = Font.system(.footnote, design: .monospaced)
    #endif

    /// The card.
    var body: some View {
        Button(action: copy) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    // With the largest text half an address is wider than a line, where the system
                    // adds a hyphen that is not part of it.
                    Text(dynamicTypeSize.isAccessibilitySize ? AddressCard.wrappable(address.hex) : ContactFormatting.wrappingAddress(address))
                        .font(isPane ? Self.paneFont : .system(.callout, design: .monospaced).weight(.semibold))
                        .lineSpacing(isPane ? 3 : 0)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .environment(\.layoutDirection, .leftToRight)
                    if !isPane {
                        Text(copied ? "Copied to clipboard" : "Copy address")
                            .font(.subheadline)
                            .foregroundStyle(copied ? MagHopStyle.connected : .secondary)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: isPane ? 17 : 18))
                    .foregroundStyle(symbolStyle)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, isPane ? 12 : 16)
            .padding(.vertical, isPane ? 10 : 12)
            .frame(maxWidth: .infinity, minHeight: MagHopStyle.minimumTarget, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Copy full LXMF address, \(Text(verbatim: address.hex).speechSpellsOutCharacters())"))
        .accessibilityValue(isPane && copied ? Text("Copied to clipboard") : Text(""))
        .rowGroupBackground(isPane ? .muted : .standard)
    }

    /// The copy symbol's color: the ink on full screens, the accent in the iPad contact pane
    /// and green there once copied.
    private var symbolStyle: AnyShapeStyle {
        guard isPane else { return AnyShapeStyle(.primary) }
        return copied ? AnyShapeStyle(MagHopStyle.connected) : AnyShapeStyle(MagHopThemedStyle.accent)
    }

    /// Writes the address to the clipboard, then confirms it for 2.6 seconds.
    private func copy() {
        guard Clipboard.copy(address.hex) else {
            AccessibilityNotification.Announcement("The address could not be copied.").post()
            return
        }
        copied = true
        AccessibilityNotification.Announcement("Address copied to clipboard.").post()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            copied = false
        }
    }
}

/// "Contact name (optional)" with its explanation, before an address is saved.
struct ContactNameField: View {
    @Binding var text: String
    /// What the empty field shows, such as the announced name.
    let prompt: String

    /// The label over the field.
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Contact name (optional)")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)
                .accessibilityHidden(true)
            TextField("Contact name (optional)", text: $text, prompt: Text(prompt))
                .font(.body)
                .submitLabel(.done)
                .padding(.horizontal, 16)
                .frame(minHeight: MagHopStyle.fieldHeight)
                .background(MagHopSurface.field, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(Color.secondary.opacity(0.18), lineWidth: 1)
                }
                .accessibilityLabel("Contact name, optional")
                .accessibilityHint("This name is only for your contact list.")
            Text("This name is only for your contact list.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.leading, 4)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
        }
    }
}

#if os(macOS)
/// "Contact name (optional)" over the field of a Mac panel, with its explanation; Return saves.
struct MacContactNameField: View {
    @Binding var text: String
    /// What the empty field shows, such as the announced name.
    let prompt: String
    let focused: FocusState<Bool>.Binding
    let submit: () -> Void

    /// The label over the field.
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Contact name (optional)")
                .font(.system(size: 13, weight: .semibold))
                .accessibilityHidden(true)
            MacPanelField(label: "Contact name, optional", prompt: prompt, text: $text, focused: focused, submit: submit)
                .accessibilityHint("This name is only for your contact list.")
            Text("This name is only for your contact list.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
        }
        .padding(.top, 15)
    }
}
#endif

/// A notice in the accent tint with a leading symbol (`mvCallout` in the HTML).
struct ContactCallout: View {
    let systemImage: String
    let text: String

    /// The tinted notice.
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: systemImage)
                .accessibilityHidden(true)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline)
        .foregroundStyle(MagHopThemedStyle.accent)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MagHopStyle.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// A secondary text action in the accent color, at least 44 points tall (`mv-quiet`).
struct QuietButtonLabel: View {
    let title: String

    /// The label.
    var body: some View {
        Text(title)
            .font(.headline)
            .foregroundStyle(MagHopThemedStyle.accent)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: MagHopStyle.actionHeight)
            .contentShape(Rectangle())
    }
}

/// The capsule search field of the contact lists.
struct ContactSearchField: View {
    let label: String
    let prompt: String
    @Binding var text: String
    /// The focus of a list searched in place, whose field shows an outline; nil elsewhere.
    var focus: FocusState<ActivePeerFocus?>.Binding?
    /// Whether the field shows its outline while it has the keyboard; not while a row has the ring.
    var showsOutline = true

    /// The field with its clear button.
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            if let focus {
                field.focused(focus, equals: .field)
            } else {
                field
            }
            if !text.isEmpty {
                Button {
                    text = ""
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
        .background(MagHopSurface.field, in: Capsule())
        .overlay {
            if focus?.wrappedValue == .field, showsOutline {
                Capsule().strokeBorder(MagHopThemedStyle.accent, lineWidth: 2)
            } else {
                Capsule().strokeBorder(Color.secondary.opacity(0.2), lineWidth: 1)
            }
        }
    }

    /// The text itself.
    private var field: some View {
        TextField(label, text: $text, prompt: Text(prompt))
            .autocorrectionDisabled()
            .accessibilityLabel(label)
    }
}

/// The empty state of a search: a hero, a title, and a line of help (`mvEmpty`).
struct ContactEmptyState: View {
    let systemImage: String
    let title: String
    let message: String

    /// The centered message.
    var body: some View {
        VStack(spacing: 10) {
            ContactHero(systemImage: systemImage)
            Text(title)
                .font(.headline)
                .multilineTextAlignment(.center)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// Names the screen for navigation and VoiceOver while the large title in the content stands
    /// in for the bar title, as in the boards (only the back button shows in the bar).
    ///
    /// - Parameter isShown: Whether the bar shows the title after all.
    func contactNavigationTitle(_ title: String, isShown: Bool = false) -> some View {
        #if os(iOS)
        self
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !isShown {
                    ToolbarItem(placement: .principal) {
                        Color.clear
                            .frame(width: 1, height: 1)
                            .accessibilityHidden(true)
                    }
                }
            }
        #else
        self.navigationTitle(title)
        #endif
    }
}
