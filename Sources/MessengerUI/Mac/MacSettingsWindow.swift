// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if os(macOS)
import MessengerCore
import SwiftUI

/// The Mac Settings window (`profile`, `appearance`, `voice`, `notifications`, `privacy`,
/// `identity`, `connection` and `activity` boards): a sidebar of panes with Profile first,
/// and each pane's shared screen in its own navigation stack, scrolling as needed. The main
/// window's thread and drafts stay as they are. While App Lock is locked the window shows the
/// opaque cover, never a setting.
public struct MagHopSettingsWindow: View {
    @ViewState private var paths: [MacSettingsPane: [MainRoute]] = [:]
    /// New chat over a search of the active peers in the Connection pane.
    @ViewState private var newChatReturn = MacNewChatReturn()
    private let state = MacAppState.shared
    @Environment(\.openWindow) private var openWindow

    /// Creates the window's content.
    public init() {}

    /// The panes, or a placeholder until the main window has loaded the identity.
    public var body: some View {
        Group {
            if let model = state.model, !state.isOnboarding {
                split(model: model)
            } else {
                ContentUnavailableView(
                    "Settings are not available yet",
                    systemImage: "gearshape",
                    description: Text("Finish setting up MagHop in the main window.")
                )
            }
        }
        .frame(minWidth: 640, idealWidth: MacLayout.settingsWindow.width, minHeight: 420, idealHeight: MacLayout.settingsWindow.height)
        .overlay {
            if lock.isLocked {
                AppLockCover()
            }
        }
        // The main window's one App Lock controller, for Privacy → App Lock and the identity
        // import (audit 17); a second scene must never make its own.
        .environment(lock)
        .magHopAppearance()
    }

    /// The process's App Lock controller, shared with the main window.
    private var lock: AppLockController {
        AppLockEnvironment.controller(options: state.options)
    }

    /// The sidebar's groups of panes: Profile; the preferences; the network.
    private static let groups: [[MacSettingsPane]] = [
        [.profile],
        [.appearance, .voiceNotes, .notifications, .privacy, .identity],
        [.connection, .activityLog],
    ]

    /// Whether a pane's rows keep their leading symbols: only Identity and the network panes,
    /// whose boards draw them; the preference boards have none (Profile keeps Show my code's).
    private static func showsRowSymbols(in pane: MacSettingsPane) -> Bool {
        switch pane {
        case .profile, .appearance, .voiceNotes, .notifications, .privacy: false
        case .identity, .connection, .activityLog: true
        }
    }

    /// The panes beside the selected one.
    private func split(model: MessengerModel) -> some View {
        @Bindable var state = state
        // A fixed 202 pt navigation column with its own surface 7 pt inside the window edge,
        // not a NavigationSplitView: the split restored a ≈144 pt sidebar whatever width it
        // was asked for (review 10; design/macos/prefs.css `.pref-side`).
        return HStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Settings")
                        .font(.system(size: 20, weight: .bold))
                        .padding(.horizontal, 9)
                        .padding(.top, 6)
                        .padding(.bottom, 16)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(Self.groups.indices, id: \.self) { index in
                        if index > 0 {
                            Divider().padding(.vertical, 6).padding(.horizontal, 8)
                        }
                        ForEach(Self.groups[index]) { pane in
                            MacSettingsPaneRow(pane: pane, isSelected: state.settingsPane == pane) {
                                state.settingsPane = pane
                            }
                        }
                    }
                }
                .padding(.horizontal, 8)
                // The caption strip under the window buttons.
                .padding(.top, 40)
                .padding(.bottom, 8)
            }
            .scrollIndicators(.never)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .padding(7)
            .frame(width: MacLayout.settingsSidebar)
            .ignoresSafeArea(edges: .top)
            // One desktop grid for every pane: 22 pt titles, 21/27 pt insets, 14 pt groups.
            pane(state.settingsPane, model: model)
                .environment(\.magHopSettingsPane, true)
                .environment(\.magHopSettingsRowSymbols, Self.showsRowSymbols(in: state.settingsPane))
                .toggleStyle(MacSettingsSwitchStyle())
                .id(state.settingsPane)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(MagHopSurface.background.ignoresSafeArea())
        .navigationTitle("Settings")
        .onChange(of: state.settingsPathRequest, initial: true) { _, request in
            guard let request else { return }
            state.settingsPathRequest = nil
            paths[state.settingsPane] = request
        }
        .onChange(of: state.settingsPane) { previous, _ in
            // Another pane ends the search of the active peers, and New chat over it.
            paths[previous]?.removeNewChatSearch()
        }
    }

    /// One pane in its navigation stack.
    private func pane(_ pane: MacSettingsPane, model: MessengerModel) -> some View {
        let path = Binding(get: { paths[pane] ?? [] }, set: { paths[pane] = $0 })
        return NavigationStack(path: path) {
            root(of: pane, model: model, path: path)
                .macRouteDestinations(model: model, path: path, identityStore: state.identityStore, openConversation: open)
        }
        .environment(\.activePeerNavigation, ActivePeerNavigation(openChat: open, openDetails: { destination in
            state.showContact(destination)
            showMainWindow()
        }))
        .environment(\.macNewChatReturn, newChatReturn)
        .onChange(of: path.wrappedValue, initial: true) { _, path in newChatReturn.follow(path) }
    }

    /// The first screen of a pane.
    @ViewBuilder
    private func root(of pane: MacSettingsPane, model: MessengerModel, path: Binding<[MainRoute]>) -> some View {
        switch pane {
        case .profile:
            MacRouteView(route: .myProfile, model: model, path: path, openConversation: open)
        case .appearance:
            MacRouteView(route: .appearance, model: model, path: path, openConversation: open)
        case .voiceNotes:
            MacRouteView(route: .voiceNotes, model: model, path: path, openConversation: open)
        case .notifications:
            MacRouteView(route: .notifications, model: model, path: path, openConversation: open)
        case .privacy:
            MacRouteView(route: .privacy, model: model, path: path, openConversation: open)
        case .identity:
            // The pane title above the board's identity row and groups (`identity` board).
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Text("Identity")
                        .magHopLargeTitle()
                        .accessibilityAddTraits(.isHeader)
                    IdentitySettingsSection(model: model, backUp: state.identityStore == nil ? nil : {
                        path.wrappedValue.append(.backup)
                    })
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .magHopScreenInsets(top: 12)
                .padding(.bottom, 24)
            }
            .background(MagHopSurface.background.ignoresSafeArea())
            .magHopNavigationTitle()
        case .connection:
            MacRouteView(route: .connection, model: model, path: path, openConversation: open, closePresentation: showMainWindow)
        case .activityLog:
            MacRouteView(route: .activityLog, model: model, path: path, openConversation: open)
        }
    }

    /// Opens a conversation in the main window, which comes forward (audit 02).
    private func open(_ destination: Data) {
        state.model?.requestConversation(destination)
        showMainWindow()
    }

    /// Brings the main conversation window forward, opening it when it was closed and
    /// restoring it when it was minimized.
    private func showMainWindow() {
        openWindow(id: "main")
        state.bringMainWindowForward()
    }
}

