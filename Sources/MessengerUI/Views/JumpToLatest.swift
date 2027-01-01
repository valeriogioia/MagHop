// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import SwiftUI

/// Whether a conversation offers Jump to latest message (design/README.md). Observed only by the
/// button, so that scrolling past a threshold does not render the conversation again.
@MainActor
@Observable
final class JumpToLatest {
    /// How far above the end the button appears.
    nonisolated static let showDistance: CGFloat = 88
    /// The width of the button, which is round.
    #if os(macOS)
    nonisolated static let size: CGFloat = 32
    #else
    nonisolated static let size: CGFloat = 44
    #endif
    /// The space between the button and the composer.
    nonisolated static let gap: CGFloat = 8
    /// The room that a centered label leaves on both sides, so that it never reaches the button.
    nonisolated static let labelMargin = size + 28
    /// The shape of a centered label: a capsule on one line; one that wraps at large sizes keeps
    /// these corners, which stay clear of its text.
    nonisolated static let labelShape = RoundedRectangle(cornerRadius: 24, style: .circular)

    /// Whether the button shows.
    private(set) var isShown = false
    /// How much of the latest message is out of sight below the fold of a seated iPhone Duo; 0
    /// in every other pose and on every other device.
    @ObservationIgnored var latestDistance: CGFloat = 0
    /// Whether the conversation is on its way to its end, after a message or a jump. What is below the
    /// visible part does not bring the button meanwhile; whoever ends the way looks again (`update`).
    @ObservationIgnored var isOnWayToEnd = false

    /// Shows or hides the button for what the conversation shows; nil before the first layout.
    func update(_ viewport: ConversationViewport?) {
        guard let viewport else { return }
        let shows = Self.shows(viewport: viewport, latestDistance: latestDistance, isShown: isShown, isOnWayToEnd: isOnWayToEnd)
        if shows != isShown { isShown = shows }
    }

    /// Whether the button shows: from 88 pt above the end, until 44 pt or less are left. Between
    /// the two it stays as it is, so that it does not flicker. Without room for it, it hides.
    nonisolated static func shows(viewport: ConversationViewport, latestDistance: CGFloat = 0, isShown: Bool, isOnWayToEnd: Bool = false) -> Bool {
        let thread = viewport.contentFits || isOnWayToEnd && !isShown ? 0 : max(0, viewport.distanceToEnd)
        let distance = thread + max(0, latestDistance)
        guard distance > ConversationViewport.followDistance, viewport.visibleHeight >= size + 2 * gap else { return false }
        return isShown || distance >= showDistance
    }
}

/// The center of Send, or of the microphone in its place, for the button above it.
struct SendCenterKey: PreferenceKey {
    static var defaultValue: Anchor<CGPoint>? { nil }

    /// Keeps the one center that is reported.
    static func reduce(value: inout Anchor<CGPoint>?, nextValue: () -> Anchor<CGPoint>?) {
        value = value ?? nextValue()
    }
}

/// The round Jump to latest message button above Send. A neutral outlined circle in Pop, so that
/// Send and the count of new messages keep the primary fill; a bordered translucent one in Glass.
struct JumpToLatestButton: View {
    let jump: JumpToLatest
    let action: () -> Void
    @Environment(\.conversationColors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The button while it shows, with a short fade.
    var body: some View {
        ZStack {
            if jump.isShown {
                button.transition(.opacity)
            }
        }
        .frame(width: JumpToLatest.size, height: JumpToLatest.size)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: jump.isShown)
    }

    /// The down chevron on its circle.
    private var button: some View {
        Button(action: action) {
            Image(systemName: "chevron.down")
                .font(.system(size: JumpToLatest.size * 0.42, weight: .semibold))
                .foregroundStyle(colors.isPop ? AnyShapeStyle(colors.action) : AnyShapeStyle(.primary))
                .frame(width: JumpToLatest.size, height: JumpToLatest.size)
                .background {
                    if colors.isPop {
                        Circle().fill(MagHopSurface.group)
                            .overlay { Circle().strokeBorder(Color.primary.opacity(0.3), lineWidth: 1) }
                            .shadow(color: Color.black.opacity(0.14), radius: 3, y: 2)
                    } else {
                        Circle().fill(.regularMaterial)
                            .overlay { Circle().strokeBorder(colors.hairline, lineWidth: 1) }
                            .shadow(color: Color.black.opacity(0.14), radius: 5, y: 3)
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        #if os(macOS)
        // Tab reaches it; a click leaves the keyboard in the composer.
        .contentShape(.focusEffect, Circle())
        .focusable(interactions: .activate)
        .onKeyPress(.return) {
            action()
            return .handled
        }
        .help("Jump to latest message")
        #endif
        .accessibilityLabel("Jump to latest message")
    }
}

extension View {
    /// Puts Jump to latest message above this composer, centered over Send, or over the trailing
    /// edge while there is no Send. It floats over the messages and takes no room from them.
    func jumpToLatestButton(_ jump: JumpToLatest, isOffered: Bool, action: @escaping () -> Void) -> some View {
        overlayPreferenceValue(SendCenterKey.self) { center in
            GeometryReader { proxy in
                if isOffered {
                    let half = JumpToLatest.size / 2
                    let x = center.map { proxy[$0].x } ?? proxy.size.width - half - 16
                    JumpToLatestButton(jump: jump, action: action)
                        .position(x: min(max(x, half), max(half, proxy.size.width - half)), y: -JumpToLatest.gap - half)
                }
            }
        }
    }
}
