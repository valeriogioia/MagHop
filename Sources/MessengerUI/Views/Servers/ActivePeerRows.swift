// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// The focus of an active peer list: the keyboard's row, and where VoiceOver returns to when a
/// choice closes. The screen owns both, so they outlive the rows.
struct ActivePeerListFocus {
    /// The row with the keyboard focus, by address.
    let keyboard: FocusState<Data?>.Binding
    /// The row, the section heading or the screen title with the VoiceOver focus.
    let voiceOver: AccessibilityFocusState<ActivePeerFocus?>.Binding
}

/// "Active peers · 4", with "Last 30 min" on the trailing edge where there is room.
struct ActivePeersHeading: View {
    let count: Int
    let focus: ActivePeerListFocus

    @Environment(\.magHopSettingsPane) private var settingsPane
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The heading, where VoiceOver returns when the person chosen left the list.
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            SectionTitle(text: "Active peers · \(count)")
                .accessibilityFocused(focus.voiceOver, equals: .section)
            if !MagHopDevice.isPhone, !dynamicTypeSize.isAccessibilitySize {
                Spacer(minLength: 8)
                Text("Last 30 min")
                    .font(settingsPane ? .system(size: 12) : .subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.trailing, 4)
            }
        }
    }
}

/// The rows of "Active peers" in Connection and in a server's details (`mvp-peer-rows`,
/// `peer-server`): the whole row opens the choice of what to do with the person.
struct ActivePeersGroup: View {
    let rows: [ActivePeerRow]
    let now: Date
    let peers: ActivePeerActionsModel
    let focus: ActivePeerListFocus

    @Environment(\.magHopSettingsPane) private var settingsPane

    /// The rows with their dividers, clipped so a pressed row keeps the group's corners.
    var body: some View {
        let addresses = rows.map(\.destination)
        RowGroup(isLazy: rows.count > 50) {
            ForEach(rows) { row in
                if row.destination != addresses.first {
                    Divider().magHopGroupDividerInsets(leading: 62)
                }
                ActivePeerRowView(row: row, now: now, peers: peers, focus: focus) { offset in
                    if let next = ActivePeerFocus.neighbor(of: row.destination, offset: offset, in: addresses) {
                        focus.keyboard.wrappedValue = next
                    }
                }
            }
        }
        .clipShape(RoundedRectangle(
            cornerRadius: settingsPane ? MagHopStyle.settingsGroupRadius : MagHopStyle.groupRadius, style: .continuous
        ))
    }
}

/// One active peer: photo or initials, the name, when it was heard, In contacts or Blocked, and
/// a chevron. The name and the photo come from the network, so a row without a name or with a
/// name used twice also shows its short address.
private struct ActivePeerRowView: View {
    let row: ActivePeerRow
    let now: Date
    let peers: ActivePeerActionsModel
    let focus: ActivePeerListFocus
    /// Moves the keyboard focus by this many rows.
    let moveFocus: (Int) -> Void

