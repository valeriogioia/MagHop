// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

// Chats sync on iPhone and iPad (design/README.md and design/ipad/README.md): the check for
// messages shows in the connection button under the Chats title and in the iPad's refresh button,
// never in a row of its own, so the chats keep their place. `MobileChatsSyncStatus` decides every
// text and phase; these views draw it. Each reads the status by itself, so a new count does not
// draw the chats again.

/// Draws `content` with the current sync status, again at each time the status changes by
/// itself (the 400 ms of an automatic check, the end of a result, the next check).
private struct ChatsSyncReader<Content: View>: View {
    let model: MessengerModel
    @ViewBuilder let content: (MobileChatsSyncStatus) -> Content

    @ViewState private var tick = 0

    /// The content, with a task that waits for the next change of the status.
    var body: some View {
        // Reading the tick makes a passed deadline draw the status again.
        let status = model.mobileChatsSyncStatus(now: tick >= 0 ? Date() : .distantPast)
        content(status)
            .task(id: status.nextChange) {
                guard let next = status.nextChange else { return }
                try? await Task.sleep(for: .seconds(max(0, next.timeIntervalSinceNow) + 0.01))
                guard !Task.isCancelled else { return }
                tick += 1
            }
    }
}

/// The connection and sync status under Chats: a 7 pt dot and one line of text (13 pt on iPhone,
/// 14 pt on iPad; 9 pt and 16 pt on iPhone Duo), as tall in every phase, in a 44 pt target. A tap
/// opens Connection; a long press offers Announce now (`mvp-manual-announce-*`), which runs only once chosen, and
/// VoiceOver gets it as a custom action while connected. When the complete status does not fit,
/// the line leaves out "Connected"; VoiceOver always reads it all, on focus only. The 17 pt ring of
/// the message now arriving follows the count, where the refresh button of the split window, which
/// shows it on iPad, is missing.
struct ChatsConnectionButton: View {
    let model: MessengerModel
    let openConnection: () -> Void
    /// Checks for messages, for the Refresh messages action of VoiceOver.
    let refresh: () async -> Void

    /// The width of the button, which limits the text at accessibility sizes.
    @ViewState private var width: CGFloat = 0
    @ScaledMetric(relativeTo: .subheadline) private var phoneSize: CGFloat = 13
    @ScaledMetric(relativeTo: .subheadline) private var padSize: CGFloat = 14
    @ScaledMetric(relativeTo: .subheadline) private var duoSize: CGFloat = 16
    @Environment(\.isDuo) private var isDuo
    @Environment(\.isDuoCover) private var isDuoCover
    @Environment(\.magHopTheme) private var theme
    @Environment(\.windowLayout) private var windowLayout
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The button.
    var body: some View {
        ChatsSyncReader(model: model) { status in
            Button(action: openConnection) {
                HStack(spacing: isDuo ? 7 : 6) {
                    Circle()
                        .fill(MagHopTone(ofChats: model).color)
                        .frame(width: isDuo ? 9 : 7, height: isDuo ? 9 : 7)
                    // The refresh button of the inner display of iPhone Duo shows the ring.
                    let progress = (isDuo && !isDuoCover) || windowLayout?.isSplit == true ? nil : status.progress
                    ViewThatFits(in: .horizontal) {
                        line(status.label, progress: progress)
                        line(status.shortLabel, progress: progress)
                            .minimumScaleFactor(0.7)
                    }
                    .font(.system(size: textSize, weight: theme == .pop || windowLayout != nil ? .semibold : .medium))
                    .monospacedDigit()
                    .lineLimit(1)
                    .foregroundStyle(.primary)
                    .contentTransition(.opacity)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: status.fadeKey)
                }
                .frame(maxWidth: .infinity, minHeight: MagHopStyle.minimumTarget, alignment: .leading)
                .contentShape(Rectangle())
                .accessibilityElement(children: .ignore)
            }
            .buttonStyle(.plain)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .contextMenu {
                AnnounceNowButton(model: model)
            }
            .accessibilityLabel(status.spokenLabel)
            .accessibilityHint("Opens Connection")
            .accessibilityAddTraits(.isButton)
            .accessibilityActions {
                if model.canAnnounce {
                    Button("Announce now") {
                        Task { await model.announceNow() }
                    }
                }
                if model.canRefreshInbox {
                    Button("Refresh messages") {
                        Task { await refresh() }
                    }
                }
            }
        }
    }

    /// The text of the status, and after it the ring while the progress is known. The cover
    /// display of iPhone Duo keeps the place of the ring also without it (design/duo/README.md,
    /// Inbox activity), so the text never changes its room when a transfer starts.
    private func line(_ text: String, progress: Double?) -> some View {
        HStack(spacing: isDuoCover ? 7 : 5) {
            Text(text)
            if let progress {
                ChatsSyncRing(progress: progress, diameter: 17)
            } else if isDuoCover {
                Color.clear
                    .frame(width: 17, height: 17)
            }
        }
    }

    /// The text size, the same in every phase: it follows the text size of the system, up to what
    /// leaves the short status on one line at accessibility sizes.
    private var textSize: CGFloat {
        let size = isDuo ? duoSize : windowLayout == nil ? phoneSize : padSize
        guard dynamicTypeSize.isAccessibilitySize, width > 0 else { return size }
        return min(size, width * 0.075)
    }

}

