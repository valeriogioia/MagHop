// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import RNSKit
import SwiftUI

/// Event details (`mvp-activity-detail` boards): category and severity, the summary, the exact
/// local date and time with its UTC offset, the hint with Learn more, the complete original
/// line with Copy, and links to the saved server, the contact, or the relay in Offline delivery
/// when they still resolve.
struct ActivityEventDetailView: View {
    let model: MessengerModel
    let eventID: UInt64
    /// Pushes a related screen on the main stack.
    let open: (MainRoute) -> Void

    private let log: ActivityLog
    private let contacts: ContactsModel
    /// Whether Learn more is expanded.
    @ViewState private var expanded: Bool
    /// Whether the line was just copied.
    @ViewState private var copied = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Creates the details of an event.
    init(model: MessengerModel, eventID: UInt64, expanded: Bool, open: @escaping (MainRoute) -> Void) {
        self.model = model
        self.eventID = eventID
        self.open = open
        log = ActivityLog.shared(for: model)
        contacts = ContactsModel.shared(for: model)
        _expanded = ViewState(initialValue: expanded)
    }

    /// The details, or a note when the event was cleared or expired.
    var body: some View {
        Group {
            if let event = log.event(eventID) {
                details(event, context: log.context(contacts: contacts))
            } else {
                EmptyStateView(
                    systemImage: "waveform.path.ecg",
                    title: "Event no longer available",
                    message: "It was removed from the activity log."
                )
            }
        }
        .background(MagHopSurface.background.ignoresSafeArea())
        .magHopInlineTitle("Event details")
    }

    /// The details of a retained event.
    private func details(_ event: ActivityEvent, context: ActivityContext) -> some View {
        let related = ActivityRelatedItem.items(for: event, model: model, contacts: contacts, context: context)
        let stamped = ActivityPresentation.stampedLine(event.line, at: event.date)
        return ScrollView {
            VStack(alignment: .leading, spacing: MagHopStyle.groupGap) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        ActivityMark(event: event, size: 30)
                        ActivityStyle.meta(of: event, showsInfo: true)
                            .font(.subheadline)
                    }
                    .accessibilityElement(children: .combine)
                    Text(ActivityStyle.summary(ActivityPresentation.summary(of: event, context: context), font: .title.bold()))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Text(ActivityPresentation.exactTime(of: event.date))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let hint = event.hint {
                    hintBox(hint, event: event, context: context)
                }

                VStack(alignment: .leading, spacing: 7) {
                    SectionTitle(text: "Original event")
                    RowGroup {
                        Text(stamped)
                            .font(.callout.monospaced())
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .environment(\.layoutDirection, .leftToRight)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 14)
                        Divider()
                        Button {
                            copy(stamped)
                        } label: {
                            Label(copied ? "Copied to clipboard" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(copied ? AnyShapeStyle(MagHopStyle.connected) : AnyShapeStyle(MagHopThemedStyle.accent))
                                .frame(maxWidth: .infinity, minHeight: MagHopStyle.minimumTarget, alignment: .leading)
                                .padding(.horizontal, 16)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Copy original event")
                        .accessibilityValue(copied ? "Copied" : "")
                    }
                }

                ForEach(related) { item in
                    VStack(alignment: .leading, spacing: 7) {
                        SectionTitle(text: sectionTitle(item.kind))
                        RowGroup {
                            Button {
                                open(item.route)
                            } label: {
                                relatedRow(item)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
    }

    /// "Direct chats still work. Learn more", expanding to the explanation.
    private func hintBox(_ hint: ActivityHint, event: ActivityEvent, context: ActivityContext) -> some View {
        let servers = model.settings.servers.servers
        let explanation = ActivityPresentation.explanation(
            hint,
            serverName: context.server(event)?.name ?? event.server,
            count: event.count,
            retryAt: log.retryEvidence(for: event),
            otherServers: servers.count > 1
        )
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(ActivityPresentation.hintLine(hint))
                    .foregroundStyle(.primary)
                Button(expanded ? "Show less" : "Learn more") {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                        expanded.toggle()
                    }
                }
                .buttonStyle(.plain)
                .font(.body.weight(.semibold))
                .foregroundStyle(MagHopThemedStyle.accent)
                .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            }
            if expanded {
                Text(explanation)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.body)
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MagHopThemedStyle.infoFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    /// The heading above a related item.
    private func sectionTitle(_ kind: ActivityRelatedItem.Kind) -> String {
        switch kind {
        case .server: "Server"
        case .contact: "Contact"
        case .relay: "Relay"
        }
    }

    /// A related server, contact or relay, opening its screen.
    @ViewBuilder
    private func relatedRow(_ item: ActivityRelatedItem) -> some View {
        switch item.kind {
        case .contact:
            HStack(spacing: 12) {
                if let peer = item.peer {
                    PeerAvatar(peer: peer, size: 40)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(item.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(minHeight: 62)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        case .server:
            CardRow(systemImage: "globe", title: item.title, subtitle: item.subtitle, showsChevron: true)
        case .relay:
            CardRow(systemImage: "tray", title: item.title, subtitle: item.subtitle, showsChevron: true)
        }
    }

    /// Copies the timestamped line and confirms only after the write.
    private func copy(_ line: String) {
        guard Clipboard.copy(line) else {
            AccessibilityNotification.Announcement("The event could not be copied.").post()
            return
        }
        copied = true
        AccessibilityNotification.Announcement("Event copied to clipboard.").post()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            copied = false
        }
    }
}