    @Environment(\.magHopSettingsPane) private var settingsPane
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.followActivePeer) private var follow
    @Environment(\.activePeerSplit) private var split

    /// F10, which with Shift is the keyboard's secondary click.
    private static let functionTen = KeyEquivalent("\u{F70D}")

    /// The row as one button, with the same actions for VoiceOver.
    var body: some View {
        Button(action: open) {
            content
                .contentShape(Rectangle())
        }
        .buttonStyle(ActivePeerRowStyle(
            isOpen: peers.selection?.destination == row.destination,
            isFocused: focus.keyboard.wrappedValue == row.destination
        ))
        .modifier(ActivePeerRowKeyboard(isOn: !MagHopDevice.isPhone || split != nil, open: open, moveFocus: moveFocus))
        .focused(focus.keyboard, equals: row.destination)
        .onKeyPress(keys: [Self.functionTen], phases: .down) { press in
            guard press.modifiers.contains(.shift) else { return .ignored }
            open()
            return .handled
        }
        .activePeerSecondaryClick(open)
        .anchorPreference(key: ActivePeerAnchors.self, value: .bounds) { [row.destination: $0] }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.accessibilityLabel(now: now))
        .accessibilityHint("Show actions.")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { open() }
        .accessibilityActions {
            ForEach(row.state.actions) { action in
                Button(action.title) { run(action) }
            }
        }
        .accessibilityFocused(focus.voiceOver, equals: .row(row.destination))
    }

    /// The row's layout for the device and the text size.
    @ViewBuilder
    private var content: some View {
        if dynamicTypeSize.isAccessibilitySize {
            stacked
        } else if MagHopDevice.isPhone {
            compact
        } else {
            // A narrow window or a long name leaves no room for the columns.
            ViewThatFits(in: .horizontal) {
                wide
                compact
            }
        }
    }

    /// iPhone: the name over the state, the short address and the time.
    private var compact: some View {
        HStack(spacing: 10) {
            avatar(size: 37)
            VStack(alignment: .leading, spacing: 2) {
                name.lineLimit(2)
                detail
            }
            Spacer(minLength: 8)
            marker
            chevron
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 8)
        .frame(minHeight: 56)
    }

    /// The largest text sizes: the avatar and the state above the text, which wraps freely.
    private var stacked: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                avatar(size: 56)
                Spacer(minLength: 8)
                marker
            }
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    name
                    detail
                }
                Spacer(minLength: 8)
                chevron
            }
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// iPad and Mac: the state in words and the time in their own columns.
    private var wide: some View {
        HStack(spacing: 11) {
            avatar(size: settingsPane ? 30 : 34)
            VStack(alignment: .leading, spacing: 2) {
                name.lineLimit(1)
                if let address = row.shortAddress {
                    Text(verbatim: address)
                        .font(settingsPane ? .system(size: 12, design: .monospaced) : .system(.footnote, design: .monospaced))
                }
            }
            Spacer(minLength: 12)
            if let label = row.state.label {
                Label(label, systemImage: markerSymbol)
                    .labelStyle(.titleAndIcon)
                    .fixedSize()
            }
            Text(time)
                .monospacedDigit()
                .fixedSize()
                .frame(minWidth: settingsPane ? 80 : 90, alignment: .trailing)
            chevron
        }
        .font(settingsPane ? .system(size: 12) : .subheadline)
        .foregroundStyle(.secondary)
        .padding(.horizontal, settingsPane ? MagHopStyle.settingsRowInset : 15)
        .padding(.vertical, 7)
        .frame(minHeight: settingsPane ? 44 : 52)
    }

    /// The photo, or the initials.
    private func avatar(size: CGFloat) -> some View {
        PeerAvatar(peer: StoredPeer(destination: row.destination, displayName: row.name), size: size, tones: .candidates)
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

    /// "Blocked · 2ea9c0…4cc3 · 26 min ago", with only the parts that apply.
    private var detail: some View {
        Text([row.state == .blocked ? row.state.label : nil, row.shortAddress, time].compactMap { $0 }.joined(separator: " · "))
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
                    RoundedRectangle(cornerRadius: MagHopDevice.isPhone ? 17 : 10, style: .continuous)
                        .strokeBorder(MagHopThemedStyle.accent, lineWidth: MagHopDevice.isPhone ? 3 : 2.5)
                        .padding(1)
                }
            }
    }
}

/// The keyboard of a row on iPad and Mac: ↑ and ↓ move between people, Return and Space open
/// the choice.
private struct ActivePeerRowKeyboard: ViewModifier {
    let isOn: Bool
    let open: () -> Void
    let moveFocus: (Int) -> Void

    /// The row, focusable where a keyboard is expected.
    @ViewBuilder
    func body(content: Content) -> some View {
        if isOn {
            content
                .focusable()
                .focusEffectDisabled()
                .onKeyPress(keys: [.upArrow, .downArrow], phases: [.down, .repeat]) { press in
                    moveFocus(press.key == .upArrow ? -1 : 1)
                    return .handled
                }
                .onKeyPress(keys: [.return, .space], phases: .down) { _ in
                    open()
                    return .handled
                }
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
