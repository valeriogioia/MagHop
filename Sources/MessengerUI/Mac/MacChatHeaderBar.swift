// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import SwiftUI

/// The bar above a Mac conversation (`chat` and `compact` boards): the title on the leading
/// side, the actions on the trailing side, 68 pt tall and spanning the full width under the
/// title bar. Pop fills it with the header color; Glass uses the bar material with a hairline.
/// In a narrow window, where the chats list is collapsed, the leading side leaves room for the
/// window controls and the sidebar toggle.
struct MacChatHeaderBar<Title: View, Actions: View>: View {
    let isPop: Bool
    let header: Color
    let headerText: Color
    @ViewBuilder let title: Title
    @ViewBuilder let actions: Actions

    /// Whether the window's leading controls overlap the bar (the list is hidden).
    @Environment(\.macLeadingInset) private var leadingInset

    /// The bar.
    var body: some View {
        HStack(spacing: 4) {
            title
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 2) {
                actions
            }
        }
        .padding(.leading, 18 + leadingInset)
        .padding(.trailing, 14)
        .frame(height: 68)
        .background {
            if isPop {
                header.ignoresSafeArea(edges: .top)
            } else {
                Rectangle().fill(.bar).ignoresSafeArea(edges: .top)
                    .overlay(alignment: .bottom) { Divider() }
            }
        }
    }
}

/// A 32 pt icon button of the conversation header, with its tooltip and label.
struct MacHeaderButton: View {
    let title: String
    let systemImage: String
    let tint: Color
    let action: () -> Void

    /// The symbol in a 32 pt target.
    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 34, height: 34)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
    }
}

/// How far the window's leading controls reach into the conversation header: the traffic
/// lights and the sidebar toggle while the chats list is hidden, else nothing.
private struct MacLeadingInsetKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    /// How far the window's leading controls reach into the conversation header.
    var macLeadingInset: CGFloat {
        get { self[MacLeadingInsetKey.self] }
        set { self[MacLeadingInsetKey.self] = newValue }
    }
}
#endif
