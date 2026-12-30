// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// How a list of active peers and the choice of one share iPhone Duo (design/duo/README.md,
/// Active peers): beside each other on the opened display, or on the two sides of the fold when
/// the device stands half open. The cover display and one column keep the sheet of iPhone.
enum ActivePeerSplit: Equatable, Sendable {
    /// The list in the column of Chats, the choice in the rest; `gap` is the fold in book pose.
    case columns(listWidth: CGFloat, gap: CGFloat)
    /// The choice above the fold, the list below it. `lower` is the height from the lower edge
    /// of the fold to the end of the free space, 0 while the system keyboard fills that half.
    case seated(fold: CGFloat, lower: CGFloat)

    /// The split for an arrangement; nil where the choice opens as a sheet.
    init?(arrangement: DuoArrangement?, seating: DuoSeating?) {
        switch arrangement {
        case .columns(let listWidth, let gap):
            self = .columns(listWidth: listWidth, gap: gap)
        case .seated(let seats):
            let end = seating?.availableEnd ?? seats.below.maxY
            self = .seated(fold: seats.below.minY - seats.above.maxY, lower: max(0, end - seats.below.minY))
        case .single, nil:
            return nil
        }
    }

    /// Whether the choice stands above the fold.
    var isSeated: Bool {
        if case .seated = self { return true }
        return false
    }

    /// Whether the list leaves the lower half, which the system keyboard fills, for the upper
    /// one while its search is typed. A hardware keyboard leaves it below the fold.
    func raisesList(whileTyping isTyping: Bool) -> Bool {
        guard case .seated(_, let lower) = self else { return false }
        return isTyping && lower < DuoArrangement.minimumSeatHeight
    }

    /// The places of the list and the choice in the space of the screen, which ends where the
    /// free space of the display ends.
    ///
    /// - Parameter isTyping: Whether the search of the list is being typed.
    func frames(in size: CGSize, isTyping: Bool = false) -> (list: CGRect, pane: CGRect) {
        if raisesList(whileTyping: isTyping) {
            return (CGRect(origin: .zero, size: size), .zero)
        }
        switch self {
        case .columns(let listWidth, let gap):
            let list = min(listWidth, size.width)
            let start = min(list + gap, size.width)
            return (
                CGRect(x: 0, y: 0, width: list, height: size.height),
                CGRect(x: start, y: 0, width: size.width - start, height: size.height)
            )
        case .seated(let fold, let lower):
            let below = min(lower, size.height)
            return (
                CGRect(x: 0, y: size.height - below, width: size.width, height: below),
                CGRect(x: 0, y: 0, width: size.width, height: max(0, size.height - below - (below > 0 ? fold : 0)))
            )
        }
    }
}

extension EnvironmentValues {
    /// Whether the screens here have the whole display of iPhone Duo, so a list of active peers
    /// can show the choice beside it. Sheets do not.
    @Entry var offersActivePeerPanes = false

    /// How a list of active peers shares the display with the choice; nil on every other device
    /// and where the choice opens as a sheet.
    var activePeerSplit: ActivePeerSplit? {
        guard offersActivePeerPanes else { return nil }
        return ActivePeerSplit(arrangement: duoArrangement, seating: duoSeating)
    }
}

/// Places the list and the choice for a split; without one, the list alone. The list stays the
/// same view in every pose, with its scroll position and focus.
struct ActivePeerSplitLayout: Layout {
    let split: ActivePeerSplit?
    /// Whether the search of the list is being typed.
    var isTyping = false

    /// The whole space offered.
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    /// Places the list first and then the choice.
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = split?.frames(in: bounds.size, isTyping: isTyping)
        let places = [frames?.list ?? CGRect(origin: .zero, size: bounds.size), frames?.pane ?? .zero]
        for (subview, place) in zip(subviews, places) {
            subview.place(
                at: CGPoint(x: bounds.minX + place.minX, y: bounds.minY + place.minY), proposal: ProposedViewSize(place.size)
            )
        }
    }
}

/// The rule between two columns, to lay over the edge of one. A `Divider` on its own would lie
/// flat in an overlay, across the column.
struct ColumnRule: View {
    /// The row that makes the divider stand.
    var body: some View {
        HStack(spacing: 0) { Divider() }
    }
}

