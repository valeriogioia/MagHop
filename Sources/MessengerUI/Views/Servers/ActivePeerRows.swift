// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// The focus of an active peer list: the search field or the row with the keyboard, and where
/// VoiceOver returns to when a choice closes. The screen owns both, so they outlive the rows.
struct ActivePeerListFocus {
    /// The search field, the row or the New chat offer with the keyboard focus.
    let keyboard: FocusState<ActivePeerFocus?>.Binding
    /// The row, the section heading or the screen title with the VoiceOver focus.
    let voiceOver: AccessibilityFocusState<ActivePeerFocus?>.Binding
    /// The row or the offer that the arrows reached from the search field on iPad and iPhone,
    /// where only a text field can be given the keyboard. The field keeps it meanwhile.
    var marked: Binding<ActivePeerFocus?> = .constant(nil)

    /// What the keys act on, with the ring: the marked row, or else what has the keyboard.
    var current: ActivePeerFocus? {
        let keyboard = keyboard.wrappedValue
        return keyboard == .field ? marked.wrappedValue ?? keyboard : keyboard
    }

    /// Moves the keys to a place in the list, or away from it with nil.
    @MainActor
    func move(to target: ActivePeerFocus?) {
        #if os(iOS)
        switch target {
        case .row, .offer:
            marked.wrappedValue = target
            keyboard.wrappedValue = .field
            if UIAccessibility.isVoiceOverRunning { voiceOver.wrappedValue = target }
        case .field, .section, .screen, nil:
            marked.wrappedValue = nil
            keyboard.wrappedValue = target
        }
        #else
        keyboard.wrappedValue = target
        #endif
    }
}

extension View {
    /// Scrolls to the row that the arrows reach.
    func scrollsToMarkedPeer(_ focus: ActivePeerListFocus) -> some View {
        ScrollViewReader { proxy in
            onChange(of: focus.current) { _, current in
                if case .row(let destination) = current { proxy.scrollTo(destination) }
            }
        }
    }
}

/// "Active peers · 34", or "Active peers · 2 of 34" while searching, with "Last 30 min" on the
/// trailing edge. At the largest text sizes the count and the window stand below the name.
struct ActivePeersHeading: View {
    let results: ActivePeerResults
    let focus: ActivePeerListFocus

    @Environment(\.magHopSettingsPane) private var settingsPane
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.isDuo) private var isDuo

    /// The heading, where VoiceOver returns when the person chosen left the list.
    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 2) {
                SectionTitle(text: ActivePeerSearchText.section)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline) {
                        count
                        Spacer(minLength: 8)
                        window
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        count
                        window.padding(.leading, 4)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityFocused(focus.voiceOver, equals: .section)
        } else {
            HStack(alignment: .firstTextBaseline) {
                SectionTitle(text: results.heading(on: ActivePeerSurface(isDuo: isDuo)))
                    .monospacedDigit()
                    .accessibilityFocused(focus.voiceOver, equals: .section)
                Spacer(minLength: 8)
                window
            }
        }
    }

    /// "2 of 34", kept together on its own line.
    private var count: some View {
        SectionTitle(text: results.countText)
            .fixedSize()
    }

    /// "Last 30 min".
    private var window: some View {
        Text(ActivePeerSearchText.window)
            .font(settingsPane ? .system(size: 12) : .subheadline)
            .foregroundStyle(.secondary)
            .fixedSize()
            .padding(.trailing, 4)
    }
}

extension ActivePeerSurface {
    /// The surface of this device.
    @MainActor
    init(isDuo: Bool) {
        self = isDuo ? .duo : MagHopDevice.isPhone ? .phone : .wide
    }
}

/// The rows of "Active peers" in Connection and in a server's details (`mvp-peer-rows`,
/// `peer-server`, `peer-search-*`): the whole row opens the choice of what to do with the person.
struct ActivePeersGroup: View {
    let results: ActivePeerResults
    let now: Date
    let peers: ActivePeerActionsModel
    let focus: ActivePeerListFocus
    /// The most the group grows to: taller lists scroll inside its border, so what stands around
    /// the group never moves. Nil shows every row.
    var maxHeight: CGFloat?
    /// Answers a key on a row with the keyboard focus; false leaves it to the system.
    let press: (ActivePeerKey) -> Bool

