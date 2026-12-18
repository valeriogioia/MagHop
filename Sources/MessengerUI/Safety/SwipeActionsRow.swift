// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import SwiftUI

/// One trailing swipe action of a Chats row: a round icon button with its title below, as in
/// iOS Messages.
struct SwipeAction: Identifiable {
    /// The color of the action.
    enum Role {
        /// The accent color (Mute, Unmute).
        case normal
        /// Orange (Block).
        case caution
        /// Red (Delete chat).
        case destructive
    }

    /// The short title under the button.
    let title: String
    /// The full VoiceOver label, for example "Delete chat with Luca".
    let label: String
    let systemImage: String
    let role: Role
    let perform: () -> Void

    /// The title identifies the action within its row.
    var id: String { title }
}

/// A row that reveals round action buttons when swiped from trailing to leading. One row is
/// open at a time (`openRow`); a tap on an open row closes it. A tap on a closed row runs
/// `onTap`, but never a touch that moved the row: a swipe must not also open the chat. VoiceOver
/// gets the same actions as custom actions, without any gesture.
struct SwipeActionsRow<ID: Hashable, Content: View>: View {
    let id: ID
    @Binding var openRow: ID?
    let actions: [SwipeAction]
    /// Runs on a real tap of the closed row (not after a drag).
    var onTap: (() -> Void)? = nil
    @ViewBuilder let content: () -> Content

    /// The horizontal offset of the row while dragging.
    @ViewState private var dragOffset: CGFloat = 0
    /// Whether the current drag moves the row (horizontal enough).
    @ViewState private var isDragging = false
    /// When the last horizontal drag ended; taps right after it are ignored.
    @ViewState private var lastDragEnd = Date.distantPast
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The width of one action.
    private static var actionWidth: CGFloat { 68 }

    /// The width of all actions.
    private var revealWidth: CGFloat { CGFloat(actions.count) * Self.actionWidth + 8 }

    /// How long after a drag ends a tap is still treated as part of it.
    private static var tapSuppression: TimeInterval { 0.35 }

    /// The resting offset: open or closed.
    private var restingOffset: CGFloat { openRow == id ? -revealWidth : 0 }

    /// The row over its actions.
    var body: some View {
        let offset = isDragging ? dragOffset : restingOffset
        ZStack(alignment: .trailing) {
            HStack(spacing: 0) {
                ForEach(actions) { action in
                    button(action)
                }
            }
            .padding(.trailing, 4)
            .opacity(offset < -4 ? 1 : 0)
            .accessibilityHidden(true)
            content()
                .contentShape(Rectangle())
                .onTapGesture { tap() }
                .offset(x: offset)
                .overlay {
                    if openRow == id {
                        // A tap on the open row closes it instead of opening the chat.
                        Color.clear
                            .contentShape(Rectangle())
                            .offset(x: offset)
                            .onTapGesture { close() }
                            .accessibilityHidden(true)
                    }
                }
                .simultaneousGesture(drag)
        }
        .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.86), value: openRow == id)
        .accessibilityActions {
            ForEach(actions) { action in
                Button(action.label, action: action.perform)
            }
        }
    }

    /// The round button of an action.
    private func button(_ action: SwipeAction) -> some View {
        Button {
            close()
            action.perform()
        } label: {
            VStack(spacing: 4) {
                Image(systemName: action.systemImage)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .background(fill(action.role), in: Circle())
                Text(action.title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(width: Self.actionWidth)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// The fill of a role.
    private func fill(_ role: SwipeAction.Role) -> AnyShapeStyle {
        switch role {
        case .normal: return AnyShapeStyle(MagHopThemedStyle.accent)
        case .caution: return AnyShapeStyle(Color.orange)
        case .destructive: return AnyShapeStyle(MagHopStyle.error)
        }
    }

    /// The swipe: horizontal drags move the row, vertical ones are left to the scroll view.
    private var drag: some Gesture {
        DragGesture(minimumDistance: 18)
            .onChanged { value in
                let width = layoutDirection == .rightToLeft ? -value.translation.width : value.translation.width
                if !isDragging {
                    guard abs(width) > abs(value.translation.height) * 1.4 else { return }
                    isDragging = true
                    if openRow != id, openRow != nil {
                        openRow = nil
                    }
                }
                let base = openRow == id ? -revealWidth : 0
                dragOffset = min(0, max(-revealWidth - 24, base + width))
            }
            .onEnded { value in
                guard isDragging else { return }
                let width = layoutDirection == .rightToLeft ? -value.predictedEndTranslation.width : value.predictedEndTranslation.width
                let base = openRow == id ? -revealWidth : 0
                let opens = base + width < -revealWidth / 2
                lastDragEnd = Date()
                withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.86)) {
                    openRow = opens ? id : (openRow == id ? nil : openRow)
                    isDragging = false
                }
            }
    }

    /// Handles a tap on the row content: closes an open row, otherwise runs `onTap`, unless the
    /// touch belongs to a swipe (dragging, or just ended one).
    private func tap() {
        guard !isDragging, Date().timeIntervalSince(lastDragEnd) > Self.tapSuppression else { return }
        if openRow == id {
            close()
        } else {
            onTap?()
        }
    }

    /// Closes the row.
    private func close() {
        if openRow == id {
            openRow = nil
        }
    }
}
