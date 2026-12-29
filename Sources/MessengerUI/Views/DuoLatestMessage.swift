// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import SwiftUI

/// The latest message below the fold of a seated iPhone Duo (design/duo/README.md, Seated · Chat):
/// as tall as its content, up to the space above the composer, where a longer one scrolls.
struct DuoLatestMessage<Content: View>: View {
    /// The height free above the composer.
    let maximumHeight: CGFloat
    /// Whether a taller message opens at its end, where the receipt is: our own, whose text we
    /// know, so that "Sending to relay…" stays in sight.
    var opensAtEnd = false
    /// Counts the requests to show its end, made together with the thread above the fold.
    var endRequests = 0
    /// The motion of such a request; nil moves at once.
    var endAnimation: Animation?
    /// Called with how much of the message is below the visible part; 0 when it leaves.
    var distanceChanged: (CGFloat) -> Void = { _ in }
    @ViewBuilder let content: () -> Content
    /// The height of the content; 0 before the first layout.
    @ViewState private var contentHeight: CGFloat = 0

    /// The scroll id of the content.
    private static var contentID: String { "latest-message" }

    /// The message in its scroll view.
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                content()
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
                    .id(Self.contentID)
            }
            .onChange(of: endRequests) {
                withAnimation(endAnimation) {
                    proxy.scrollTo(Self.contentID, anchor: .bottom)
                }
            }
        }
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            max(0, geometry.contentSize.height + geometry.contentInsets.bottom - geometry.visibleRect.maxY)
        } action: { _, distance in
            distanceChanged(distance)
        }
        .onDisappear { distanceChanged(0) }
        .scrollBounceBehavior(.basedOnSize)
        .defaultScrollAnchor(opensAtEnd ? .bottom : .top)
        .scrollIndicators(contentHeight > maximumHeight ? .automatic : .hidden)
        .frame(height: contentHeight > 0 ? min(contentHeight, maximumHeight) : maximumHeight)
    }
}