    /// The height of the rows, for a group that scrolls.
    @ViewState private var contentHeight = CGFloat.infinity
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The rows with their dividers, clipped so a pressed row keeps the group's corners.
    var body: some View {
        let radius = settingsPane ? MagHopStyle.settingsGroupRadius : MagHopStyle.groupRadius
        Group {
            if let maxHeight {
                ScrollView {
                    rows
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
                        .activePeerRowSpace()
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollsToMarkedPeer(focus)
                .keepsActivePeerInPlace(results)
                .frame(height: min(contentHeight, maxHeight))
            } else {
                rows
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .rowGroupBackground(.standard, cornerRadius: radius)
    }

    /// The rows, built as they scroll into view in a long list.
    @ViewBuilder
    private var rows: some View {
        if results.matches.count > 50 {
            LazyVStack(alignment: .leading, spacing: 0) { people }
        } else {
            VStack(alignment: .leading, spacing: 0) { people }
        }
    }

    /// One row per person, each with the divider above it.
    private var people: some View {
        ForEach(results.matches) { match in
            VStack(spacing: 0) {
                if match.id != results.matches.first?.id {
                    Divider().magHopGroupDividerInsets(leading: 62)
                }
                ActivePeerRowView(match: match, now: now, peers: peers, focus: focus, press: press)
            }
            .activePeerRowPlace(match.id)
        }
    }
}

/// One active peer: photo or initials, the name, when it was heard, In contacts or Blocked, and
/// a chevron. The name and the photo come from the network, so a row without a name or with a
/// name used twice also shows its short address.
///
/// A personal status stands alone under the name, and the time then moves beside the name. The row
/// reads it itself: the list, its order and its count never depend on it, and only rows on screen
/// look it up.
private struct ActivePeerRowView: View {
    let match: ActivePeerMatch
    let now: Date
    let peers: ActivePeerActionsModel
    let focus: ActivePeerListFocus
    /// Answers a key; false leaves it to the system.
    let press: (ActivePeerKey) -> Bool

    @Environment(\.magHopSettingsPane) private var settingsPane
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.followActivePeer) private var follow
    @Environment(\.activePeerSplit) private var split
    @Environment(\.activePeerRowPlaces) private var places

    /// The person of the row.
    private var row: ActivePeerRow { match.row }

    /// F10, which with Shift is the keyboard's secondary click.
    private static let functionTen = KeyEquivalent("\u{F70D}")

    /// The row as one button, with the same actions for VoiceOver.
    var body: some View {
        let status = peers.contacts.messenger.personalStatus(for: row.destination, at: now)
        Button(action: open) {
            content(status)
                .contentShape(Rectangle())
        }
        .buttonStyle(ActivePeerRowStyle(
            isOpen: peers.selection?.destination == row.destination,
            isFocused: focus.current == .row(row.destination)
        ))
        .modifier(ActivePeerRowKeyboard(isOn: !MagHopDevice.isPhone || split != nil, open: open, press: press))
        .focused(focus.keyboard, equals: .row(row.destination))
        .onKeyPress(keys: [Self.functionTen], phases: .down) { press in
            guard press.modifiers.contains(.shift) else { return .ignored }
            open()
            return .handled
        }
        .activePeerSecondaryClick(open)
        .anchorPreference(key: ActivePeerAnchors.self, value: .bounds) { [row.destination: $0] }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(match.accessibilityLabel(now: now, status: status))
        .accessibilityHint("Show actions.")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { open() }
        .accessibilityActions {
            ForEach(row.state.actions) { action in
                Button(action.title) { run(action) }
            }
        }
        .accessibilityFocused(focus.voiceOver, equals: .row(row.destination))
        .onChange(of: status?.text) { places?.keepForNewHeight() }
    }

    /// The row's layout for the device and the text size.
    @ViewBuilder
    private func content(_ status: PeerPersonalStatus?) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            stacked(status)
        } else if MagHopDevice.isPhone {
            compact(status)
        } else {
            // A narrow window or a long name leaves no room for the columns.
            ViewThatFits(in: .horizontal) {
                wide(status)
                compact(status)
            }
        }
    }