/// The pane of the choice on iPhone Duo (`peer-open`, `peer-seated`, `peer-search-open-*`): the person in a card, or
/// what to do while nobody is chosen.
struct ActivePeerPane: View {
    let peers: ActivePeerActionsModel
    let split: ActivePeerSplit
    let search: ActivePeerSearchModel
    /// Opens what Message or Contact details returned.
    let follow: (ActivePeerAction, Data) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The card in the middle of the pane, which scrolls on its own when it does not fit.
    var body: some View {
        ScrollView {
            Group {
                if peers.selection == nil {
                    guide
                } else {
                    ActivePeerCard(peers: peers, isWide: split.isSeated && !dynamicTypeSize.isAccessibilitySize, follow: follow)
                        .frame(maxWidth: split.isSeated ? .infinity : 386)
                }
            }
            .padding(.horizontal, split.isSeated ? 32 : 18)
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .defaultScrollAnchor(.center, for: .alignment)
        .background(MagHopSurface.background.ignoresSafeArea())
        .overlay(alignment: .leading) {
            if case .columns(_, let gap) = split, gap == 0 {
                ColumnRule().ignoresSafeArea()
            }
        }
        .accessibilityElement(children: .contain)
    }

    /// While nobody is chosen (`.dp-guide`).
    private var guide: some View {
        VStack(spacing: 9) {
            Image(systemName: "person.2")
                .font(.system(size: 34))
                .foregroundStyle(MagHopThemedStyle.accent)
                .accessibilityHidden(true)
            Text("Peer details")
                .font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Text(search.results(now: Date()).paneGuide)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: 275)
    }
}

/// An active peer with the full address and the actions, Review contact, and the Unblock
/// confirmation, as one card. The wide card stands above the fold with the person beside the
/// address and the actions in one row.
struct ActivePeerCard: View {
    @Bindable var peers: ActivePeerActionsModel
    let isWide: Bool
    /// Opens what Message or Contact details returned.
    let follow: (ActivePeerAction, Data) -> Void

