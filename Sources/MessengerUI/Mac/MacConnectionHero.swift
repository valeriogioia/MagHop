// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import MessengerCore
import SwiftUI

/// The line under the status of Connection on the Mac (`connection`, `connection-retry` and
/// `peer-search-offline` boards of design/macos): one short fact or the one thing to do. Why a
/// server fails is in its row and in its details.
enum MacConnectionLine: Hashable {
    /// How many servers are connected.
    case count(String)
    /// Connect, while disconnected.
    case connect
    /// Retry now, with when the app tries by itself; the button waits while an attempt runs.
    case retry(next: String, isTrying: Bool)
    /// The way to the system's settings, while macOS blocks the local network.
    case systemSettings

    /// The line of a phase.
    ///
    /// - Parameters:
    ///   - phase: The combined connection of the servers.
    ///   - connected: How many of the servers in use are connected.
    ///   - total: How many servers are in use.
    init(phase: ConnectionPhase, connected: Int, total: Int) {
        switch phase {
        case .off:
            self = .connect
        case .lost(let retryAt, _), .unreachable(let retryAt, _):
            self = .retry(next: ConnectionPhase.nextAttemptText(at: retryAt), isTrying: retryAt == nil)
        case .localNetworkDenied:
            self = .systemSettings
        case .connected, .connecting, .delayed:
            if total > 1 {
                self = .count("\(connected) of \(total) servers connected")
            } else {
                self = .count(phase == .connected ? "1 server connected" : "Connect to announce.")
            }
        }
    }

    /// The line of Connected with a radio beside the servers.
    init(besideRadioConnected connected: Int, total: Int) {
        let count = Self.tcpText(connected: connected, total: total)
        self = .count(connected == 0 ? "Radio only · \(count)" : count)
    }

    /// The line while neither the servers nor the saved radio work.
    static func tcpCount(connected: Int, total: Int) -> Self {
        .count(tcpText(connected: connected, total: total))
    }

    /// "0 of 1 TCP server connected".
    private static func tcpText(connected: Int, total: Int) -> String {
        "\(connected) of \(total) TCP \(total == 1 ? "server" : "servers") connected"
    }

    /// The status over the line: the phase, or "Waiting to retry" where the line says when.
    static func title(of phase: ConnectionPhase, now: Date) -> String {
        switch phase {
        case .lost(let retryAt, _), .unreachable(let retryAt, _):
            retryAt == nil ? "Connecting…" : "Waiting to retry"
        case .off, .connecting, .delayed, .connected, .localNetworkDenied:
            phase.label(now: now)
        }
    }
}

/// The state at the top of Connection on the Mac: the network symbol, the status over a line that
/// is always at least 32 pt tall, and Announce now.
///
/// Its height is the same in every state, so the search field below never moves when the
/// connection changes: where a narrow window wraps the line, the tallest state sets the height.
struct MacConnectionHero: View {
    /// The least height of the line under the status.
    static let lineHeight: CGFloat = 32

    let title: String
    let line: MacConnectionLine
    let tone: MagHopTone
    /// How many servers are in use, for the longest count.
    let serverCount: Int
    /// Whether the last Announce now was just accepted.
    let isAnnounced: Bool
    let canAnnounce: Bool
    /// Connects every server that is on.
    let connect: () -> Void
    /// Tries again now.
    let retry: () -> Void
    /// Opens the Local Network settings of macOS.
    let openSystemSettings: () -> Void
    let announce: () -> Void

    /// The state in the room of the tallest one.
    var body: some View {
        ZStack(alignment: .leading) {
            ForEach(Self.tallest(serverCount: serverCount), id: \.self) { line in
                content(title: "Waiting to retry", line: line, isAnnounced: true)
                    .hidden()
            }
            content(title: title, line: line, isAnnounced: isAnnounced)
        }
        .padding(.vertical, 3)
    }

    /// The lines whose heights are reserved. The clock time has the widest digits.
    static func tallest(serverCount: Int) -> [MacConnectionLine] {
        [
            .count("\(serverCount) of \(serverCount) servers connected"), .connect,
            .retry(next: "Next attempt at 00:00.", isTrying: false), .systemSettings,
        ]
    }

    /// The symbol, the status with its line, and Announce now.
    private func content(title: String, line: MacConnectionLine, isAnnounced: Bool) -> some View {
        HStack(spacing: 12) {
            HStack(spacing: 16) {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .font(.system(size: 24))
                    .foregroundStyle(tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(MagHopThemedStyle.accent))
                    .frame(width: 56, height: 56)
                    .background(MagHopSurface.group, in: Circle())
                    .overlay(Circle().strokeBorder(MagHopThemedStyle.groupStroke, lineWidth: 1))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 18, weight: .bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    support(line)
                        .frame(minHeight: Self.lineHeight)
                }
                Spacer(minLength: 0)
            }
            Button(isAnnounced ? "Announce requested." : "Announce now", action: announce)
                .buttonStyle(.macPanel(.plain))
                .disabled(!canAnnounce || isAnnounced)
                .fixedSize()
                .help("Broadcast your address and public name.")
        }
    }

    /// The tint of a problem; nil is the accent.
    private var tint: Color? {
        switch tone {
        case .warning: MagHopTone.warningText
        case .bad: MagHopTone.badText
        case .good, .progress, .neutral: nil
        }
    }

    /// The line under the status.
    @ViewBuilder
    private func support(_ line: MacConnectionLine) -> some View {
        switch line {
        case .count(let text):
            note(text)
        case .connect:
            Button("Connect", action: connect)
                .buttonStyle(.macPanel(.main))
                .fixedSize()
        case .retry(let next, let isTrying):
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    retryButton(isTrying: isTrying)
                    note(next).fixedSize()
                }
                VStack(alignment: .leading, spacing: 6) {
                    retryButton(isTrying: isTrying)
                    note(next)
                }
            }
        case .systemSettings:
            Button(SystemSettingsLink.buttonTitle, action: openSystemSettings)
                .buttonStyle(.macPanel(.main))
        }
    }

    /// Retry now, which waits while an attempt runs: more clicks would only cut it short.
    private func retryButton(isTrying: Bool) -> some View {
        Button("Retry now", action: retry)
            .buttonStyle(.macPanel(.main))
            .fixedSize()
            .disabled(isTrying)
    }

    /// The secondary text of the line.
    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
#endif
