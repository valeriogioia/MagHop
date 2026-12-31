// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import RNSKit
import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

// Emoji reactions (RM-076, `mvp-reactions-*`, `mvp-reaction-states-*` and
// `mvp-reaction-access-*` boards): the message menu with the quick reaction bar, the chip in
// the corner of a bubble, the failure line with Try again, the Reactions sheet and the full
// emoji picker.

/// One action of the message menu, below the preview.
struct MessageMenuItem: Identifiable {
    /// A stable id: the title, or `key` when several items can share a title.
    var id: String { key ?? title }
    /// What tells this item from others with the same title, such as the file it acts on.
    var key: String?
    /// The label.
    let title: String
    /// The SF Symbol at the trailing edge.
    let systemImage: String
    /// Whether it is drawn in the destructive color (Delete message).
    var isDestructive = false
    /// Whether a wider gap separates it from the item above, as between groups of actions.
    var startsGroup = false
    /// Runs the action.
    let action: () -> Void
}

/// The message menu opened by a long press or by VoiceOver: where the bubble is, its lifted
/// preview and the text actions in order.
struct MessageMenuRequest: Identifiable {
    /// The message.
    let id: UUID
    /// The bubble's frame in the window, so the preview lifts in place.
    let frame: CGRect
    /// Whether the message is ours: the menu trails.
    let isOutgoing: Bool
    /// The lifted bubble, limited to four lines (two at accessibility sizes).
    let preview: AnyView
    /// Reply, Copy, Message info, Report message… in menu order.
    let items: [MessageMenuItem]
}

/// The six quick reactions, in the boards' order.
enum QuickReactions {
    /// ❤️ 👍 😂 😮 😢 🙏.
    static let emoji = ["❤️", "👍", "😂", "😮", "😢", "🙏"]

    /// The slots of the bar: an emoji picked through More reactions takes the sixth slot while
    /// it is selected.
    static func slots(selected: String?) -> [String] {
        var slots = emoji
        if let selected, !slots.contains(selected) {
            slots[slots.count - 1] = selected
        }
        return slots
    }
}

