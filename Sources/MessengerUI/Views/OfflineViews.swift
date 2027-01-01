// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import RNSKit
import SwiftUI

/// The recovery callout under the Chats header (`mvp-offline-recovery-*` boards): what failed in
/// the latest check for messages, with Try again. The check itself shows in the connection button
/// (`ChatsConnectionButton`), never here.
struct InboxSyncLineView: View {
    @Bindable var model: MessengerModel
    /// The failure.
    let line: InboxSyncLine
    /// Whether the status shows the next check already: Try again then waits for its result.
    let isChecking: Bool

    /// The callout.
    var body: some View {
        failureCallout(line, now: Date())
    }

    /// The amber callout of a failed check: the title, the explanation, the last successful
    /// time when there is one, and Try again ("Checking…" while the next check shows).
    private func failureCallout(_ line: InboxSyncLine, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 6) {
                Label {
                    Text(line.title(now: now) ?? "")
                } icon: {
                    Image(systemName: "exclamationmark.triangle")
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(MagHopTone.warningText)
                Text(model.chosenRelayInboxDetail(line, now: now) ?? line.detail(now: now) ?? "")
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            HStack(alignment: .center, spacing: 8) {
                if let last = line.lastUpdated {
                    Text("Last updated at \(last.formatted(date: .omitted, time: .shortened))")
                        .font(.footnote)
                        .magHopSupportingText()
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button {
                    Task { await model.retryInboxSync() }
                } label: {
                    Text(isChecking ? "Checking…" : "Try again")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(MagHopThemedStyle.accent)
                        .frame(minHeight: MagHopStyle.minimumTarget)
                        .padding(.horizontal, 4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isChecking)
                .accessibilityLabel("Try checking for messages again")
                if model.relayPreference.specificDestination != nil {
                    // With a chosen relay, its preference is one tap away.
                    NavigationLink(value: MainRoute.offlineDelivery) {
                        Text("Offline delivery")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(MagHopThemedStyle.accent)
                            .frame(minHeight: MagHopStyle.minimumTarget)
                            .padding(.horizontal, 4)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 2)
        .background(MagHopTone.warningFill, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
    }
}

/// Message info: for a received message (`mvp-offline-details-*`, second screen) the sender and
/// text, when it was sent and received on this device, its route and its signature; for one of
/// ours (`mvp-retry-window-*`, second screen) the original send time, the status, until when it
/// keeps trying and its last attempt, with Copy and Stop sending, or Try again and Delete
/// message (`mvp-failed-message-*`). Opened from the message menu, or by a tap on a late
/// message or its time.
struct MessageInfoView: View {
    @Bindable var model: MessengerModel
    /// The peer of the conversation.
    let destination: Data
    /// The message shown; nil shows the first late message of the conversation, else our latest (for
    /// screenshots opened by a launch argument).
    let messageID: UUID?

    /// Whether Delete this message? is open.
    @ViewState private var confirmsDeletion = false
    /// Send by radio?, asked by Try again.
    @ViewState private var radioQuestion: RadioFileRequest?
    @Environment(\.dismiss) private var dismiss

    /// The screen, refreshed every 30 seconds for "Today" and "Yesterday".
    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            content(now: context.date)
        }
        .background(MagHopSurface.background.ignoresSafeArea())
        .magHopNavigationTitle()
    }

    /// The message shown.
    private var message: StoredMessage? {
        let messages = model.messages(with: destination)
        if let messageID {
            return messages.first { $0.id == messageID }
        }
        // Screenshots of a conversation without late messages show a message that can no
        // longer be verified, or else our latest message.
        return messages.first { $0.isLate } ?? messages.first { SignatureNotice($0) == .unavailable }
            ?? messages.last { $0.direction == .outbound }
    }

    /// The screen at a given time.
    private func content(now: Date) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MagHopStyle.groupGap) {
                Text("Message info")
                    .magHopLargeTitle()
                    .accessibilityAddTraits(.isHeader)
                if let message, message.direction == .outbound {
                    outboundDetails(message, info: model.outboundMessageInfo(message, now: now))
                    if message.hasAttachments {
                        AttachmentInfoSection(model: model, message: message)
                    }
                } else if let message {
                    details(message, info: MessageInfo(message: message, now: now))
                    if message.hasAttachments {
                        AttachmentInfoSection(model: model, message: message)
                    }
                } else {
                    EmptyStateView(
                        systemImage: "text.bubble",
                        title: "Message not found",
                        message: "This message is no longer on this device."
                    )
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, MagHopStyle.screenInset)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
    }

    /// The excerpt and the two groups of rows.
    @ViewBuilder
    private func details(_ message: StoredMessage, info: MessageInfo) -> some View {
        let peer = model.peerWithAlias(destination)
        VStack(alignment: .leading, spacing: 4) {
            Text(Formatting.peerName(peer))
                .font(.body.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            let notice = SignatureNotice(message)
            if notice.isNeutral, let title = notice.title {
                Label(title, systemImage: signatureSymbol(message))
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            ProseWithAddresses(message.infoText)
                .foregroundStyle(.secondary)
                // An address is never cut.
                .lineLimit(AddressesInText.ranges(in: message.infoText).isEmpty ? 6 : nil)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MagHopSurface.group, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(MagHopThemedStyle.groupStroke, lineWidth: 1)
        }
        .accessibilityElement(children: .combine)

        VStack(alignment: .leading, spacing: 7) {
            SectionTitle(text: "Timing")
            RowGroup {
                CardRow(systemImage: "clock", title: "Sent", subtitle: info.sent ?? MessageInfo.unusableSentTime)
                Divider().padding(.leading, 56)
                CardRow(systemImage: "square.and.arrow.down", title: "Received on this device", subtitle: info.received ?? "Not recorded")
            }
        }

        VStack(alignment: .leading, spacing: 7) {
            SectionTitle(text: "Delivery")
            RowGroup {
                CardRow(systemImage: routeSymbol(info.route), title: "Route", subtitle: info.route)
                Divider().padding(.leading, 56)
                CardRow(
                    systemImage: signatureSymbol(message),
                    title: "Signature",
                    subtitle: info.signature,
                    tint: message.signature == .invalid ? MagHopTone.badText : nil
                )
            }
            if let hint = info.signatureHint {
                Text(hint)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
        }
    }

    /// The symbol of a Route row: a tray for offline delivery, connected nodes otherwise.
    private func routeSymbol(_ route: String) -> String {
        route == MessageInfo.routeText(.propagated) ? "tray" : "point.3.connected.trianglepath.dotted"
    }

    /// The excerpt, the timing and delivery rows, the retry hint, and the actions of one of our
    /// messages.
    @ViewBuilder
    private func outboundDetails(_ message: StoredMessage, info: OutboundMessageInfo) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("You")
                .font(.body.weight(.semibold))
            Text(message.text)
                .foregroundStyle(.secondary)
                .lineLimit(6)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MagHopSurface.group, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(MagHopThemedStyle.groupStroke, lineWidth: 1)
        }
        .accessibilityElement(children: .combine)

        let confirmation = info.confirmation
        VStack(alignment: .leading, spacing: 7) {
            SectionTitle(text: "Timing")
            RowGroup {
                CardRow(systemImage: "clock", title: "Original send time", subtitle: info.sent)
                if let stored = confirmation.storedOnRelay {
                    Divider().padding(.leading, 56)
                    CardRow(systemImage: "tray", title: "Stored on relay", subtitle: confirmation.relayName, value: stored)
                }
                if let delivered = confirmation.delivered {
                    Divider().padding(.leading, 56)
                    CardRow(systemImage: "checkmark.circle", title: "Delivered", subtitle: delivered)
                }
            }
        }

        VStack(alignment: .leading, spacing: 7) {
            SectionTitle(text: "Delivery")
            RowGroup {
                if confirmation.showsStatus {
                    CardRow(
                        systemImage: MessageRow.symbol(for: info.statusKind),
                        title: "Status",
                        subtitle: info.status,
                        tint: info.statusKind == .failed ? MagHopTone.badText : nil
                    )
                    Divider().padding(.leading, 56)
                }
                CardRow(systemImage: routeSymbol(info.route), title: "Route", subtitle: info.route)
                if let confirmedBy = confirmation.confirmedBy {
                    Divider().padding(.leading, 56)
                    CardRow(systemImage: "checkmark.circle", title: "Confirmed by", subtitle: confirmedBy)
                }
                if let request = confirmation.receiptRequest {
                    Divider().padding(.leading, 56)
                    CardRow(systemImage: "checkmark.circle", title: "Receipt request", subtitle: request)
                }
                if let until = info.tryingUntil {
                    Divider().padding(.leading, 56)
                    CardRow(systemImage: "clock", title: "Trying until", subtitle: until)
                }
                if let last = info.lastAttempt {
                    Divider().padding(.leading, 56)
                    CardRow(systemImage: "arrow.counterclockwise", title: "Last attempt", subtitle: last)
                }
                if let next = info.nextAttempt {
                    Divider().padding(.leading, 56)
                    CardRow(systemImage: "arrow.clockwise", title: info.nextAttemptTitle, subtitle: next)
                }
                if let ended = info.windowEnded {
                    Divider().padding(.leading, 56)
                    CardRow(systemImage: "clock", title: "Retry window ended", subtitle: ended)
                }
            }
            if let note = confirmation.note {
                Text(note)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
            if let hint = info.hint {
                Text(hint)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
        }

        let actions = MessageAction.actions(for: message).filter { $0 != .info }
        if !actions.isEmpty {
            RowGroup {
                ForEach(Array(actions.enumerated()), id: \.element) { index, action in
                    if index > 0 {
                        Divider().padding(.leading, 16)
                    }
                    Button(role: action.isDestructive ? .destructive : nil) {
                        perform(action, on: message)
                    } label: {
                        let tint = action.isDestructive ? AnyShapeStyle(MagHopTone.badText) : AnyShapeStyle(MagHopThemedStyle.accent)
                        HStack {
                            Text(action.title)
                                .foregroundStyle(tint)
                            Spacer(minLength: 8)
                            Image(systemName: action.systemImage)
                                .foregroundStyle(tint)
                                .accessibilityHidden(true)
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: MagHopStyle.minimumTarget + 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .onChange(of: message.isLocallyDeletable) { _, deletable in
                // A late confirmation (a proof or a delivery receipt) dismisses a pending delete.
                if !deletable {
                    confirmsDeletion = false
                }
            }
            .radioFileSheet($radioQuestion)
            .alert(LocalMessageDeletion.title, isPresented: $confirmsDeletion) {
                Button("Cancel", role: .cancel) {}
                Button(LocalMessageDeletion.confirm, role: .destructive) {
                    confirmDeletion(of: message)
                }
            } message: {
                Text(LocalMessageDeletion.message)
            }
        }
    }

    /// Delete for me: removes the message and returns to the conversation, which shows
    /// "Message deleted." and moves the focus. A message whose state changed meanwhile stays,
    /// with its current status on this screen.
    private func confirmDeletion(of message: StoredMessage) {
        Task {
            switch await model.deleteMessage(messageID: message.id) {
            case .deleted:
                dismiss()
            case .kept:
                break
            case .failed:
                AccessibilityNotification.Announcement(LocalMessageDeletion.failureAnnouncement).post()
            }
        }
    }

    /// Try again. A file that would go by our radio asks first; `byRadio` is the answer.
    private func retry(_ id: UUID, byRadio: Bool? = nil) {
        if byRadio == nil, let request = RadioFileRequest(
            about: { model.radioFileQuestion(retrying: id, isOpen: $0) }, answer: { retry(id, byRadio: $0) }
        ) {
            radioQuestion = request
            return
        }
        Task {
            await model.retry(messageID: id, byRadio: byRadio)
            AccessibilityNotification.Announcement("Trying again.").post()
        }
    }

    /// Runs an action of the rows at the bottom of Message info.
    private func perform(_ action: MessageAction, on message: StoredMessage) {
        switch action {
        case .copy:
            Clipboard.copy(message.text)
        case .stopSending:
            Task {
                await model.stopSending(messageID: message.id)
                AccessibilityNotification.Announcement("Sending stopped.").post()
            }
        case .tryAgain:
            retry(message.id)
        case .deleteMessage:
            if message.isLocallyDeletable {
                confirmsDeletion = true
            }
        case .showMessage, .hideMessage, .info:
            break
        }
    }

    /// The symbol of a message's signature: a clock while the check can still resolve, an info
    /// symbol once it never can.
    private func signatureSymbol(_ message: StoredMessage) -> String {
        switch SignatureNotice(message) {
        case .pending: return "clock"
        case .unavailable: return "info.circle"
        case .invalid: return "exclamationmark.triangle"
        case .none: return message.signature == .valid ? "checkmark.circle" : "questionmark.circle"
        }
    }
}
