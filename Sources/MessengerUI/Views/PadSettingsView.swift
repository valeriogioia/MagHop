// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// Settings in a sheet on iPad from 740 pt of sheet width (design/ipad/README.md, Navigation
/// and selection): a 230 pt sidebar with 28 pt colored icon tiles and the selected pane beside
/// it, starting with Profile. The pane is the first route pushed over `.settings`, so the same
/// path shows the iPhone list with that screen pushed in a narrower sheet, and the selection
/// and what the pane pushed survive a resize.
struct PadSettingsView: View {
    /// The routes pushed over `.settings`: the selected pane, then what it pushed.
    @Binding var pushed: [MainRoute]
    /// Whether only one pane fits: iPhone Duo was closed with Settings open. The selected pane
    /// stays the same view, with what was typed in it, and Settings leads back to the list.
    var isNarrow = false
    /// Closes Settings (Done, Escape).
    let close: () -> Void
    /// The screen of a route, as in the rest of the app.
    let destination: (MainRoute) -> AnyView

    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    /// Whether the list covers the pane while only one of them fits.
    @ViewState private var showsList = false

    /// One row of the sidebar.
    struct Pane: Identifiable {
        let route: MainRoute
        let title: String
        let systemImage: String
        let tint: Color
        var id: MainRoute { route }
    }

    /// The panes in their groups, Profile first, with the tile colors of the iPad Settings
    /// example (design/ipad/shared/prefs.js). Servers, Offline delivery, Help and Licenses
    /// keep the iPhone settings reachable.
    static let groups: [[Pane]] = [
        [Pane(route: .myProfile, title: "Profile", systemImage: "person", tint: MagHopPalette.color(0x367BE4))],
        [
            Pane(route: .appearance, title: "Appearance", systemImage: "paintpalette", tint: MagHopPalette.color(0x8E5AE8)),
            Pane(route: .voiceNotes, title: "Voice notes", systemImage: "mic", tint: MagHopPalette.color(0xEE6B27)),
            Pane(route: .notifications, title: "Notifications", systemImage: "bell", tint: MagHopPalette.color(0xE64054)),
            Pane(route: .privacy, title: "Privacy", systemImage: "lock", tint: MagHopPalette.color(0x24886D)),
            Pane(route: .identitySettings, title: "Identity", systemImage: "key", tint: MagHopPalette.color(0x4B5CD3)),
        ],
        [
            Pane(route: .servers, title: "Servers", systemImage: "globe", tint: MagHopPalette.color(0x1986BD)),
            Pane(route: .connection, title: "Connection", systemImage: "point.3.connected.trianglepath.dotted", tint: MagHopPalette.color(0x1986BD)),
            Pane(route: .offlineDelivery, title: "Offline delivery", systemImage: "tray", tint: MagHopPalette.color(0x1986BD)),
            Pane(route: .activityLog, title: "Activity log", systemImage: "waveform.path.ecg", tint: MagHopPalette.color(0x68788A)),
        ],
        [
            Pane(route: .help, title: "Help", systemImage: "questionmark", tint: MagHopPalette.color(0x68788A)),
            Pane(route: .licenses, title: "Licenses", systemImage: "doc.text", tint: MagHopPalette.color(0x68788A)),
        ],
    ]

    /// Whether a route is one of the panes.
    static func isPane(_ route: MainRoute) -> Bool {
        groups.joined().contains { $0.route == route }
    }

    /// The selected pane: the first pushed route when it is a pane, else Profile.
    private var selection: MainRoute {
        pushed.first.flatMap { Self.isPane($0) ? $0 : nil } ?? .myProfile
    }

    /// The sidebar and the selected pane.
    var body: some View {
        HStack(spacing: 0) {
            if !isNarrow {
                sidebar
                    .frame(width: 230)
                Divider()
                    .ignoresSafeArea()
            }
            NavigationStack(path: Binding(
                get: { Array(pushed.dropFirst()) },
                set: { pushed = [selection] + $0 }
            )) {
                destination(selection)
                    .navigationDestination(for: MainRoute.self) { route in
                        destination(route)
                    }
                    .toolbar {
                        if isNarrow {
                            ToolbarItem(placement: .navigation) {
                                Button("Settings", systemImage: "chevron.left") { showsList = true }
                            }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done", action: close)
                                .keyboardShortcut(.cancelAction)
                        }
                    }
            }
            .id(selection)
            .environment(\.isPadSettingsPane, true)
            .accessibilityHidden(isNarrow && showsList)
        }
        .overlay {
            if isNarrow, showsList {
                sidebar
                    .background(MagHopSurface.background.ignoresSafeArea())
                    .overlay(alignment: .topTrailing) {
                        Button("Done", action: close)
                            .font(.headline)
                            .frame(minWidth: MagHopStyle.minimumTarget, minHeight: MagHopStyle.minimumTarget)
                            .padding(.horizontal, 16)
                            .padding(.top, 10)
                    }
            }
        }
        .onChange(of: isNarrow) { showsList = false }
        .onAppear {
            // Start with Profile; a narrower sheet then shows it pushed over the list.
            if pushed.first.map(Self.isPane) != true {
                showsList = isNarrow
                pushed = [.myProfile] + pushed
            }
        }
    }

    /// The Settings title and the panes in their groups.
    private var sidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                Text("Settings")
                    .font(.title2.weight(theme == .pop ? .heavy : .bold))
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, 8)
                    .padding(.top, 18)
                    .padding(.bottom, 8)
                ForEach(Array(Self.groups.enumerated()), id: \.offset) { index, group in
                    if index > 0 {
                        Divider()
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                    }
                    ForEach(group) { pane in
                        row(pane)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 16)
        }
        .background(MagHopSurface.group.opacity(0.6))
    }

    /// A pane's row: its tile and title, solid blue with white text while selected.
    private func row(_ pane: Pane) -> some View {
        let isSelected = pane.route == selection
        return Button {
            showsList = false
            // The pane behind the list stays as it was left.
            if !isNarrow || !isSelected { pushed = [pane.route] }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: pane.systemImage)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(pane.tint, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .accessibilityHidden(true)
                Text(pane.title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(isSelected ? Color.white : Color.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: MagHopStyle.minimumTarget)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(selectedFill)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    /// The selection's opaque fill, the same as the selected chat beside Chats.
    private var selectedFill: Color {
        PadSelection.fill(theme: theme, scheme: scheme)
    }
}
