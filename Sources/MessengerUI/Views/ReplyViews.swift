// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI
#if os(iOS)
import UIKit
#endif

// Replies to individual messages (RM-081, `mvp-replies-*` and `mvp-reply-details-*` boards):
// the reply strip above the composer, the quote inside a reply bubble, swipe to reply, and
// Back to reply after a jump to the original.

/// "Replying to Alice" or "Replying to yourself" and up to two lines of the original, above the
/// composer, with Cancel reply (×, 44 pt). With a notice instead of a target, it explains
/// "Original message unavailable": the reference was cleared and the draft kept.
struct ReplyStrip: View {
    /// The target, or nil when only the notice shows.
    let target: ReplyTarget?
    /// The author's name for the title ("Alice"); unused for our own messages.
    let authorName: String
    /// The notice, shown when there is no target.
    var notice: ReplyDraftNotice?
    /// The verified local photo of the original, fitted into a 40 pt square (RM-084).
    var thumbnail: Image?
    /// Cancel reply, or dismisses the notice.
    let cancel: () -> Void

    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The title of the strip.
    static func title(for target: ReplyTarget, authorName: String) -> String {
        target.author == .you ? "Replying to yourself" : "Replying to \(authorName)"
    }

    /// The card with the leading rule, the title and excerpt, and the cancel button.
    var body: some View {
        let colors = ConversationColors(theme: theme, scheme: colorScheme)
        HStack(alignment: .center, spacing: 8) {
            if let target {
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(colors.accent)
                        .frame(width: 3)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Self.title(for: target, authorName: authorName))
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(colors.accent)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                        Text(target.excerpt)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 1 : 2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if let thumbnail {
                        ReplyThumbnail(image: thumbnail)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
            } else if let notice {
                Label(notice.text, systemImage: "info.circle")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button(action: cancel) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .background(Color.secondary.opacity(0.15), in: Circle())
                    .frame(width: MagHopStyle.minimumTarget, height: MagHopStyle.minimumTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(target == nil ? "Dismiss" : "Cancel reply")
        }
        .padding(.leading, 14)
        .padding(.trailing, 4)
        .padding(.vertical, 6)
        .background(MagHopSurface.group, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(colors.hairline, lineWidth: 1)
        }
        .conversationMargins(besideAttach: true)
        .padding(.top, 6)
    }
}

/// The quote inside a reply bubble: a leading rule, the original's author ("You" for ours)
/// and up to two lines of its text, on a slightly darker inset. Tapping it shows the original.
/// An unavailable original reads "Original message unavailable", with no name, text or tap.
struct ReplyQuoteView: View {
    let quote: ReplyQuote
    /// The author's name for an available original.
    let authorName: String
    /// Whether the quote sits in one of our bubbles.
    let outgoing: Bool
    /// Show original message; nil makes the quote static.
    var showOriginal: (() -> Void)?
    /// The verified local photo of the original, fitted into a 40 pt square beside the author
    /// and "Photo" (RM-084); nil shows the label alone.
    var thumbnail: Image?

    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The inset quote.
    var body: some View {
        let colors = ConversationColors(theme: theme, scheme: colorScheme)
        let fill = outgoing ? colors.outgoingTile(glassOpacity: 0.18) : colors.accentTile
        let rule = outgoing ? colors.outgoingText : colors.accent
        switch quote {
        case .original(_, _, let excerpt):
            let content = HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(rule)
                    .frame(width: 3)
                VStack(alignment: .leading, spacing: 1) {
                    Text(authorName)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(rule)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                    Text(excerpt)
                        .font(.subheadline)
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let thumbnail {
                    ReplyThumbnail(image: thumbnail)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(fill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            if let showOriginal {
                Button(action: showOriginal) {
                    content.contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                content
            }
        case .unavailable:
            Text(ReplyQuote.unavailableText)
                .font(.subheadline.italic())
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(fill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    /// The quote for VoiceOver: "Replying to Alice: Which ferry are you taking?".
    static func spokenText(_ quote: ReplyQuote, authorName: String) -> String {
        switch quote {
        case .original(_, let author, let excerpt):
            return author == .you ? "Replying to you: \(excerpt)" : "Replying to \(authorName): \(excerpt)"
        case .unavailable:
            return "Reply. \(ReplyQuote.unavailableText)"
        }
    }
}

/// The original's photo in a quote or the reply strip: the whole image fitted into a 40 pt
/// square, decorative for VoiceOver.
struct ReplyThumbnail: View {
    let image: Image

    /// The fitted image.
    var body: some View {
        image
            .resizable()
            .aspectRatio(contentMode: .fit)
            .frame(width: 40, height: 40)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// The content of a bubble from top to bottom, as wide as its widest child (never wider than
/// offered). A child marked `stretchesInBubble()` (the reply quote) takes the column's width
/// without widening the bubble beyond its text; a child marked `BubbleColumnCentered` (a photo,
/// RM-084) keeps its own size and is centered; everything else sits on the leading edge.
struct BubbleColumn: Layout {
    /// The space between children.
    var spacing: CGFloat = 0
    /// The widest the column can be; nil leaves the limit to the proposal.
    var maximumWidth: CGFloat?
    /// Whether the column takes `maximumWidth`, or the whole narrower proposal, whatever its
    /// children need.
    var fillsWidth = false

    /// The size of the column for `proposal`.
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = columnWidth(proposal: proposal, subviews: subviews)
        var height: CGFloat = 0
        for (index, subview) in subviews.enumerated() {
            height += childSize(subview, width: width).height + (index > 0 ? spacing : 0)
        }
        return CGSize(width: width, height: height)
    }

    /// Places the children from the top: centered children at their own size, the others as
    /// wide as the column.
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let width = bounds.width
        var y = bounds.minY
        for subview in subviews {
            let size = childSize(subview, width: width)
            if subview[BubbleColumnCentered.self] {
                subview.place(at: CGPoint(x: bounds.midX - size.width / 2, y: y), anchor: .topLeading, proposal: ProposedViewSize(width: size.width, height: size.height))
            } else {
                subview.place(at: CGPoint(x: bounds.minX, y: y), anchor: .topLeading, proposal: ProposedViewSize(width: width, height: size.height))
            }
            y += size.height + spacing
        }
    }

    /// The size `subview` takes in a column `width` wide.
    private func childSize(_ subview: LayoutSubview, width: CGFloat) -> CGSize {
        subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
    }

    /// The widest natural width of the children, within the proposal.
    private func columnWidth(proposal: ProposedViewSize, subviews: Subviews) -> CGFloat {
        let offered = maximumWidth.map { min(proposal.width ?? $0, $0) } ?? proposal.width
        if fillsWidth, let offered { return offered }
        let limit = offered ?? .infinity
        var width: CGFloat = 0
        for subview in subviews {
            let natural: CGFloat
            if subview[StretchesInBubble.self] {
                natural = subview.sizeThatFits(.unspecified).width
            } else {
                natural = subview.sizeThatFits(ProposedViewSize(width: offered, height: nil)).width
            }
            width = max(width, min(natural, limit))
        }
        return width
    }
}

/// Marks a child of `BubbleColumn` that takes the column's width.
private struct StretchesInBubble: LayoutValueKey {
    static let defaultValue = false
}

extension View {
    /// Lets this child of a `BubbleColumn` take the column's width.
    func stretchesInBubble() -> some View {
        layoutValue(key: StretchesInBubble.self, value: true)
    }
}

/// Swipe right on a bubble to reply (`mvp-replies`, first screen): the bubble follows the finger
/// once the drag is clearly horizontal, the reply arrow fills at 54 pt with one light haptic,
/// and releasing beyond it selects Reply. Releasing below, or dragging back, leaves the draft
/// alone. A drag that starts at the screen's leading edge stays the system's back gesture, and
/// vertical drags keep scrolling. With Reduce Motion the bubble snaps back without a spring.
struct SwipeToReply: ViewModifier {
    /// Whether the message can be answered; otherwise the modifier does nothing.
    let isEnabled: Bool
    /// Selects the message as the reply target.
    let reply: () -> Void

    /// How far the bubble moves.
    @ViewState private var offset: CGFloat = 0
    /// Whether the current drag is horizontal; nil until it is clear.
    @ViewState private var isHorizontal: Bool?
    /// Whether releasing now selects Reply.
    @ViewState private var isArmed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    /// The drag distance that arms Reply.
    static let threshold: CGFloat = 54
    /// Drags starting this close to the leading edge belong to the system back gesture.
    static let edgeWidth: CGFloat = 24

    /// The content, following the drag, with the arrow behind it.
    func body(content: Content) -> some View {
        if isEnabled {
            let colors = ConversationColors(theme: theme, scheme: colorScheme)
            content
                .offset(x: offset)
                .background(alignment: .leading) {
                    Image(systemName: "arrowshape.turn.up.left.fill")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(isArmed ? colors.actionText : colors.accent)
                        .frame(width: 34, height: 34)
                        .background {
                            Circle().fill(isArmed ? colors.action : colors.accentTile)
                        }
                        .opacity(Double(min(1, offset / Self.threshold)))
                        .offset(x: min(offset, Self.threshold) - 44)
                        .accessibilityHidden(true)
                }
                .modifier(SwipeGestureAttachment(began: began, changed: changed, ended: ended))
                .sensoryFeedback(.impact(weight: .light), trigger: isArmed) { _, armed in armed }
        } else {
            content
        }
    }

    /// Decides once per drag whether it is a swipe to reply: rightward, clearly horizontal, and
    /// away from the leading edge.
    private func began(start: CGFloat, dx: CGFloat, dy: CGFloat) {
        isHorizontal = start > Self.edgeWidth && dx > 0 && abs(dx) > abs(dy) * 1.4
    }

    /// Moves the bubble with a horizontal drag of `translation` points.
    private func changed(_ translation: CGFloat) {
        guard isHorizontal == true else { return }
        let dx = max(0, translation)
        // Past the threshold the bubble follows at a quarter of the speed.
        offset = dx <= Self.threshold ? dx : min(Self.threshold + (dx - Self.threshold) / 4, Self.threshold + 24)
        let armed = dx >= Self.threshold
        if isArmed != armed { isArmed = armed }
    }

    /// Ends the drag: Reply when armed, and the bubble springs back.
    private func ended() {
        if isHorizontal == true, isArmed {
            reply()
        }
        withAnimation(reduceMotion ? nil : .spring(duration: 0.25)) {
            offset = 0
        }
        isArmed = false
        isHorizontal = nil
    }
}

/// Attaches the swipe to reply: a UIKit pan that begins only for a rightward, clearly
/// horizontal movement, so a vertical drag goes to the scroll view alone and never runs SwiftUI
/// gesture code per row while the conversation scrolls. Other platforms have no swipe.
private struct SwipeGestureAttachment: ViewModifier {
    let began: (_ start: CGFloat, _ dx: CGFloat, _ dy: CGFloat) -> Void
    let changed: (CGFloat) -> Void
    let ended: () -> Void

    /// The content with the pan gesture.
    func body(content: Content) -> some View {
        #if os(iOS)
        content.gesture(HorizontalSwipeGesture(began: began, changed: changed, ended: ended))
        #else
        content
        #endif
    }
}

#if os(iOS)
/// A pan that begins only when it moves right, clearly more than vertically, away from the
/// screen's leading edge (left to the system back gesture).
private struct HorizontalSwipeGesture: UIGestureRecognizerRepresentable {
    let began: (_ start: CGFloat, _ dx: CGFloat, _ dy: CGFloat) -> Void
    let changed: (CGFloat) -> Void
    let ended: () -> Void

    /// The delegate that decides whether the pan begins.
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator()
    }

    /// Creates the pan with its delegate.
    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        return pan
    }

    /// Follows the pan.
    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let translation = recognizer.translation(in: recognizer.view)
        switch recognizer.state {
        case .began:
            let start = recognizer.location(in: nil).x - translation.x
            began(start, 1, 0)
            changed(translation.x)
        case .changed:
            changed(translation.x)
        case .ended, .cancelled, .failed:
            ended()
        default:
            break
        }
    }

    /// Lets only a rightward, horizontal pan begin.
    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        /// Whether the pan may begin: rightward, 1.4 times more horizontal than vertical, and
        /// not from the leading edge.
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: nil)
            let start = pan.location(in: nil).x - pan.translation(in: nil).x
            return start > SwipeToReply.edgeWidth && velocity.x > 0 && abs(velocity.x) > abs(velocity.y) * 1.4
        }
    }
}
#endif

/// Back to reply, above the composer after a jump to the original: returns to the reply.
struct BackToReplyButton: View {
    let action: () -> Void
    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    /// The capsule button with a down chevron.
    var body: some View {
        let colors = ConversationColors(theme: theme, scheme: colorScheme)
        Button(action: action) {
            Label("Back to reply", systemImage: "chevron.down")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(colors.accent)
                .padding(.horizontal, 18)
                .padding(.vertical, 8)
                .frame(minHeight: MagHopStyle.minimumTarget)
                .background {
                    Capsule().fill(MagHopSurface.group)
                        .overlay { Capsule().strokeBorder(colors.hairline, lineWidth: 1) }
                        .shadow(color: Color.black.opacity(0.08), radius: 6, y: 2)
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Returns to the reply.")
    }
}