    /// iPhone: the name over the state, the short address and the time; with a personal status the
    /// time stands beside the name.
    private func compact(_ status: PeerPersonalStatus?) -> some View {
        HStack(spacing: 10) {
            avatar(size: 37)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    name.lineLimit(2)
                    if status != nil {
                        Spacer(minLength: 0)
                        line(verbatim: time).fixedSize()
                    }
                }
                if let status { note(status) }
                detail(showsTime: status == nil)
            }
            if status == nil { Spacer(minLength: 8) }
            marker
            chevron
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 8)
        .frame(minHeight: 56)
    }

    /// The largest text sizes: the name beside the avatar, then every detail on its own line.
    private func stacked(_ status: PeerPersonalStatus?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                avatar(size: 44)
                name
                Spacer(minLength: 0)
                marker
            }
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    if let status { note(status) }
                    ForEach([match.announcedText].compactMap { $0 } + details(showsTime: true), id: \.self) { line(verbatim: $0) }
                }
                Spacer(minLength: 0)
                chevron
            }
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// iPad and Mac: the state in words and the time in their own columns, level with the name when
    /// a personal status stands under it.
    private func wide(_ status: PeerPersonalStatus?) -> some View {
        HStack(spacing: 11) {
            avatar(size: settingsPane ? 30 : 34)
            VStack(alignment: .leading, spacing: 2) {
                if let status {
                    HStack(alignment: .firstTextBaseline, spacing: 11) {
                        name.lineLimit(1)
                        Spacer(minLength: 12)
                        columns
                    }
                    note(status)
                } else {
                    name.lineLimit(1)
                }
                if let announced = match.announcedText {
                    Text(verbatim: announced)
                        .lineLimit(1)
                }
                if let address = row.shortAddress {
                    Text(verbatim: address)
                        .font(settingsPane ? .system(size: 12, design: .monospaced) : .system(.footnote, design: .monospaced))
                }
            }
            if status == nil {
                Spacer(minLength: 12)
                columns
            }
            chevron
        }
        .font(settingsPane ? .system(size: 12) : .subheadline)
        .foregroundStyle(.secondary)
        .padding(.horizontal, settingsPane ? MagHopStyle.settingsRowInset : 15)
        // The note fits into the height of the other rows.
        .padding(.vertical, status == nil ? 7 : 4)
        .frame(minHeight: settingsPane ? 44 : 52)
    }

    /// The state in words and the time, on iPad and Mac.
    @ViewBuilder
    private var columns: some View {
        if let label = row.state.label {
            Label(label, systemImage: markerSymbol)
                .labelStyle(.titleAndIcon)
                .fixedSize()
        }
        Text(time)
            .monospacedDigit()
            .fixedSize()
            .frame(minWidth: settingsPane ? 80 : 90, alignment: .trailing)
    }

    /// The personal status: one line at the standard sizes, all of it at the largest. Its length
    /// never decides between the layouts of a row.
    private func note(_ status: PeerPersonalStatus) -> some View {
        let isLarge = dynamicTypeSize.isAccessibilitySize
        return Text(verbatim: status.isolatedText)
            .font(settingsPane ? .system(size: 12) : .subheadline)
            .foregroundStyle(Color.primary)
            .multilineTextAlignment(.leading)
            .lineLimit(isLarge ? nil : 1)
            .fixedSize(horizontal: false, vertical: isLarge)
            .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, alignment: .leading)
    }

    /// The photo, or the initials.
    private func avatar(size: CGFloat) -> some View {
        PeerAvatar(peer: StoredPeer(destination: row.destination, displayName: row.name), size: size)
    }

    /// The name, or Unnamed.
    private var name: some View {
        Text(verbatim: row.title)
            .font(settingsPane ? .system(size: 13, weight: .semibold) : .body.weight(.semibold))
            .foregroundStyle(isChosenBesideList ? AnyShapeStyle(MagHopThemedStyle.accent) : AnyShapeStyle(Color.primary))
            .multilineTextAlignment(.leading)
    }

    /// Whether the choice of this person stands beside the list, on iPhone Duo.
    private var isChosenBesideList: Bool {
        split != nil && peers.selection?.destination == row.destination
    }

    /// Why the person matches, then "Blocked · 2ea9c0…4cc3 · 26 min ago"; nothing when neither
    /// applies.
    @ViewBuilder
    private func detail(showsTime: Bool) -> some View {
        let details = details(showsTime: showsTime)
        if let announced = match.announcedText {
            line(verbatim: announced)
        }
        if !details.isEmpty {
            line(verbatim: details.joined(separator: " · "))
        }
    }

    /// The state of a blocked person, the short address and the time, with only those that apply.
    private func details(showsTime: Bool) -> [String] {
        [row.state == .blocked ? row.state.label : nil, row.shortAddress, showsTime ? time : nil].compactMap { $0 }
    }

    /// A line under the name.
    private func line(verbatim text: String) -> some View {
        Text(verbatim: text)
            .font(.subheadline)
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// When the person was heard.
    private var time: String {
        row.lastHeard.map { ActivePeerText.ago($0, now: now) } ?? "Never heard"
    }

    /// The checked person of a contact or the slash of a block; nothing for a new person.
    @ViewBuilder
    private var marker: some View {
        if row.state != .new {
            Image(systemName: markerSymbol)
                .font(.system(size: dynamicTypeSize.isAccessibilitySize ? 28 : 16))
                .foregroundStyle(.secondary)
        }
    }

    /// The symbol of the state.
    private var markerSymbol: String {
        row.state == .blocked ? "nosign" : "person.badge.checkmark"
    }

    /// The chevron of a row that opens something.
    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(settingsPane ? .system(size: 11, weight: .semibold) : .footnote.weight(.semibold))
            .foregroundStyle(.tertiary)
    }

    /// Opens the choice of this person.
    private func open() {
        peers.open(row)
    }

    /// Runs a VoiceOver action as the choice would: the state is read again first.
    private func run(_ action: ActivePeerAction) {
        peers.open(row)
        if let destination = peers.perform(action) { follow?(action, destination) }
    }
}