/// The quick reaction bar above the lifted bubble: six emoji and More reactions (+). The owner's
/// choice has a ring and a check; tapping it again removes it. At accessibility sizes it wraps
/// to two rows, four and three, as wide as the menu; the emoji grow with Dynamic Type up to the
/// size of the board, so that room is left for the actions. Every target is at least 44 pt.
struct QuickReactionBar: View {
    /// The owner's current choice.
    let selected: String?
    /// Reacts with an emoji.
    let react: (String) -> Void
    /// Removes the owner's reaction.
    let remove: () -> Void
    /// Opens the full emoji picker.
    let more: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.conversationColors) private var colors

    /// The bar.
    var body: some View {
        let isLarge = dynamicTypeSize.isAccessibilitySize
        let slots = QuickReactions.slots(selected: selected)
        let layout = isLarge
            ? AnyLayout(GridRows(columns: 4, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 2))
        layout {
            ForEach(slots, id: \.self) { emoji in
                emojiButton(emoji, colors: colors)
            }
            Button(action: more) {
                Image(systemName: "plus")
                    // It stays inside its circle at the largest text sizes.
                    .font(isLarge ? .system(size: 20, weight: .semibold) : .body.weight(.semibold))
                    .foregroundStyle(colors.accent)
                    .frame(width: 32, height: 32)
                    .background(colors.accentTile, in: Circle())
                    .frame(minWidth: MagHopStyle.minimumTarget, maxWidth: isLarge ? .infinity : nil, minHeight: isLarge ? 56 : MagHopStyle.minimumTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("More reactions")
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(MagHopSurface.group, in: RoundedRectangle(cornerRadius: isLarge ? 22 : 30, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: isLarge ? 22 : 30, style: .continuous)
                .strokeBorder(colors.isPop ? colors.incomingEdge : colors.hairline, lineWidth: 1)
        }
        .shadow(color: Color.black.opacity(0.12), radius: 10, y: 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Reactions")
    }

    /// One emoji: a ring and a check when it is the owner's choice.
    private func emojiButton(_ emoji: String, colors: ConversationColors) -> some View {
        let isSelected = emoji == selected
        let isLarge = dynamicTypeSize.isAccessibilitySize
        return Button {
            if isSelected { remove() } else { react(emoji) }
        } label: {
            Text(emoji)
                .font(.title2)
                .frame(minWidth: MagHopStyle.minimumTarget, minHeight: MagHopStyle.minimumTarget)
                .background {
                    if isSelected {
                        Circle().fill(colors.accentTile)
                            .overlay { Circle().strokeBorder(colors.accent, lineWidth: 2) }
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white, colors.accent)
                            .accessibilityHidden(true)
                    }
                }
                .frame(maxWidth: isLarge ? .infinity : nil, minHeight: isLarge ? 56 : nil)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isSelected ? "\(emoji), your reaction" : emoji)
        .accessibilityHint(isSelected ? "Removes your reaction" : "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Rows of `columns` equal cells over the proposed width, for the wrapped quick bar at
/// accessibility sizes.
struct GridRows: Layout {
    let columns: Int
    let spacing: CGFloat

    /// The size of the cells in rows.
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let cell = cellSize(subviews, width: proposal.width)
        let rows = (subviews.count + columns - 1) / columns
        let count = min(columns, subviews.count)
        return CGSize(
            width: CGFloat(count) * cell.width + CGFloat(max(0, count - 1)) * spacing,
            height: CGFloat(rows) * cell.height + CGFloat(max(0, rows - 1)) * spacing
        )
    }

    /// Places the cells row by row, leading first.
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let cell = cellSize(subviews, width: bounds.width)
        for (index, subview) in subviews.enumerated() {
            let x = bounds.minX + CGFloat(index % columns) * (cell.width + spacing)
            let y = bounds.minY + CGFloat(index / columns) * (cell.height + spacing)
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(cell))
        }
    }

    /// The largest natural size of the cells, wider where `width` leaves room.
    private func cellSize(_ subviews: Subviews, width: CGFloat?) -> CGSize {
        var cell = subviews.reduce(CGSize.zero) { size, subview in
            let natural = subview.sizeThatFits(.unspecified)
            return CGSize(width: max(size.width, natural.width), height: max(size.height, natural.height))
        }
        if let width, width.isFinite {
            cell.width = max(cell.width, (width - CGFloat(columns - 1) * spacing) / CGFloat(columns))
        }
        return cell
    }
}

/// Shares the height of the screen between the parts of the touch menu. The quick bar and the
/// lifted bubble stand still; only the actions scroll, when they are taller than what is left.
struct MessageMenuFit: Equatable {
    /// The space between two parts, and above and below the column.
    static let gap: CGFloat = 8
    /// The least height of the actions: two rows.
    static let minimumActions: CGFloat = 2 * minimumRow
    /// The least height of a row.
    static let minimumRow: CGFloat = 46

    /// Whether the lifted bubble is drawn. It makes room when the actions would get less than
    /// `minimumActions`, as on an iPhone on its side at the largest text sizes.
    let showsPreview: Bool
    /// The height the actions scroll in; nil when they fit as they are.
    let scrollHeight: CGFloat?

    /// Divides `height`.
    ///
    /// - Parameters:
    ///   - height: The height between the safe areas.
    ///   - bar: The height of the quick bar; 0 without one.
    ///   - preview: The height of the lifted bubble.
    ///   - actions: The height of all actions at their final width, with their separators.
    init(height: CGFloat, bar: CGFloat, preview: CGFloat, actions: CGFloat) {
        let room = height - 2 * Self.gap - (bar > 0 ? bar + Self.gap : 0)
        let besidePreview = room - preview - Self.gap
        showsPreview = besidePreview >= min(actions, Self.minimumActions)
        let available = max(showsPreview ? besidePreview : room, MessageMenuFit.minimumRow)
        scrollHeight = actions > available ? available : nil
    }
}

/// Where the touch menu stands sideways: at the side of its bubble, which on iPad and on an open
/// iPhone Duo is not the side of the window.
enum MessageMenuSide {
    /// The space between the menu and the edges of the window.
    static let margin: CGFloat = 16

    /// How far the menu moves from the margin at its side of the window, for `offset(x:)`: that one goes
    /// from the leading side to the trailing side, so a menu at the trailing side needs a negative one.
    ///
    /// - Parameters:
    ///   - bubble: The bubble; empty when it was not measured, which moves nothing.
    ///   - window: The space of the menu, in the same coordinates.
    ///   - width: The width of the menu, which stays in the window.
    ///   - isTrailing: Whether the menu stands at the trailing side, as for a message of ours.
    ///   - direction: The direction of the layout; the bubble and the window are measured from the left in both.
    static func offset(
        bubble: CGRect, window: CGRect, width: CGFloat, isTrailing: Bool, direction: LayoutDirection
    ) -> CGFloat {
        guard !bubble.isEmpty else { return 0 }
        let distance = isTrailing == (direction == .leftToRight) ? window.maxX - bubble.maxX : bubble.minX - window.minX
        let offset = max(0, min(distance, window.width - width - margin) - margin)
        return isTrailing ? -offset : offset
    }
}

/// The message menu (`mvp-reactions`, first and last screens; `mvp-message-actions` and
/// `mvp-received-actions`): the conversation dimmed and softened, the quick bar above the lifted
/// bubble, which stays where it was within the safe area, and the text actions below. A tap
/// outside closes it and leaves the reaction alone. With Reduce Motion it appears in place
/// without scaling.
struct MessageMenuOverlay: View {
    let request: MessageMenuRequest
    /// The reactions of the message when the quick bar is offered; nil hides it.
    let reactions: MessageReactions?
    let react: (String) -> Void
    let removeReaction: () -> Void
    let moreReactions: () -> Void
    let dismiss: () -> Void

    /// The height of the column, to keep it on screen.
    @ViewState private var columnHeight: CGFloat = 0
    /// The width of the widest part, to keep it on screen.
    @ViewState private var columnWidth: CGFloat = 0
    /// The height of the quick bar, so the preview lifts in place.
    @ViewState private var barHeight: CGFloat = 0
    /// The height of the lifted preview, so the actions scroll when they do not fit.
    @ViewState private var previewHeight: CGFloat = 0
    /// The natural height of the actions.
    @ViewState private var menuHeight: CGFloat = 0
    @ViewState private var isShown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.conversationColors) private var colors
    /// The halves of a seated iPhone Duo; nil in every other pose and on every other device.
    @Environment(\.duoSeating) private var duoSeating
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.layoutDirection) private var layoutDirection
    @AccessibilityFocusState private var barFocused: Bool

    /// The dimmed background and the column; on the Mac, a context menu beside the bubble.
    var body: some View {
        #if os(macOS)
        MacMessageMenu(
            request: request, reactions: reactions, react: react, removeReaction: removeReaction,
            moreReactions: moreReactions, dismiss: dismiss
        )
        #else
        touchMenu
        #endif
    }

    /// The touch menu: the dimmed conversation, the quick bar, the lifted bubble and the actions.
    private var touchMenu: some View {
        GeometryReader { proxy in
            let window = proxy.frame(in: .global)
            let alignment: HorizontalAlignment = request.isOutgoing ? .trailing : .leading
            let desired = request.frame.minY - window.minY - (barHeight > 0 ? barHeight + MessageMenuFit.gap : 0)
            // Seated, the whole menu stays above the fold, also for the message below it.
            let height = min(proxy.size.height, duoSeating?.seats.above.maxY ?? .infinity)
            let maxY = max(8, height - columnHeight - 8)
            let x = MessageMenuSide.offset(
                bubble: request.frame, window: window, width: columnWidth,
                isTrailing: request.isOutgoing, direction: layoutDirection
            )
            // Below the buttons of a small iPad window, which lie over the menu. A closed iPhone Duo
            // has an inset in a corner too, beside the menu.
            let corners = proxy.containerCornerInsets
            let top = MagHopDevice.isPhone ? 8 : max(8, corners.topLeading.height, corners.topTrailing.height)
            let y = min(max(desired, top), maxY)
            let fit = MessageMenuFit(height: height, bar: barHeight, preview: previewHeight, actions: menuHeight)
            // At accessibility sizes the menu takes the width inside the margins.
            let largeWidth = dynamicTypeSize.isAccessibilitySize ? min(max(0, proxy.size.width - 32), 420) : nil
            ZStack(alignment: .topLeading) {
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .overlay(Color.black.opacity(colorScheme == .dark ? 0.3 : 0.12))
                    .ignoresSafeArea()
                    .onTapGesture(perform: dismiss)
                    .accessibilityHidden(true)
                VStack(alignment: alignment, spacing: MessageMenuFit.gap) {
                    if let reactions {
                        QuickReactionBar(selected: reactions.ownEmoji, react: react, remove: removeReaction, more: moreReactions)
                            .accessibilityFocused($barFocused)
                            .frame(width: largeWidth)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { barHeight = $0 }
                    }
                    if fit.showsPreview {
                        request.preview
                            .frame(width: largeWidth, alignment: Alignment(horizontal: alignment, vertical: .top))
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { previewHeight = $0 }
                    }
                    actions(width: largeWidth, scrollHeight: fit.scrollHeight)
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { columnWidth = $0 }
                .frame(maxWidth: .infinity, alignment: Alignment(horizontal: alignment, vertical: .top))
                .padding(.horizontal, MessageMenuSide.margin)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { columnHeight = $0 }
                .offset(y: y)
                .scaleEffect(isShown || reduceMotion ? 1 : 0.96, anchor: request.isOutgoing ? .trailing : .leading)
                .offset(x: x)
            }
        }
        .opacity(isShown ? 1 : 0)
        .onAppear {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                isShown = true
            }
            barFocused = reactions != nil
        }
        .accessibilityAction(.escape, dismiss)
    }

    /// The actions in a rounded group, which scroll inside it when they do not fit.
    private func actions(width: CGFloat?, scrollHeight: CGFloat?) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return Group {
            if let scrollHeight {
                ScrollView {
                    measuredActions(width: width)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicatorsFlash(onAppear: true)
                #if DEBUG
                .defaultScrollAnchor(FileScreenshot.showsMenuEnd ? .bottom : .top)
                #endif
                .frame(height: scrollHeight)
                .fixedSize(horizontal: true, vertical: false)
            } else {
                measuredActions(width: width)
            }
        }
        .background(MagHopSurface.group, in: shape)
        .clipShape(shape)
        .overlay { shape.strokeBorder(colors.hairline, lineWidth: 1) }
        .shadow(color: Color.black.opacity(0.12), radius: 12, y: 4)
    }

    /// The actions, reporting their height at the final width.
    private func measuredActions(width: CGFloat?) -> some View {
        MessageMenuActions(items: request.items, width: width, dismiss: dismiss)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { menuHeight = $0 }
    }
}

