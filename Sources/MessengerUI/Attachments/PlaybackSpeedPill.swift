// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// The speed control of voice notes (RM-087) and inline audio files: 1× → 1.5× → 2× → 1×,
/// the saved speed of the shared player. A 44 pt target; VoiceOver reads "Playback speed,
/// 1.5 times", double-tap cycles and swiping up or down moves one step.
struct PlaybackSpeedPill: View {
    /// Whether it is in our bubble.
    let isOutgoing: Bool

    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The shared player.
    private var player: VoiceNotePlayer { .shared }

    /// The pill, filled with the glyph color while a faster speed is on.
    var body: some View {
        let colors = ConversationColors(theme: theme, scheme: colorScheme)
        let foreground = isOutgoing ? colors.outgoingText : colors.accent
        let controlFill = isOutgoing ? colors.outgoingTile(glassOpacity: 0.2) : colors.accentTile
        let current = player.preferences.speed
        let active = current != .normal
        Button {
            let next = current.next
            player.setSpeed(next)
            AccessibilityNotification.Announcement(next.spokenValue).post()
        } label: {
            Text(current.label)
                .font(dynamicTypeSize.isAccessibilitySize ? .title3.weight(.bold) : .subheadline.weight(.bold))
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(active ? (isOutgoing ? colors.outgoingFill : colors.incomingFill) : foreground)
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .frame(minWidth: 40)
                .background(active ? foreground : controlFill, in: Capsule())
                .frame(minWidth: MagHopStyle.minimumTarget, minHeight: MagHopStyle.minimumTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Playback speed")
        .accessibilityValue(current.spokenValue)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: player.setSpeed(player.preferences.speed.stepped(up: true))
            case .decrement: player.setSpeed(player.preferences.speed.stepped(up: false))
            @unknown default: break
            }
        }
    }
}
