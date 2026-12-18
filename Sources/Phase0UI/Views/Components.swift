// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// A small capsule that states a status with a color and a short text.
struct StatusPill: View {
    /// The meaning of the status, which selects the color.
    enum Tone {
        case neutral
        case progress
        case success
        case danger
    }

    /// The text of the status.
    let text: String
    /// The meaning of the status.
    let tone: Tone
    /// Symbol shown before the text. A dot, or a spinner while in progress, when nil.
    var systemImage: String?

    /// The capsule with its indicator and text.
    var body: some View {
        HStack(spacing: 8) {
            indicator
            Text(text)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(color.opacity(0.16), in: Capsule())
        .accessibilityElement(children: .combine)
    }

    /// The symbol, spinner, or dot that precedes the text.
    @ViewBuilder
    private var indicator: some View {
        if let systemImage {
            Image(systemName: systemImage)
                .font(.subheadline)
                .foregroundStyle(color)
                .accessibilityHidden(true)
        } else if tone == .progress {
            ProgressView()
                .controlSize(.small)
        } else {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
        }
    }

    /// The semantic color of the tone.
    private var color: Color {
        switch tone {
        case .neutral: .gray
        case .progress: .orange
        case .success: .green
        case .danger: .red
        }
    }
}

/// A tile that shows one number with its label.
struct StatTile: View {
    /// What the number counts.
    let label: String
    /// The number to show.
    let value: Int

    /// The label above the number, on a card background.
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(value, format: .number)
                .font(.title.weight(.semibold))
                .monospacedDigit()
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Surface.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// The round avatar of a destination.
struct AvatarView: View {
    /// What the avatar shows.
    let avatar: AnnounceAvatar

    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 40

    /// A circle with initials, a server icon, or a question mark.
    var body: some View {
        ZStack {
            Circle()
                .fill(isMuted ? AnyShapeStyle(.fill.tertiary) : AnyShapeStyle(Color.accentColor.opacity(0.16)))
            symbol
                .foregroundStyle(isMuted ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.accentColor))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    /// The content drawn inside the circle.
    @ViewBuilder
    private var symbol: some View {
        switch avatar {
        case .initials(let initials):
            Text(initials)
                .font(.system(size: size * 0.4, weight: .semibold, design: .rounded))
        case .propagationNode:
            Image(systemName: "server.rack")
                .font(.system(size: size * 0.42, weight: .medium))
        case .unnamed:
            Text(verbatim: "?")
                .font(.system(size: size * 0.45, weight: .semibold, design: .rounded))
        }
    }

    /// Whether the avatar uses the muted colors of a destination without a name.
    private var isMuted: Bool {
        avatar == .unnamed
    }
}

/// Background styles that adapt to the platform.
enum Surface {
    /// The background of a card placed on a grouped list.
    static var card: AnyShapeStyle {
        #if os(iOS)
        AnyShapeStyle(Color(uiColor: .secondarySystemGroupedBackground))
        #else
        AnyShapeStyle(.fill.tertiary)
        #endif
    }
}

/// A section header in sentence case.
struct SectionHeader: View {
    /// The title of the section.
    let title: String

    /// The title without the automatic uppercase of grouped lists.
    var body: some View {
        Text(title)
            .textCase(nil)
    }
}

extension View {
    /// Removes the card background and the insets of a list row, for free-standing content.
    func plainListRow() -> some View {
        self
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}