/// The text actions of the touch menu. Each row is as tall as its wrapped label with 8 pt above
/// and below, and at least 46 pt; the separators stand between the buttons.
struct MessageMenuActions: View {
    let items: [MessageMenuItem]
    /// The width of the group; nil for the natural width of the labels, from 230 to 300 pt.
    var width: CGFloat?
    let dismiss: () -> Void

    /// The rows, at one width and never compressed in height.
    var body: some View {
        NaturalWidthColumn(widths: width.map { $0 ... $0 } ?? 230 ... 300) {
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    if index > 0 {
                        if item.startsGroup {
                            Rectangle()
                                .fill(Color.primary.opacity(0.07))
                                .frame(height: 6)
                                .accessibilityHidden(true)
                        } else {
                            Divider()
                        }
                    }
                    row(item)
                }
            }
        }
    }

    /// One action: the whole label beside its symbol.
    private func row(_ item: MessageMenuItem) -> some View {
        Button {
            dismiss()
            item.action()
        } label: {
            HStack(spacing: 12) {
                Text(item.title)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: item.systemImage)
                    // The symbol leaves the room to the label at the largest sizes.
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(item.isDestructive ? AnyShapeStyle(MagHopTone.badText) : AnyShapeStyle(Color.primary))
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(minHeight: MessageMenuFit.minimumRow)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Lays its one child out at the child's natural width within `widths` and at the height it needs
/// there, whatever the parent proposes. A `fixedSize` after a maximum width measures the height
/// of the unwrapped text instead, and wrapped rows then run into each other.
struct NaturalWidthColumn: Layout {
    /// The narrowest and the widest the child can be.
    let widths: ClosedRange<CGFloat>

    /// The size of the child at its width.
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let width = min(max(child.sizeThatFits(.unspecified).width, widths.lowerBound), widths.upperBound)
        return CGSize(width: width, height: child.sizeThatFits(ProposedViewSize(width: width, height: nil)).height)
    }

    /// Places the child over the bounds.
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// The files of a message in the lifted preview of its menu (`mvp-file-menu-*`): the symbol on
/// its tile beside the name of one file, or a folder with the number of files.
struct LiftedFilesPreview: View {
    let files: [StoredAttachment]
    let isOutgoing: Bool
    /// The most lines of the name.
    let lines: Int
    @Environment(\.conversationColors) private var colors

    /// The files a lifted preview draws this way: all the attachments of a message, when none is
    /// a photo, a video, a voice note or an audio file with a player. A video that is still to be
    /// checked has none either, so its name stays hidden.
    static func files(of attachments: [StoredAttachment]) -> [StoredAttachment] {
        let isPlain = attachments.allSatisfy {
            $0.kind == .file && $0.video == nil && !$0.isRemoved && !AudioFileValidator.isCandidate($0)
        }
        return isPlain ? attachments : []
    }

    /// The size of all files together.
    static func size(of files: [StoredAttachment]) -> String {
        AttachmentSizeText.item(files.reduce(0) { $0 + $1.size })
    }

    /// The tile and the name.
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: files.count == 1 ? FileAttachmentRow.symbol(for: files[0].name) : "folder")
                .font(.system(size: 20))
                .foregroundStyle(isOutgoing ? colors.outgoingText : colors.accent)
                .frame(width: 42, height: 44)
                .background(isOutgoing ? colors.outgoingTile(glassOpacity: 0.18) : colors.accentTile,
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            Text(files.count == 1 ? FileNameText.wrapping(files[0].name) : "\(files.count) files")
                .fontWeight(.semibold)
                .lineLimit(lines)
                // The extension stays in sight.
                .truncationMode(.middle)
        }
    }
}

