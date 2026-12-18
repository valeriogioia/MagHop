// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import RNSKit
import SwiftUI

/// The announces heard through the connected node.
struct AnnounceListView: View {
    /// The monitor that owns the connection.
    let monitor: NodeMonitor

    /// The status, the counters, and the list of destinations, most recently heard first.
    var body: some View {
        List {
            Section {
                summary
                    .plainListRow()
            }

            Section {
                if monitor.entries.isEmpty {
                    emptyState
                        .plainListRow()
                } else {
                    ForEach(monitor.entries) { entry in
                        NavigationLink(value: AnnounceRoute(destinationHash: entry.id)) {
                            AnnounceRow(entry: entry)
                        }
                    }
                }
            }
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        #endif
        .navigationTitle(monitor.settings.displayName)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Disconnect") {
                    monitor.disconnect()
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            footer
        }
    }

    /// The status pill, the two counters, and a note about packets that could not be read.
    private var summary: some View {
        VStack(alignment: .leading, spacing: 16) {
            StatusPill(text: "Connected", tone: .success)
            HStack(spacing: 12) {
                StatTile(label: "Packets", value: monitor.counts.total)
                StatTile(label: "Announces", value: monitor.entries.count)
            }
            if let note = unreadableNote {
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Explains why some packets are missing from the list, or nil when all were readable.
    private var unreadableNote: String? {
        let counts = monitor.counts
        var parts: [String] = []
        if counts.ifacProtected > 0 {
            parts.append("\(counts.ifacProtected) protected by an access code")
        }
        let unreadable = counts.unparseable + counts.malformedAnnounces
        if unreadable > 0 {
            parts.append("\(unreadable) unreadable")
        }
        return parts.isEmpty ? nil : "Packets not shown: " + parts.joined(separator: " · ")
    }

    /// The placeholder shown until the first announce arrives.
    private var emptyState: some View {
        ContentUnavailableView(
            "Listening for announces",
            systemImage: "antenna.radiowaves.left.and.right",
            description: Text("Peers appear here when they announce themselves.")
        )
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }

    /// The line that reminds the user that the app only listens.
    private var footer: some View {
        Text("Listening only · no packets sent")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(.bar)
    }
}

/// One destination in the announce list.
struct AnnounceRow: View {
    /// What was heard from the destination.
    let entry: AnnounceEntry

    /// The avatar, the name, the address with hops, and the time since the last announce.
    var body: some View {
        let announce = entry.announce
        HStack(spacing: 12) {
            AvatarView(avatar: announce.avatar)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(announce.title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(announce.hasTitle ? .primary : .secondary)
                        .lineLimit(1)
                    if !announce.isValid {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .accessibilityLabel(announce.validity.label)
                    }
                }
                Text(announce.addressLine)
                    .font(.footnote.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .accessibilityLabel(
                        "Address \(Formatting.shortAddress(announce.destinationHash)), \(Formatting.hops(announce.hops))"
                    )
            }
            // Without this, each separator starts at the first text of its row, which is
            // the avatar when it shows initials: the separators would not line up.
            .alignmentGuide(.listRowSeparatorLeading) { dimensions in
                dimensions[.leading]
            }
            Spacer(minLength: 8)
            // Re-evaluated periodically so that the relative time keeps moving.
            TimelineView(.periodic(from: .now, by: 10)) { context in
                Text(Formatting.relativeTime(since: entry.lastHeard, now: context.date))
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(
                        "Heard \(Formatting.spokenRelativeTime(since: entry.lastHeard, now: context.date))"
                    )
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}
