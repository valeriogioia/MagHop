// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import RNSKit
import SwiftUI

// Shared pieces of the server screens. There is no mockup for these screens yet: they reuse
// the rows, status labels, and notices of Settings, Connection, and the onboarding server step,
// and need a design review.

extension MagHopTone {
    /// The tone of a server's status: the connection's tone, or neutral when it is off.
    init(_ status: ServerStatus) {
        switch status {
        case .connection(let phase):
            self.init(phase)
        case .disconnected:
            self = .neutral
        }
    }
}

/// A row of the server list: name, address, status, and either the active peers of a
/// connected server or the retry schedule of one waiting to reconnect. Settings → Servers and
/// the Connection screen share it.
struct ServerRow: View {
    let server: ServerEntry
    let status: ServerStatus
    let activePeerCount: Int
    /// The time the retry countdown is measured from; a screen that refreshes every second
    /// passes it. Nil leaves the countdown out (the retry schedule is in the server's detail).
    var now: Date?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.magHopSettingsPane) private var settingsPane
    @Environment(\.serverRowShowsGrip) private var showsGrip

    /// The row, compact in a Mac Settings pane.
    var body: some View {
        if settingsPane {
            paneBody
        } else {
            standardBody
        }
    }

    /// The Mac Settings grid's row (`connection` board in design/macos/network.js): the name
    /// over the address with the active peers or the retry schedule, and the status on the
    /// trailing edge, under the address at accessibility sizes. Both lines stay lines, whatever the
    /// status says, so the row never moves what stands below it; the details have the full text.
    private var paneBody: some View {
        let stacksStatus = dynamicTypeSize.isAccessibilitySize
        let label = StatusLabel(tone: MagHopTone(status), text: statusText, font: .system(size: 12))
        return HStack(spacing: 10) {
            Image(systemName: server.isLocalNetwork ? "wifi" : "globe")
                .font(.system(size: 15))
                .foregroundStyle(MagHopThemedStyle.accent)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(server.label)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(stacksStatus ? nil : 1)
                Text(detail.map { "\(server.address) · \($0)" } ?? server.address)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(stacksStatus ? nil : 1)
                    .truncationMode(.middle)
                if stacksStatus { label }
            }
            Spacer(minLength: 8)
            if !stacksStatus { label.fixedSize() }
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.tertiary)
                .opacity(showsGrip ? 0 : 1)
                // The grip is wider than the chevron: the status makes room for it.
                .padding(.leading, showsGrip ? 8 : 0)
        }
        .padding(.horizontal, MagHopStyle.settingsRowInset)
        .padding(.vertical, 7)
        .frame(minHeight: MagHopStyle.settingsRowHeight)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    /// The symbol, the three lines, and the chevron.
    private var standardBody: some View {
        HStack(spacing: 14) {
            Image(systemName: server.isLocalNetwork ? "wifi" : "globe")
                .font(.system(size: 18))
                .foregroundStyle(MagHopThemedStyle.accent)
                .frame(width: 26)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(server.label)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(server.address)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                    .truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: dynamicTypeSize.isAccessibilitySize)
                statusLine
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .opacity(showsGrip ? 0 : 1)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 72)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    /// The status with its dot and the detail after it on one line, or stacked when they do
    /// not fit (long details, accessibility sizes) so both wrap cleanly.
    @ViewBuilder
    private var statusLine: some View {
        let label = StatusLabel(tone: MagHopTone(status), text: statusText, font: .footnote.weight(.semibold))
        if let detail {
            ViewThatFits(in: .horizontal) {
                if !dynamicTypeSize.isAccessibilitySize {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        label.fixedSize()
                        detailText("· \(detail)").fixedSize()
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    label
                    detailText(detail)
                }
            }
        } else {
            label
        }
    }

    /// The status line, with the countdown of a delayed public hub when the screen passes a
    /// time.
    private var statusText: String {
        now.map { status.label(now: $0) } ?? status.label
    }

    /// The detail after the status, in the secondary style.
    private func detailText(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// The active peers of a connected server, or the retry schedule when the screen passes a
    /// time; the peer count alone otherwise.
    private var detail: String? {
        if let now {
            return status.rowDetail(activePeerCount: activePeerCount, now: now)
        }
        return status.isConnected ? ServerStatus.peerCountText(activePeerCount) : nil
    }

    /// What VoiceOver reads for the row: name, address, status, then peers or the retry.
    private var accessibilityText: String {
        var parts = [server.label, server.address, statusText]
        if let detail {
            parts.append(detail)
        }
        return parts.joined(separator: ", ")
    }
}