#if os(macOS)
/// The message menu on the Mac (`menu`, `file-menu` and `voice-menu` boards, audit 08): a
/// context menu beside the bubble, with the quick reactions above the actions and no dimming
/// or lifted preview. A click outside or Esc closes it; the arrow keys move through the
/// actions and Return runs one, so it works without a pointer.
struct MacMessageMenu: View {
    let request: MessageMenuRequest
    let reactions: MessageReactions?
    let react: (String) -> Void
    let removeReaction: () -> Void
    let moreReactions: () -> Void
    let dismiss: () -> Void

    /// The size of the card, to keep it in the window.
    @ViewState private var cardSize: CGSize = .zero
    /// The highlighted action, by pointer or arrow keys.
    @ViewState private var highlighted: Int?
    @ViewState private var isShown = false
    @FocusState private var isFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.conversationColors) private var colors

    /// A clear layer that closes on a click, and the card beside the bubble.
    var body: some View {
        GeometryReader { proxy in
            let origin = proxy.frame(in: .global).origin
            let position = cardOrigin(in: proxy.size, bubble: request.frame.offsetBy(dx: -origin.x, dy: -origin.y))
            ZStack(alignment: .topLeading) {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture(perform: dismiss)
                    .accessibilityHidden(true)
                card
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { cardSize = $0 }
                    .offset(x: position.x, y: position.y)
            }
        }
        .opacity(isShown ? 1 : 0)
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onKeyPress(.escape) {
            dismiss()
            return .handled
        }
        .onKeyPress(.downArrow) {
            highlighted = min((highlighted ?? -1) + 1, request.items.count - 1)
            return .handled
        }
        .onKeyPress(.upArrow) {
            highlighted = max((highlighted ?? request.items.count) - 1, 0)
            return .handled
        }
        .onKeyPress(.return) {
            guard let highlighted, request.items.indices.contains(highlighted) else { return .ignored }
            run(request.items[highlighted])
            return .handled
        }
        .onAppear {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) { isShown = true }
            isFocused = true
        }
        .accessibilityAction(.escape, dismiss)
    }

    /// Beside the bubble: trailing a received message, leading ours, top-aligned with it and
    /// kept 8 pt inside the conversation; over the bubble when there is no room beside it.
    private func cardOrigin(in size: CGSize, bubble: CGRect) -> CGPoint {
        let gap: CGFloat = 10
        let width = cardSize.width
        var x = request.isOutgoing ? bubble.minX - gap - width : bubble.maxX + gap
        if x < 8 || x + width > size.width - 8 {
            x = request.isOutgoing ? bubble.maxX - width : bubble.minX
        }
        x = min(max(x, 8), max(8, size.width - width - 8))
        let y = min(max(bubble.minY, 8), max(8, size.height - cardSize.height - 8))
        return CGPoint(x: x, y: y)
    }

    /// The quick reactions and the actions on one menu surface.
    private var card: some View {
        return VStack(alignment: .leading, spacing: 0) {
            if let reactions {
                reactionRow(selected: reactions.ownEmoji, colors: colors)
                Divider().padding(.horizontal, 10).padding(.bottom, 4)
            }
            ForEach(Array(request.items.enumerated()), id: \.element.id) { index, item in
                if index > 0, item.startsGroup {
                    Divider().padding(.horizontal, 10).padding(.vertical, 4)
                }
                row(item, index: index)
            }
        }
        .padding(.vertical, 6)
        .frame(width: 222)
        .background(MagHopSurface.group, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(colors.hairline, lineWidth: 1)
        }
        .shadow(color: Color.black.opacity(0.16), radius: 14, y: 5)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Message actions")
    }

    /// The six reactions in one row, the owner's choice ringed, and More reactions.
    private func reactionRow(selected: String?, colors: ConversationColors) -> some View {
        HStack(spacing: 0) {
            ForEach(QuickReactions.slots(selected: selected), id: \.self) { emoji in
                let isSelected = emoji == selected
                Button {
                    if isSelected { removeReaction() } else { react(emoji) }
                } label: {
                    Text(emoji)
                        .font(.system(size: 20))
                        .frame(width: 30, height: 32)
                        .background {
                            if isSelected {
                                Circle().fill(colors.accentTile)
                                    .overlay { Circle().strokeBorder(colors.accent, lineWidth: 1.5) }
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isSelected ? "\(emoji), your reaction" : emoji)
                .accessibilityHint(isSelected ? "Removes your reaction" : "")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .frame(maxWidth: .infinity)
            }
            Button(action: moreReactions) {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(colors.accent)
                    .frame(width: 24, height: 24)
                    .background(colors.accentTile, in: Circle())
                    .frame(width: 30, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("More reactions")
            .accessibilityLabel("More reactions")
        }
        .padding(.horizontal, 6)
        .padding(.bottom, 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Reactions")
    }

    /// One action: the symbol leading, the title, highlighted under the pointer or the keys.
    private func row(_ item: MessageMenuItem, index: Int) -> some View {
        let isHighlighted = highlighted == index
        return Button {
            run(item)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: item.systemImage)
                    .font(.system(size: 13))
                    .frame(width: 18)
                    .accessibilityHidden(true)
                Text(item.title)
                    .font(.system(size: 13))
                    .lineLimit(2)
                Spacer(minLength: 0)
            }
            .foregroundStyle(
                isHighlighted ? AnyShapeStyle(Color.white)
                    : item.isDestructive ? AnyShapeStyle(MagHopTone.badText) : AnyShapeStyle(Color.primary)
            )
            .padding(.horizontal, 10)
            .frame(minHeight: 30)
            .background(
                isHighlighted ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Color.clear),
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .padding(.horizontal, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering { highlighted = index } else if highlighted == index { highlighted = nil }
        }
    }

    /// Closes the menu, then runs the action once.
    private func run(_ item: MessageMenuItem) {
        dismiss()
        item.action()
    }
}
#endif

/// The chip in the lower inside corner of a bubble: two different emoji side by side, or one
/// emoji with 2 for a match, and a small clock while the owner's change is on its way. Tinted
/// when the owner is among the authors. Tapping it opens Reactions; its target is 44 pt.
struct ReactionChipView: View {
    let reactions: MessageReactions
    /// Opens the Reactions sheet; nil makes the chip static.
    var open: (() -> Void)?

    @Environment(\.conversationColors) private var colors

    /// The capsule.
    var body: some View {
        let chips = reactions.chips
        let includesYou = chips.contains(where: \.includesYou)
        let label = HStack(spacing: 2) {
            ForEach(chips, id: \.emoji) { chip in
                Text(chip.emoji)
            }
            if chips.count == 1, let count = chips.first?.count, count > 1 {
                Text("\(count)")
                    .font(.footnote.weight(.bold))
                    .padding(.leading, 1)
            }
            if reactions.isPending {
                Image(systemName: "clock")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(colors.accent)
                    .padding(.leading, 2)
            }
        }
        .font(.subheadline)
        .foregroundStyle(Color.primary)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(includesYou ? AnyShapeStyle(colors.accentTile) : AnyShapeStyle(MagHopSurface.group), in: Capsule())
        .overlay {
            Capsule().strokeBorder(includesYou ? colors.accent : colors.hairline, lineWidth: 1)
        }
        if let open {
            Button(action: open) {
                label
                    .padding(8)
                    .contentShape(Rectangle())
                    .padding(-8)
            }
            .buttonStyle(.plain)
        } else {
            label
        }
    }
}

/// Lays out a bubble, its time or receipt line and the reaction chip: the chip overlaps the
/// bubble's lower inside corner (leading on ours, trailing on received ones) and never covers
/// the time or receipt, which wraps on its own at large sizes.
struct ReactionFooterLayout: Layout {
    /// Whether the message is ours.
    let outgoing: Bool
    /// How far the chip rises into the bubble: not at all under a photo (RM-084), which keeps
    /// every edge visible; the chip then sits just below it, opposite the receipt.
    var overlap: CGFloat = 6
    /// The gap between the chip and the time or receipt.
    static let gap: CGFloat = 6

    /// The size of bubble, line and chip.
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        frames(proposal: proposal, subviews: subviews).size
    }

    /// Places bubble, line and chip.
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = frames(proposal: ProposedViewSize(width: bounds.width, height: nil), subviews: subviews)
        for (subview, frame) in zip(subviews, result.frames) {
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(width: frame.width, height: frame.height)
            )
        }
    }

    /// The frames of the subviews (bubble, line, optional chip) and the total size.
    private func frames(proposal: ProposedViewSize, subviews: Subviews) -> (frames: [CGRect], size: CGSize) {
        guard subviews.count >= 2 else {
            let size = subviews.first?.sizeThatFits(proposal) ?? .zero
            return ([CGRect(origin: .zero, size: size)], size)
        }
        let limit = proposal.width ?? .infinity
        let bubble = subviews[0].sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        let chip = subviews.count > 2 ? subviews[2].sizeThatFits(.unspecified) : .zero
        let reserved = subviews.count > 2 ? chip.width + Self.gap + 8 : 0
        let lineProposal = limit.isFinite ? max(40, limit - reserved) : nil
        let line = subviews[1].sizeThatFits(ProposedViewSize(width: lineProposal, height: nil))
        let width = min(limit, max(bubble.width, line.width + reserved))
        let lineTop = bubble.height + 4
        var frames: [CGRect] = []
        if outgoing {
            frames.append(CGRect(x: width - bubble.width, y: 0, width: bubble.width, height: bubble.height))
            frames.append(CGRect(x: width - line.width, y: lineTop, width: line.width, height: line.height))
        } else {
            frames.append(CGRect(x: 0, y: 0, width: bubble.width, height: bubble.height))
            frames.append(CGRect(x: 0, y: lineTop, width: line.width, height: line.height))
        }
        var height = lineTop + line.height
        if subviews.count > 2 {
            let chipY = bubble.height - overlap
            let x: CGFloat
            if outgoing {
                // Leading inside corner, left of the receipt.
                x = max(0, min(width - bubble.width + 8, width - line.width - Self.gap - chip.width))
            } else {
                // Trailing inside corner, right of the time.
                x = min(width - chip.width, max(bubble.width - 8 - chip.width, line.width + Self.gap))
            }
            frames.append(CGRect(x: x, y: chipY, width: chip.width, height: chip.height))
            height = max(height, chipY + chip.height)
        }
        return (frames, CGSize(width: width, height: height))
    }
}