    @Environment(\.magHopTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @FocusState private var nameFocused: Bool
    @AccessibilityFocusState private var headingFocused: Bool

    /// The card, refreshed every ten seconds for the last-heard time.
    var body: some View {
        TimelineView(.periodic(from: .now, by: 10)) { context in
            VStack(alignment: .leading, spacing: 0) {
                facts(now: context.date)
                if peers.step == .review {
                    nameEntry.padding(.top, 13)
                }
                note
                if peers.step == .choice, peers.waitsForConnection {
                    Label(ActivePeerText.waiting, systemImage: "clock")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 12)
                }
                if let failure = peers.failure {
                    Label(failure, systemImage: "exclamationmark.circle")
                        .font(.footnote)
                        .foregroundStyle(MagHopTone.badText)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 10)
                }
                buttons.padding(.top, 20)
            }
        }
        .padding(19)
        .background(MagHopSurface.group, in: shape)
        .overlay { shape.strokeBorder(MagHopThemedStyle.groupStroke, lineWidth: 1) }
        .overlay(alignment: .topTrailing) { closeButton.padding(13) }
        .onAppear { focusHeading() }
        .onChange(of: peers.step) { focusHeading() }
        .onChange(of: peers.selection?.destination) {
            focusHeading()
        }
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape) { peers.stepBack() }
    }

    /// The outline of the card.
    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 27, style: .continuous)
    }

    // MARK: - The person

    /// The person over the address, or beside it on the wide card.
    @ViewBuilder
    private func facts(now: Date) -> some View {
        if isWide {
            HStack(spacing: 14) {
                person(now: now)
                    .frame(maxWidth: .infinity, alignment: .leading)
                address
                    .fixedSize()
            }
            // Clear of the Close button.
            .padding(.trailing, 45)
        } else {
            person(now: now)
                .padding(.trailing, 45)
            Divider()
                .padding(.top, 14)
            address
                .padding(.top, 13)
        }
    }

    /// The photo or initials, the title of the step, the personal status in full, and when the
    /// person was heard after the source of the status.
    private func person(now: Date) -> some View {
        let status = peers.step == .choice ? peers.personalStatus(at: now) : nil
        let lastHeard = ActivePeerText.lastHeard(peers.lastHeard, now: now)
        let heard = status?.secondaryLine(activity: lastHeard) ?? lastHeard
        let state = peers.step == .choice ? peers.state.label : peers.title
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            if let destination = peers.selection?.destination {
                PeerAvatar(peer: StoredPeer(destination: destination, displayName: peers.name), size: 60)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: heading)
                    .font(.title2.weight(theme.titleWeight))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($headingFocused)
                if let status {
                    Text(verbatim: status.isolatedText)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel(status.noteAccessibilityLabel)
                }
                Text(verbatim: [state, heard].compactMap { $0 }.joined(separator: " · "))
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The title of the step.
    private var heading: String {
        switch peers.step {
        case .choice: peers.title
        case .review: "Review contact"
        case .confirmUnblock: ActivePeerText.unblockTitle(peers.title)
        }
    }

    /// The full address with its own copy button.
    @ViewBuilder
    private var address: some View {
        if let destination = peers.selection?.destination {
            SplitAddressRow(destination: destination, isWide: isWide)
                .id(destination)
        }
    }

    // MARK: - The step

    /// The explanation of the step.
    private var note: some View {
        let text = switch peers.step {
        case .choice: ActivePeerText.caution
        case .review: ActivePeerText.savedLocally
        case .confirmUnblock: ActivePeerText.unblockMessage
        }
        return Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 14)
    }

    /// The local name of Review contact, blank unless one was announced.
    private var nameEntry: some View {
        let field = RoundedRectangle(cornerRadius: 13, style: .continuous)
        return VStack(alignment: .leading, spacing: 5) {
            Text("Contact name")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Contact name", text: $peers.draftName, prompt: Text("Enter a name"))
                .textFieldStyle(.plain)
                .focused($nameFocused)
                .submitLabel(.done)
                .onSubmit(save)
                .padding(.horizontal, 13)
                .frame(minHeight: 48)
                .background(MagHopSurface.background, in: field)
                .overlay {
                    field.strokeBorder(
                        nameFocused ? MagHopThemedStyle.accent : MagHopThemedStyle.groupStroke, lineWidth: nameFocused ? 2 : 1
                    )
                }
                .accessibilityLabel("Contact name")
                .accessibilityHint(ActivePeerText.savedLocally)
        }
    }

    /// The actions of the step: over each other, or in one row on the wide card.
    private var buttons: some View {
        let layout = isWide ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 8))
        return layout {
            switch peers.step {
            case .choice:
                let actions = peers.state.actions
                ForEach(actions) { action in
                    Button { perform(action) } label: {
                        if action == .message {
                            Label(action.title, systemImage: "text.bubble")
                        } else {
                            Text(action.title)
                        }
                    }
                    .buttonStyle(ActivePeerCommandStyle(isMain: action == .message))
                    .keyboardShortcut(action == actions.first ? .defaultAction : nil)
                }
            case .review:
                Button("Save contact", action: save)
                    .buttonStyle(ActivePeerCommandStyle(isMain: true))
                    .disabled(!peers.canSave)
                    .keyboardShortcut(.defaultAction)
                Button("Cancel") { peers.stepBack() }
                    .buttonStyle(ActivePeerCommandStyle(isMain: false))
            case .confirmUnblock:
                Button("Cancel") { peers.stepBack() }
                    .buttonStyle(ActivePeerCommandStyle(isMain: true))
                    .keyboardShortcut(.defaultAction)
                Button("Unblock") { Task { await unblockActivePeer(peers) } }
                    .buttonStyle(ActivePeerCommandStyle(isMain: false))
                    .disabled(peers.isWorking)
            }
        }
    }

    /// Close on the choice, one step back otherwise; also Escape.
    private var closeButton: some View {
        let closes = peers.step == .choice
        return Button { peers.stepBack() } label: {
            Image(systemName: closes ? "xmark" : "chevron.left")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(MagHopThemedStyle.accent)
                .frame(width: MagHopStyle.minimumTarget, height: MagHopStyle.minimumTarget)
                .background(MagHopThemedStyle.mutedFill, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.cancelAction)
        .accessibilityLabel(closes ? "Close" : "Back")
    }

    // MARK: - Actions

    /// Runs an action and opens what it leads to.
    private func perform(_ action: ActivePeerAction) {
        guard let destination = peers.perform(action) else { return }
        follow(action, destination)
    }

    /// Saves the contact, announced once.
    private func save() {
        if peers.saveContact() {
            AccessibilityNotification.Announcement("Contact saved").post()
        }
    }

    /// Moves VoiceOver to the title of the step.
    private func focusHeading() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            headingFocused = true
        }
    }
}

/// "LXMF address" with the full address in two lines of sixteen digits and a copy button, on the
/// cards of iPhone Duo. The address always reads left to right, and VoiceOver reads it in groups
/// of four digits.
struct SplitAddressRow: View {
    let destination: Data
    /// Whether the row is as wide as its content, beside something else.
    var isWide = false
    /// Whether **LXMF address** stands over the digits.
    var showsLabel = true

