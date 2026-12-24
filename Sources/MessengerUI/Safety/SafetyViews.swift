// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import RNSKit
import SwiftUI

/// The inline banner above the first message of an unsaved sender (`blStranger`): Unknown
/// sender, with Add contact, Block and Report. In a chat without messages, opened with somebody
/// who is not a contact, only Add contact.
struct FirstContactBanner: View {
    let name: String
    let addContact: () -> Void
    /// Blocks the sender; nil before the first message, like `report`.
    var block: (() -> Void)?
    /// Reports the sender.
    var report: (() -> Void)?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The card.
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                if block != nil {
                    Text("Unknown sender")
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                }
                Text("This person isn’t in your contacts.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(spacing: 22))
            layout {
                action("Add contact", label: "Add \(name) to contacts", tint: AnyShapeStyle(MagHopThemedStyle.accent), perform: addContact)
                if let block {
                    action("Block", label: "Block \(name)", tint: AnyShapeStyle(MagHopTone.badText), perform: block)
                }
                if let report {
                    action("Report", label: "Report \(name)", tint: AnyShapeStyle(MagHopThemedStyle.accent), perform: report)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .reportCard()
        .accessibilityElement(children: .contain)
    }

    /// One text action, at least 44 points tall.
    private func action(_ title: String, label: String, tint: AnyShapeStyle, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Text(title)
                .font(.headline)
                .foregroundStyle(tint)
                .frame(minHeight: MagHopStyle.minimumTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// The footer that replaces the composer of a blocked conversation (`blBlocked`): You blocked
/// this contact, Unblock to send messages, and Unblock.
struct BlockedFooter: View {
    let name: String
    let unblock: () -> Void

    /// The footer.
    var body: some View {
        VStack(spacing: 6) {
            Label("You blocked this contact", systemImage: "nosign")
                .font(.headline)
                .multilineTextAlignment(.center)
            Text("Unblock to send messages.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button(action: unblock) {
                Text("Unblock")
                    .font(.headline)
                    .foregroundStyle(MagHopThemedStyle.accent)
                    .padding(.horizontal, 22)
                    .frame(minHeight: MagHopStyle.minimumTarget)
                    .background(MagHopThemedStyle.infoFill, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Unblock \(name)")
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 8)
        .background(MagHopSurface.group.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) {
            Divider()
        }
    }
}

/// Mute notifications in a menu: a submenu of durations while unmuted, Unmute notifications
/// while muted. No board: built from the same design system as the safety actions.
struct MuteMenu: View {
    let model: MessengerModel
    let destination: Data
    let name: String

    /// The menu items.
    var body: some View {
        if model.isMuted(destination) {
            Button {
                setMuted(false, duration: .always)
            } label: {
                Label("Unmute notifications", systemImage: "bell")
            }
        } else {
            Menu {
                ForEach(MuteDuration.allCases, id: \.self) { duration in
                    Button(duration.title) {
                        setMuted(true, duration: duration)
                    }
                }
            } label: {
                Label("Mute notifications", systemImage: "bell.slash")
            }
        }
    }

    /// Changes the mute and announces the result once.
    private func setMuted(_ muted: Bool, duration: MuteDuration) {
        MuteActions.setMuted(muted, for: destination, name: name, duration: duration, model: model)
    }
}

/// Muting shared by the menus, the swipe actions and VoiceOver.
@MainActor
enum MuteActions {
    /// Mutes or unmutes and announces the result.
    static func setMuted(_ muted: Bool, for destination: Data, name: String, duration: MuteDuration = .always, model: MessengerModel) {
        guard model.setMuted(muted, for: destination, duration: duration) else {
            AccessibilityNotification.Announcement("Couldn’t change notifications for \(name).").post()
            return
        }
        AccessibilityNotification.Announcement(muted ? "\(name) muted." : "\(name) unmuted.").post()
    }

    /// The muted state for a subtitle: "Muted", "Muted until 18:30" or nil.
    static func mutedText(_ model: MessengerModel, destination: Data) -> String? {
        guard let end = model.muteEnd(of: destination) else { return nil }
        if end == .distantFuture { return "Muted" }
        let sameDay = Calendar.current.isDate(end, inSameDayAs: Date())
        return "Muted until \(end.formatted(date: sameDay ? .omitted : .abbreviated, time: .shortened))"
    }
}