/// "Couldn’t send 👍" or "Couldn’t remove reaction", Try again and dismiss (×), beside the
/// message after a failed change (`mvp-reaction-states`, second screen). Try again retries only
/// that change; dismiss keeps the confirmed state.
struct ReactionFailureLine: View {
    let failure: ReactionFailure
    /// Try again; nil in a blocked chat.
    var retry: (() -> Void)?
    let dismiss: () -> Void

    @Environment(\.conversationColors) private var colors

    /// The line.
    var body: some View {
        HStack(spacing: 4) {
            Text(failure.text)
                .foregroundStyle(MagHopTone.badText)
                .fixedSize(horizontal: false, vertical: true)
            if let retry {
                Button(action: retry) {
                    Text("Try again")
                        .fontWeight(.semibold)
                        .foregroundStyle(colors.accent)
                        .padding(.horizontal, 6)
                        .frame(minHeight: MagHopStyle.minimumTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Try sending the reaction again")
            }
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
                    .background(Color.secondary.opacity(0.15), in: Circle())
                    .frame(width: MagHopStyle.minimumTarget, height: MagHopStyle.minimumTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss")
        }
        .font(.subheadline)
    }
}

/// Reactions (`mvp-reactions`, fourth screen): the message, then each author with their emoji.
/// Tapping your row removes your reaction; the contact's row is read-only. Change reaction
/// returns to the quick bar. In a blocked chat the list is read-only.
struct ReactionsSheet: View {
    /// The hint under the user's own reaction: "Remove reaction" on the Mac (audit 11).
    static var removeHint: String {
        #if os(macOS)
        "Remove reaction"
        #else
        "Tap to remove"
        #endif
    }

    let model: MessengerModel
    let messageID: UUID
    let destination: Data
    /// Change reaction: closes the sheet and opens the quick bar; nil when it cannot change.
    var changeReaction: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.conversationColors) private var colors

    /// The sheet.
    var body: some View {
        let message = model.message(messageID, with: destination)
        let reactions = message.map { model.reactions(for: $0) } ?? MessageReactions()
        let canEdit = message.map { model.canReact(to: $0) } ?? false
        let peerName = model.titleName(destination)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Reactions")
                        .font(.title2.weight(.bold))
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 28, height: 28)
                            .background(Color.secondary.opacity(0.15), in: Circle())
                            .frame(width: MagHopStyle.minimumTarget, height: MagHopStyle.minimumTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close")
                }
                .padding(.bottom, 12)
                if let message {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(message.direction == .outbound ? "You" : peerName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(colors.accent)
                        Text(MessengerModel.excerpt(of: message))
                            .font(.subheadline)
                            .lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(colors.accentTile, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityElement(children: .combine)
                    .padding(.bottom, 8)
                }
                ForEach(Array(reactions.entries.enumerated()), id: \.offset) { index, entry in
                    if index > 0 {
                        Divider()
                    }
                    row(entry, peerName: peerName, canEdit: canEdit, message: message)
                }
                if reactions.entries.isEmpty {
                    Text("No reactions")
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 12)
                }
                if let changeReaction, canEdit {
                    Divider()
                    Button {
                        dismiss()
                        changeReaction()
                    } label: {
                        Text("Change reaction")
                            .font(.headline)
                            .foregroundStyle(colors.accent)
                            .frame(maxWidth: .infinity, minHeight: MagHopStyle.minimumTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 8)
                }
            }
            .padding(20)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    /// One author: You (tap to remove) or the contact, read-only.
    @ViewBuilder
    private func row(_ entry: MessageReaction, peerName: String, canEdit: Bool, message: StoredMessage?) -> some View {
        let isYou = entry.author == .you
        let content = HStack(spacing: 12) {
            if isYou {
                OwnProfileAvatar(model: model, size: 40)
            } else {
                PeerAvatar(peer: model.peerWithAlias(destination), size: 40)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(isYou ? "You" : peerName)
                    .font(.headline)
                if isYou && canEdit {
                    Text(entry.isPending ? "Sending…" : Self.removeHint)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            Text(entry.emoji)
                .font(.title2)
        }
        .padding(.vertical, 8)
        .frame(minHeight: MagHopStyle.minimumTarget)
        .contentShape(Rectangle())
        if isYou, canEdit, let message {
            Button {
                Task {
                    if await model.removeReaction(from: message) {
                        AccessibilityNotification.Announcement("Reaction removed.").post()
                    }
                }
            } label: {
                content
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(entry.emoji) from you")
            .accessibilityHint("Removes your reaction")
        } else {
            content
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(entry.emoji) from \(isYou ? "you" : peerName)")
        }
    }
}

/// More reactions (`mvp-reactions`, second screen): the quick reactions and a field that opens
/// the system emoji keyboard, with its search, for the full emoji set. The first single emoji
/// entered is chosen.
struct EmojiPickerSheet: View {
    /// The owner's current choice.
    let selected: String?
    /// Chooses an emoji.
    let pick: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @ViewState private var text = ""

    /// The sheet.
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Choose a reaction")
                    .font(.title2.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .background(Color.secondary.opacity(0.15), in: Circle())
                        .frame(width: MagHopStyle.minimumTarget, height: MagHopStyle.minimumTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
            }
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                EmojiInputField(text: $text, placeholder: EmojiInputField.placeholder)
                    .frame(minHeight: MagHopStyle.minimumTarget)
            }
            .padding(.horizontal, 12)
            .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            Text("Quick reactions")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: 4) {
                ForEach(QuickReactions.emoji, id: \.self) { emoji in
                    Button {
                        choose(emoji)
                    } label: {
                        Text(emoji)
                            .font(.title2)
                            .frame(minWidth: MagHopStyle.minimumTarget, minHeight: MagHopStyle.minimumTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(emoji == selected ? "\(emoji), your reaction" : emoji)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onChange(of: text) { _, value in
            // The last character typed or picked; anything that is not one emoji is ignored.
            guard let last = value.last.map(String.init) else { return }
            if LXMFReaction.isSingleEmoji(last) {
                choose(last)
            } else {
                text = ""
            }
        }
    }

    /// Chooses an emoji and closes the sheet.
    private func choose(_ emoji: String) {
        dismiss()
        pick(emoji)
    }
}

#if os(iOS)
/// A text field that opens the system emoji keyboard, focused when it appears.
struct EmojiInputField: UIViewRepresentable {
    /// The placeholder of the field, whose emoji keyboard has a search.
    static let placeholder = "Search or enter an emoji"

    @Binding var text: String
    let placeholder: String

    /// Creates the field.
    func makeUIView(context: Context) -> EmojiTextField {
        let field = EmojiTextField()
        field.placeholder = placeholder
        field.accessibilityLabel = placeholder
        field.autocorrectionType = .no
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        DispatchQueue.main.async {
            field.becomeFirstResponder()
        }
        return field
    }

    /// Mirrors the binding.
    func updateUIView(_ field: EmojiTextField, context: Context) {
        if field.text != text {
            field.text = text
        }
    }

    /// The coordinator that forwards edits.
    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    /// Forwards the field's edits to the binding.
    @MainActor
    final class Coordinator: NSObject {
        let text: Binding<String>

        /// Creates the coordinator.
        init(text: Binding<String>) {
            self.text = text
        }

        /// The field changed.
        @objc func changed(_ field: UITextField) {
            text.wrappedValue = field.text ?? ""
        }
    }
}

/// A text field whose keyboard is the emoji keyboard when the device has one.
final class EmojiTextField: UITextField {
    /// The emoji input mode, else the default.
    override var textInputMode: UITextInputMode? {
        UITextInputMode.activeInputModes.first { $0.primaryLanguage == "emoji" } ?? super.textInputMode
    }
}
#else
/// A text field on macOS, focused when it appears, with Emoji & Symbols beside it: the
/// system Character Viewer has the search, so the field promises none (audit 11).
struct EmojiInputField: View {
    /// The placeholder of the Mac field.
    static let placeholder = "Enter an emoji"

    @Binding var text: String
    let placeholder: String
    @FocusState private var isFocused: Bool

    /// The field and the Character Viewer button.
    var body: some View {
        HStack(spacing: 6) {
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .focused($isFocused)
            Button {
                isFocused = true
                NSApp.orderFrontCharacterPalette(nil)
            } label: {
                Image(systemName: "face.smiling")
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Emoji & Symbols")
            .accessibilityLabel("Emoji & Symbols")
        }
        .onAppear { isFocused = true }
    }
}
#endif

/// The reactions of a message for VoiceOver: "Reactions. ❤️ from Maya Chen, 👍 from you, sending."
enum ReactionSpeech {
    /// The spoken summary, or nil without reactions.
    static func summary(_ reactions: MessageReactions, peerName: String) -> String? {
        guard !reactions.entries.isEmpty else { return nil }
        let parts = reactions.entries.map { entry in
            let who = entry.author == .you ? "you" : peerName
            return "\(entry.emoji) from \(who)\(entry.isPending ? ", sending" : "")"
        }
        return "Reactions. " + parts.joined(separator: ", ")
    }
}
