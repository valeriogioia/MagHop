// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// A peer avatar with the green open-link badge (`mvp-contact-links-*` boards).
///
/// The badge sits in the bottom trailing corner of the avatar's square bounds with zero inset,
/// mirrored in right-to-left layouts. Its opaque ring is cut out of the avatar, so it always
/// matches the surface right behind it: the screen, a pressed row, or a selected row. It fades
/// in over 120 ms when a link opens, disappears at once when it closes, and changes instantly
/// with Reduce Motion. A view that appears with the link open paints the badge at once. The
/// badge is decorative: the screens say "Connected" in text and to VoiceOver.
struct LinkedPeerAvatar: View {
    /// The badge green: #087847 in Light, #48DB96 in Dark.
    static let badgeColor = MagHopSurface.adaptive(light: 0x087847, dark: 0x48DB96)

    /// The peer shown.
    let peer: StoredPeer
    /// The avatar diameter: 38 (conversation title), 44 (Chats row), 74 (contact details) or 82
    /// (the iPad contact pane).
    let size: CGFloat
    /// Whether an established direct link to the peer is open.
    let isLinkOpen: Bool
    /// The Pop tones of a list; nil keeps the original tones (see `PeerAvatar`).
    var tones: MagHopAvatarTones? = nil
    /// The scheme of the tones; nil for the one around the avatar.
    var tonesScheme: ColorScheme? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    /// The avatar with the cut-out ring and the green fill.
    var body: some View {
        let badge = Self.badge(forAvatar: size)
        let shown = isLinkOpen ? 1.0 : 0.0
        PeerAvatar(peer: peer, size: size, tones: tones)
            .environment(\.colorScheme, tonesScheme ?? colorScheme)
            .mask {
                Rectangle()
                    .overlay(alignment: .bottomTrailing) {
                        Circle()
                            .frame(width: badge.diameter, height: badge.diameter)
                            .opacity(shown)
                            .blendMode(.destinationOut)
                    }
                    .compositingGroup()
            }
            .overlay(alignment: .bottomTrailing) {
                Circle()
                    .fill(Self.badgeColor)
                    .frame(width: badge.diameter - 2 * badge.ring, height: badge.diameter - 2 * badge.ring)
                    .padding(badge.ring)
                    .opacity(shown)
            }
            .frame(width: size, height: size)
            .animation(isLinkOpen && !reduceMotion ? .easeOut(duration: 0.12) : nil, value: isLinkOpen)
            .accessibilityHidden(true)
    }

    /// The badge's outer diameter and opaque ring for an avatar size: 12 and 2 pt for the 38 pt
    /// title avatar, 13 and 2 pt for the 44 pt row avatar, 18 and 3 pt for the 74 pt details
    /// avatar, 19 and 2 pt for the 82 pt iPad pane avatar (23 % of it, as on the iPad boards);
    /// other sizes scale from the row avatar.
    static func badge(forAvatar size: CGFloat) -> (diameter: CGFloat, ring: CGFloat) {
        switch size {
        case 38: return (12, 2)
        case 44: return (13, 2)
        case 74: return (18, 3)
        case 82: return (19, 2)
        default: return ((size * 13 / 44).rounded(), size >= 60 ? 3 : 2)
        }
    }
}

/// The status under a contact's name: "Connected" while a direct link is open, otherwise the
/// last-heard tier. It refreshes by itself at the next tier boundary (no periodic timer) and
/// whenever the model reconciles reachability on foreground.
///
/// On contact details with a personal status (`ps-bio` + `rh-status` in the reference), the line
/// starts with the source: a lock and "Shared privately" or a globe and "Public", a separator,
/// then the activity. At accessibility sizes the activity moves onto its own line.
struct ContactStatusText: View {
    /// The app model.
    let model: MessengerModel
    /// The contact.
    let destination: Data
    /// The font of the text.
    var font: Font = .caption
    /// Most lines; nil lets the text wrap freely.
    var lineLimit: Int?
    /// The personal status whose source leads the line; nil shows the activity alone.
    var source: PeerPersonalStatus?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The tier text, re-evaluated at the next boundary.
    var body: some View {
        // Read so that a foreground reconciliation re-evaluates the tier.
        _ = model.reachabilityRefreshedAt
        let lastHeard = model.lastHeard(destination)
        let isOpen = model.isDirectLinkOpen(destination)
        let boundary = isOpen ? nil : ContactActivity.nextBoundary(lastHeard: lastHeard, now: Date())
        return TimelineView(.explicit(boundary.map { [$0] } ?? [])) { _ in
            // The closure runs again at the boundary; the clock is read then.
            let now = Date()
            let activity = ContactActivity(isLinkOpen: isOpen, lastHeard: lastHeard, now: now)
            Group {
                if let source {
                    sourceLine(source, activity: activity.text(now: now))
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(ContactStatusLine(status: source, activity: activity, now: now).accessibilityLabel)
                } else {
                    Text(activity.text(now: now))
                }
            }
            .font(font)
            .foregroundStyle(.secondary)
            .lineLimit(lineLimit)
            .fixedSize(horizontal: false, vertical: lineLimit == nil)
        }
    }

    /// The source symbol and label, then the activity: on one line when it fits, else on two
    /// lines without the separator (`design/shared/ContactStatusHeader.swift`), always at
    /// accessibility sizes.
    @ViewBuilder
    private func sourceLine(_ status: PeerPersonalStatus, activity: String) -> some View {
        let symbol = Image(systemName: status.sourceSymbol)
        let stacked = VStack(spacing: 2) {
            Text("\(symbol) \(status.sourceLabel)")
            Text(activity)
        }
        if dynamicTypeSize.isAccessibilitySize {
            stacked
        } else {
            ViewThatFits(in: .horizontal) {
                Text("\(symbol) \(status.secondaryLine(activity: activity))")
                    .fixedSize(horizontal: true, vertical: false)
                stacked
            }
        }
    }
}
