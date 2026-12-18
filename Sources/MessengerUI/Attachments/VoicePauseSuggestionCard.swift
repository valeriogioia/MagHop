// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// "Skip the pause at the start?" (RM-086, `mvp-voice-pause-*`): offered once above the
/// composer after the third voice note sent with a long opening silence. It stays outside the
/// transcript and leaves the draft and the keyboard usable. Appearing marks it shown for good;
/// **Turn On** applies from the next take, **Not Now** dismisses it permanently.
struct VoicePauseSuggestionCard: View {
    /// The device's voice note preferences.
    @State private var preferences = VoiceNotePreferences.shared
    /// Whether the card is on screen in this conversation.
    @State private var presented = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The card's heading.
    static let title = "Skip the pause at the start?"
    /// The card's explanation.
    static let message = "MagHop can trim opening silence when you send a voice note and skip it when you listen. All other pauses stay."

    /// The card while presented; nothing otherwise.
    var body: some View {
        Group {
            if presented {
                if dynamicTypeSize.isAccessibilitySize {
                    ScrollView { card }
                        .scrollBounceBehavior(.basedOnSize)
                        .frame(maxHeight: 340)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    card
                }
            }
        }
        .onChange(of: preferences.offersSuggestion, initial: true) { _, offers in
            guard offers else { return }
            preferences.markSuggestionShown()
            withAnimation(reduceMotion ? nil : .default) { presented = true }
            AccessibilityNotification.Announcement("Voice note suggestion available").post()
        }
    }

    /// The heading, explanation and actions, stacked at large sizes.
    private var card: some View {
        let large = dynamicTypeSize.isAccessibilitySize
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "mic")
                    .foregroundStyle(MagHopThemedStyle.accent)
                    .accessibilityHidden(true)
                Text(Self.title)
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
            Text(Self.message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            let layout = large ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 12))
            layout {
                Button {
                    preferences.acceptSuggestion()
                    dismiss()
                } label: {
                    Text("Turn On")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(MagHopThemedStyle.actionText)
                        .padding(.horizontal, 24)
                        .frame(maxWidth: large ? .infinity : nil, minHeight: MagHopStyle.minimumTarget)
                        .background(MagHopThemedStyle.action, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Trims opening pauses from your next voice note")
                Button {
                    preferences.declineSuggestion()
                    dismiss()
                } label: {
                    Text("Not Now")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(MagHopThemedStyle.accent)
                        .frame(maxWidth: .infinity, minHeight: MagHopStyle.minimumTarget)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .background(MagHopSurface.group, in: RoundedRectangle(cornerRadius: MagHopStyle.groupRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: MagHopStyle.groupRadius, style: .continuous)
                .strokeBorder(ConversationStyle.hairline, lineWidth: 1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .accessibilityElement(children: .contain)
    }

    /// Hides the card; it never returns.
    private func dismiss() {
        withAnimation(reduceMotion ? nil : .default) { presented = false }
    }
}