extension MagHopTone {
    /// The dot color of the status in Chats: green, amber, or gray, and the accent while our radio is being
    /// connected, as in Connection (the word always carries the meaning).
    @MainActor
    init(ofChats model: MessengerModel) {
        switch model.overallSummary {
        case .connected: self = .good
        case .connecting: self = .progress
        case .reconnecting: self = model.isReconnectingToRadio ? .progress : .warning
        case .disconnected, .listenOnly: self = .neutral
        }
    }
}

/// Refresh beside the filters in the split window of the iPad, the same check as pulling the
/// chats down (Command-R): the refresh icon, or a 19 pt ring in the same 44 pt target while the
/// progress of an arriving message is known. Left out while relays are off.
struct ChatsRefreshButton: View {
    let model: MessengerModel
    /// Asks for a check, or joins the running one.
    let refresh: () async -> Void

    /// The icon or the ring, in one target.
    var body: some View {
        ChatsSyncReader(model: model) { status in
            if status.usesRelays {
                Button {
                    Task { await refresh() }
                } label: {
                    ZStack {
                        if let progress = status.progress {
                            ChatsSyncRing(progress: progress, diameter: 19)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 17, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: MagHopStyle.minimumTarget, height: MagHopStyle.minimumTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!status.canCheck)
                .accessibilityLabel("Refresh messages")
                .keyboardShortcut("r", modifiers: .command)
            }
        }
    }
}

/// How much of the message now arriving is here, clockwise from the top; with Reduce Motion it
/// takes each value at once, and a new transfer always starts empty. The connection button says the
/// percent to VoiceOver.
private struct ChatsSyncRing: View {
    /// The filled share, 0 to 1.
    let progress: Double
    /// The outer diameter, with the 2 pt track.
    let diameter: CGFloat

    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The track and the filled part.
    var body: some View {
        let accent = theme.palette(for: scheme).accent
        ZStack {
            Circle()
                .stroke(accent.opacity(0.18), lineWidth: 2)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(reduceMotion || progress == 0 ? nil : .linear(duration: 0.25), value: progress)
        }
        .padding(1)
        .frame(width: diameter, height: diameter)
        .accessibilityHidden(true)
    }
}

/// The failure of the latest check with Try again, under the connection button while there is one
/// to recover from. It keeps its place while the next check runs.
struct ChatsRecovery: View {
    let model: MessengerModel

    /// The callout, or nothing.
    var body: some View {
        ChatsSyncReader(model: model) { status in
            if status.recovery.isProblem {
                InboxSyncLineView(model: model, line: status.recovery, isChecking: status.showsCheck)
            }
        }
    }
}

/// What a check found ("12 new messages in 3 chats", "Up to date"), for a moment in a capsule
/// over the end of the list. It takes no room and no touches, and VoiceOver hears the model's
/// announcement instead.
struct ChatsSyncResultNotice: View {
    let model: MessengerModel

    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The capsule, or nothing.
    var body: some View {
        ChatsSyncReader(model: model) { status in
            let palette = theme.palette(for: scheme)
            ZStack {
                if let result = status.result {
                    HStack(spacing: 7) {
                        Image(systemName: "checkmark.circle")
                        Text(result)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.canvas)
                    .padding(.horizontal, 17)
                    .padding(.vertical, 11)
                    .background(palette.ink, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                    .shadow(color: .black.opacity(0.13), radius: 7, y: 3)
                    .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: status.result)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
