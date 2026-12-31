// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import MessengerCore
import SwiftUI

// Chats sync on Mac (design/macos/README.md): the check for messages shows in the connection
// status under the Chats title and in the refresh control, never in a row of its own, so the
// chats keep their place. `ChatsSyncStatus` decides every text and phase; these views draw it.

/// Draws `content` with the current sync status, again at each time the status changes by
/// itself (the 400 ms of an automatic check, the end of a result, the next check).
private struct MacSyncStatusReader<Content: View>: View {
    let model: MessengerModel
    @ViewBuilder let content: (ChatsSyncStatus) -> Content

    @ViewState private var tick = 0

    /// The content, with a task that waits for the next change of the status.
    var body: some View {
        // Reading the tick makes a passed deadline draw the status again.
        let status = model.chatsSyncStatus(now: tick >= 0 ? Date() : .distantPast)
        content(status)
            .task(id: status.nextChange) {
                guard let next = status.nextChange else { return }
                try? await Task.sleep(for: .seconds(max(0, next.timeIntervalSinceNow) + 0.01))
                guard !Task.isCancelled else { return }
                tick += 1
            }
    }
}

/// The transport and sync label under Chats (`MacChatsStatus` of the Mac kit): a 7 pt dot and
/// one line of 12 pt text, as tall in every phase. A click opens Connection; the secondary click
/// offers Announce now. VoiceOver reads the full label with the progress of the current transfer
/// when it is focused, and announces no change of it.
struct MacChatsStatus: View {
    let model: MessengerModel
    /// Whether the sidebar is narrower than its ideal width: the text is set slightly tighter.
    let isCompact: Bool
    let openConnection: () -> Void

    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme

    /// The button.
    var body: some View {
        MacSyncStatusReader(model: model) { status in
            Button(action: openConnection) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(Self.tone(of: model.overallSummary).color)
                        .frame(width: 7, height: 7)
                    Text(status.label)
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                        .tracking(isCompact ? -0.12 : 0)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .foregroundStyle(theme.palette(for: scheme).ink)
                }
                .frame(minHeight: 20)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(status.label)
            .contextMenu {
                AnnounceNowButton(model: model)
            }
            .accessibilityLabel(status.spokenLabel)
            .accessibilityHint("Opens Connection")
        }
    }

    /// The dot color of a status: green, amber, or gray (the word carries the meaning).
    private static func tone(of summary: ConnectionSummary) -> MagHopTone {
        switch summary {
        case .connected: .good
        case .reconnecting: .warning
        case .disconnected, .listenOnly: .neutral
        }
    }
}

/// Check for messages beside the filters: the refresh icon, or a 16 pt ring in the same 28 pt
/// target while the progress of an arriving message is known. After a failed check the icon is
/// amber and a click opens the reason with Try again; ⌘R always checks. Left out while relays are
/// off.
struct MacCheckForMessagesButton: View {
    let model: MessengerModel
    /// Asks for a check, or joins the running one: the same command as ⌘R.
    let check: () -> Void

    @ViewState private var showsProblem = false
    /// The failure in the open popover: it stays readable while an automatic check runs.
    @ViewState private var shownProblem: InboxSyncLine?
    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The control with its popover.
    var body: some View {
        MacSyncStatusReader(model: model) { status in
            if status.phase != .off {
                button(status)
                    .popover(isPresented: $showsProblem, arrowEdge: .bottom) {
                        if let problem = status.problem ?? shownProblem {
                            MacInboxProblemView(model: model, problem: problem, isChecking: status.isActive) {
                                showsProblem = false
                                check()
                            }
                        }
                    }
                    .onChange(of: status) { _, status in
                        update(for: status)
                    }
            }
        }
    }

    /// The icon or the ring, in one target.
    private func button(_ status: ChatsSyncStatus) -> some View {
        Button {
            if let problem = status.problem {
                shownProblem = problem
                showsProblem = true
            } else {
                check()
            }
        } label: {
            ZStack {
                if let progress = status.progress {
                    ring(progress)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(status.problem == nil ? theme.palette(for: scheme).muted : MagHopTone.warningText)
                }
            }
            .frame(width: 28, height: 28)
            .contentShape(Rectangle())
            .accessibilityHidden(true)
        }
        .buttonStyle(.plain)
        .disabled(!status.canCheck)
        .help(status.problem?.title(now: Date()) ?? "Check for messages · ⌘R")
        .accessibilityLabel("Check for messages")
        .accessibilityValue(status.problem?.title(now: Date()) ?? "")
        .accessibilityHint(status.problem == nil ? "" : "Shows the reason and Try again")
    }

    /// The 16 pt ring filled to `progress`; with Reduce Motion it takes each value at once.
    private func ring(_ progress: Double) -> some View {
        let accent = theme.palette(for: scheme).accent
        return ZStack {
            Circle()
                .stroke(accent.opacity(0.18), lineWidth: 2)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(reduceMotion || progress == 0 ? nil : .linear(duration: 0.25), value: progress)
        }
        .frame(width: 14, height: 14)
    }

    /// Follows the check while the popover is open: a new failure replaces the text, and the
    /// popover closes once a check completed or the connection is lost.
    private func update(for status: ChatsSyncStatus) {
        guard showsProblem else { return }
        if let problem = status.problem {
            shownProblem = problem
        } else if !status.isActive {
            showsProblem = false
        }
    }
}

/// The failed check in the popover of the refresh control: what happened, the next check when
/// known, the latest success, and Try again.
private struct MacInboxProblemView: View {
    let model: MessengerModel
    let problem: InboxSyncLine
    /// Whether a check runs already: Try again then waits for its result.
    let isChecking: Bool
    let tryAgain: () -> Void

    /// The text and the button.
    var body: some View {
        let now = Date()
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                Label(problem.title(now: now) ?? "", systemImage: "exclamationmark.triangle")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(MagHopTone.warningText)
                Text(model.chosenRelayInboxDetail(problem, now: now) ?? problem.detail(now: now) ?? "")
                    .font(.system(size: 12))
                    .fixedSize(horizontal: false, vertical: true)
                if let last = problem.lastUpdated {
                    Text("Last updated at \(last.formatted(date: .omitted, time: .shortened))")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            HStack {
                Spacer(minLength: 0)
                Button(isChecking ? "Checking…" : "Try again", action: tryAgain)
                    .buttonStyle(.macPanel(.main))
                    .disabled(isChecking)
                    .accessibilityLabel("Try checking for messages again")
            }
        }
        .padding(16)
        .frame(width: 280, alignment: .leading)
    }
}

/// The outcome of a check the user asked for, for a moment in a capsule over the end of the
/// list (`#toast` in design/macos/desktop.css). It takes no room and no clicks, and VoiceOver
/// hears the model's announcement instead.
struct MacSyncResultNotice: View {
    let model: MessengerModel

    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The capsule, or nothing.
    var body: some View {
        MacSyncStatusReader(model: model) { status in
            let palette = theme.palette(for: scheme)
            ZStack {
                if let result = status.result {
                    Text(result)
                        .font(.system(size: 13))
                        .lineLimit(1)
                        .foregroundStyle(palette.canvas)
                        .padding(.horizontal, 17)
                        .padding(.vertical, 9)
                        .background(palette.ink, in: Capsule())
                        .fixedSize()
                        .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: status.result)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
#endif
