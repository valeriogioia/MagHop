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

    /// The panes beside the selected one.
    private func split(model: MessengerModel) -> some View {
        @Bindable var state = state
        return NavigationSplitView {
            // The kit's pane rows (MacSettingsPaneRow) with one opaque selection, not the
            // list's own highlight.
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Settings")
                        .font(.title2.weight(.bold))
                        .padding(.horizontal, 8)
                        .padding(.bottom, 8)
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
                .padding(.horizontal, 10)
                .padding(.top, 6)
            }
            .navigationTitle("Settings")
            .navigationSplitViewColumnWidth(min: 190, ideal: 200, max: 240)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            pane(state.settingsPane, model: model)
                .id(state.settingsPane)
        }
        .onChange(of: state.settingsPathRequest, initial: true) { _, request in
            guard let request else { return }
            state.settingsPathRequest = nil
            paths[state.settingsPane] = request
        }
    }

    /// One pane in its navigation stack.
    private func pane(_ pane: MacSettingsPane, model: MessengerModel) -> some View {
        let path = Binding(get: { paths[pane] ?? [] }, set: { paths[pane] = $0 })
        return NavigationStack(path: path) {
            root(of: pane, model: model, path: path)
                .macRouteDestinations(model: model, path: path, identityStore: state.identityStore, openConversation: open)
        }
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
            ScrollView {
                IdentitySettingsSection(model: model, backUp: state.identityStore == nil ? nil : {
                    path.wrappedValue.append(.backup)
                })
                .padding(20)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .background(MagHopSurface.background)
            .navigationTitle("Identity")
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

    /// Brings the main conversation window forward, restoring it when it was closed.
    private func showMainWindow() {
        openWindow(id: "main")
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
                    .font(.system(size: 13, weight: .semibold))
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

    /// The tile color of each pane.
    private var tint: Color {
        switch pane {
        case .profile: .blue
        case .appearance: .purple
        case .voiceNotes: .orange
        case .notifications: .red
        case .privacy: .green
        case .identity: .indigo
        case .connection: .teal
        case .activityLog: .gray
        }
    }
}
#endif