    /// Whether the address was just copied.
    @ViewState private var copied = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The address and the button.
    var body: some View {
        let full = PeerPresentation.fullAddress(destination)
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                if showsLabel {
                    Text("LXMF address")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                Group {
                    if dynamicTypeSize.isAccessibilitySize {
                        Text(AddressCard.wrappable(full))
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        // Broken here, since the system breaks it with a hyphen. Pasting an
                        // address drops the line break.
                        Text(verbatim: "\(full.prefix(16))\n\(full.dropFirst(16))")
                            .fixedSize()
                            .textSelection(.enabled)
                    }
                }
                .font(.system(.callout, design: .monospaced))
                .environment(\.layoutDirection, .leftToRight)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("LXMF address, \(ActivePeerText.spokenAddress(destination))")
            if !isWide { Spacer(minLength: 0) }
            Button { copy(full) } label: {
                Image(systemName: copied ? "checkmark" : "square.on.square")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(MagHopThemedStyle.accent)
                    .frame(width: MagHopStyle.minimumTarget, height: MagHopStyle.minimumTarget)
                    .background(MagHopThemedStyle.infoFill, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(copied ? "Address copied" : "Copy LXMF address")
        }
    }

    /// Copies the address and says so for a moment.
    private func copy(_ address: String) {
        guard Clipboard.copy(address) else { return }
        copied = true
        AccessibilityNotification.Announcement("Address copied").post()
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }
}

/// The header of a list below the fold (`peer-seated`): Back, the title and the status in one
/// row, in place of the navigation bar, which would stand far above the list.
struct ActivePeerSeatedHeader<Trailing: View>: View {
    /// Where Back leads.
    let parent: String
    let title: String
    let titleFocus: AccessibilityFocusState<ActivePeerFocus?>.Binding
    /// Whether the list is searched: only Back and the title in the middle stay.
    var isSearching = false
    @ViewBuilder let trailing: Trailing

    @Environment(\.dismiss) private var dismiss
    @Environment(\.magHopTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The row, or several with the largest text.
    var body: some View {
        Group {
            if isSearching {
                searchRow
            } else {
                fullRow
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, MagHopStyle.screenInset)
        .background(MagHopSurface.background)
    }

    /// Back as a chevron and the title over the search field (`peer-search-seated-matches`).
    private var searchRow: some View {
        Text(verbatim: title)
            .font(.headline)
            .lineLimit(1)
            .accessibilityAddTraits(.isHeader)
            .accessibilityFocused(titleFocus, equals: .screen)
            .frame(maxWidth: .infinity, minHeight: MagHopStyle.minimumTarget)
            .padding(.horizontal, MagHopStyle.minimumTarget)
            .overlay(alignment: .leading) {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.left")
                        .fontWeight(.semibold)
                        .foregroundStyle(MagHopThemedStyle.accent)
                        .frame(width: MagHopStyle.minimumTarget, height: MagHopStyle.minimumTarget, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut("[", modifiers: .command)
                .accessibilityLabel("Back to \(parent)")
            }
    }

    /// Back with the parent, the title and the status.
    @ViewBuilder
    private var fullRow: some View {
        let isLarge = dynamicTypeSize.isAccessibilitySize
        let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            Button { dismiss() } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left").fontWeight(.semibold)
                    Text(parent).fontWeight(.medium)
                }
                .foregroundStyle(MagHopThemedStyle.accent)
                .frame(minHeight: MagHopStyle.minimumTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut("[", modifiers: .command)
            .accessibilityLabel("Back to \(parent)")
            Text(verbatim: title)
                .font(.title3.weight(theme.titleWeight))
                .foregroundStyle(.primary)
                .lineLimit(isLarge ? nil : 1)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused(titleFocus, equals: .screen)
            if !isLarge { Spacer(minLength: 8) }
            trailing
        }
    }
}

/// What the list means, under it on iPhone Duo.
struct ActivePeersNote: View {
    /// The note.
    var body: some View {
        Text("These people may not be reachable now.")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 6)
            .padding(.top, 3)
    }
}

extension View {
    /// Hides the navigation bar where the list has a header of its own: below the fold, and while
    /// it is searched beside the choice.
    @ViewBuilder
    func activePeerSeatedBar(_ isSeated: Bool) -> some View {
        #if os(iOS)
        toolbarVisibility(isSeated ? .hidden : .automatic, for: .navigationBar)
        #else
        self
        #endif
    }
}
