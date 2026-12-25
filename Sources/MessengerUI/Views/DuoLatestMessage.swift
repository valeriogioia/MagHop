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
    @ViewBuilder let content: () -> Content
    /// The height of the content; 0 before the first layout.
    @ViewState private var contentHeight: CGFloat = 0

    /// The message in its scroll view.
    var body: some View {
        ScrollView {
            content()
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .defaultScrollAnchor(opensAtEnd ? .bottom : .top)
        .scrollIndicators(contentHeight > maximumHeight ? .automatic : .hidden)
        .frame(height: contentHeight > 0 ? min(contentHeight, maximumHeight) : maximumHeight)
    }
}