/// The pressed fill, which stays while the choice is open, and the separate focus ring.
private struct ActivePeerRowStyle: ButtonStyle {
    let isOpen: Bool
    let isFocused: Bool

    /// The corners of the ring, inside those of the group on each device.
    private static var ringRadius: CGFloat {
        #if os(macOS)
        10
        #else
        17
        #endif
    }

    /// The row on its fill, inside its ring.
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                if configuration.isPressed || isOpen {
                    Rectangle().fill(MagHopThemedStyle.infoFill)
                }
            }
            .overlay {
                if isFocused {
                    RoundedRectangle(cornerRadius: Self.ringRadius, style: .continuous)
                        .strokeBorder(MagHopThemedStyle.accent, lineWidth: MagHopDevice.isPhone ? 3 : 2.5)
                        .padding(1)
                }
            }
    }
}

/// The keyboard of a row on iPad and Mac: ↑ and ↓ move between people and the search field,
/// Return and Space open the choice, and Escape leaves the search step by step.
struct ActivePeerRowKeyboard: ViewModifier {
    let isOn: Bool
    let open: () -> Void
    let press: (ActivePeerKey) -> Bool

    /// The row, focusable where a keyboard is expected.
    @ViewBuilder
    func body(content: Content) -> some View {
        if isOn {
            content
                .focusable()
                .focusEffectDisabled()
                .onKeyPress(keys: [.upArrow, .downArrow], phases: [.down, .repeat]) { press in
                    #if os(iOS)
                    // The system moves the focus here; the app can only give it to a text field.
                    .ignored
                    #else
                    self.press(press.key == .upArrow ? .up : .down) ? .handled : .ignored
                    #endif
                }
                .onKeyPress(keys: [.return, .space], phases: .down) { press in
                    // Command-Return belongs to the screen, as Send in Share contact.
                    guard !press.modifiers.contains(.command) else { return .ignored }
                    open()
                    return .handled
                }
                .onKeyPress(.escape) { press(.escape) ? .handled : .ignored }
        } else {
            content
        }
    }
}

/// Where each row is, for the popover of the choice.
struct ActivePeerAnchors: PreferenceKey {
    static let defaultValue: [Data: Anchor<CGRect>] = [:]

    /// Merges the rows; an address is listed once.
    static func reduce(value: inout [Data: Anchor<CGRect>], nextValue: () -> [Data: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}

private extension View {
    /// Runs `action` on a secondary click. A touch and hold needs nothing here: the row stays
    /// pressed and opens when the finger lifts, and a scroll can still start on it.
    @ViewBuilder
    func activePeerSecondaryClick(_ action: @escaping () -> Void) -> some View {
        #if os(macOS)
        onMacSecondaryClick(action)
        #else
        gesture(SecondaryClickGesture(action: action))
        #endif
    }
}

#if os(iOS)
/// A click with the secondary button of a mouse or trackpad on iPad.
private struct SecondaryClickGesture: UIGestureRecognizerRepresentable {
    let action: () -> Void

    /// A tap that only the secondary button makes.
    func makeUIGestureRecognizer(context: Context) -> UITapGestureRecognizer {
        let tap = UITapGestureRecognizer()
        tap.buttonMaskRequired = .secondary
        tap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
        return tap
    }

    /// Runs the action once the click ended.
    func handleUIGestureRecognizerAction(_ recognizer: UITapGestureRecognizer, context: Context) {
        if recognizer.state == .ended { action() }
    }
}
#endif