/// A Settings switch across the full row: the label leading, the switch on the trailing edge
/// (review 13 and 14), so a single setting never sizes its group to a checkbox. VoiceOver
/// reads one switch with the label and its value.
private struct MacSettingsSwitchStyle: ToggleStyle {
    /// The label, the flexible gap and the app's switch in its small size.
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .center, spacing: 10) {
            configuration.label
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityHidden(true)
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(MagHopSwitchStyle())
                .labelsHidden()
                .controlSize(.small)
        }
        .frame(minHeight: 27)
    }
}

/// The top of a Mac Settings screen led by a symbol (`.pref-hero` with `.pref-glyph` in
/// design/macos/prefs.css, `appLock` and `backup` boards): the accent symbol in a 56 pt circle
/// on the surface with a hairline, beside the 18 pt title and a 12 pt line under it. A result
/// (an import problem) tints the symbol with its tone instead of the accent.
struct MacSettingsHero: View {
    let systemImage: String
    let title: String
    let subtitle: String
    /// The symbol's tint; nil is the theme's accent.
    var tint: Color?

    /// The symbol circle and the two lines.
    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: systemImage)
                .font(.system(size: 24))
                .foregroundStyle(tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(MagHopThemedStyle.accent))
                .frame(width: 56, height: 56)
                .background(MagHopSurface.group, in: Circle())
                .overlay(Circle().strokeBorder(MagHopThemedStyle.groupStroke, lineWidth: 1))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(.system(size: 18, weight: .bold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(subtitle)
                    .font(.system(size: MagHopStyle.settingsNoteSize))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }
}

/// Gives the switches of a Mac sheet (Connection, Activity log, the log's review, a report) the
/// full-row style of the Settings panes.
struct MacSettingsSwitches: ViewModifier {
    /// Whether the style applies.
    let isOn: Bool

    /// The content with the style, or as it is.
    func body(content: Content) -> some View {
        if isOn {
            content.toggleStyle(MacSettingsSwitchStyle())
        } else {
            content
        }
    }
}

/// A pane in the Settings sidebar: a colored tile with the symbol, and the title.
private struct MacSettingsPaneRow: View {
    let pane: MacSettingsPane
    let isSelected: Bool
    let select: () -> Void

    @Environment(\.magHopTheme) private var theme
    @Environment(\.colorScheme) private var scheme

    /// The 23 pt tile and the title in a 36 pt row, on the selection fill when selected.
    var body: some View {
        Button(action: select) {
            HStack(spacing: 9) {
                Image(systemName: pane.systemImage)
                    .font(.system(size: 15))
                    .foregroundStyle(.white)
                    .frame(width: 23, height: 23)
                    .background(tint, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .accessibilityHidden(true)
                Text(pane.title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(minHeight: 36)
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .background(isSelected ? MacFill.selection(theme, scheme) : Color.clear, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// The tile color of each pane, the same in every scheme (design/macos/prefs.js).
    private var tint: Color {
        switch pane {
        case .profile: MagHopPalette.color(0x367BE4)
        case .appearance: MagHopPalette.color(0x8E5AE8)
        case .voiceNotes: MagHopPalette.color(0xEE6B27)
        case .notifications: MagHopPalette.color(0xE64054)
        case .privacy: MagHopPalette.color(0x24886D)
        case .identity: MagHopPalette.color(0x4B5CD3)
        case .connection: MagHopPalette.color(0x1986BD)
        case .activityLog: MagHopPalette.color(0x68788A)
        }
    }
}
#endif
