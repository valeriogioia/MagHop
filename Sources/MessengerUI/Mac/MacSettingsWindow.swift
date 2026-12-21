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
            if AppLockEnvironment.controller(options: state.options).isLocked {
                AppLockCover()
            }
        }
        .magHopAppearance()
    }

    /// The panes beside the selected one.
    private func split(model: MessengerModel) -> some View {
        @Bindable var state = state
        return NavigationSplitView {
            List(selection: Binding(get: { state.settingsPane }, set: { state.settingsPane = $0 ?? .profile })) {
                Section {
                    MacSettingsPaneRow(pane: .profile).tag(MacSettingsPane.profile)
                } header: {
                    Text("Settings")
                        .font(.title2.weight(.bold))
                        .foregroundStyle(.primary)
                        .padding(.bottom, 6)
                }
                Section {
                    ForEach([MacSettingsPane.appearance, .voiceNotes, .notifications, .privacy, .identity]) { pane in
                        MacSettingsPaneRow(pane: pane).tag(pane)
                    }
                }
                Section {
                    ForEach([MacSettingsPane.connection, .activityLog]) { pane in
                        MacSettingsPaneRow(pane: pane).tag(pane)
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationTitle("Settings")
            .navigationSplitViewColumnWidth(min: 190, ideal: 200, max: 240)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            pane(state.settingsPane, model: model)
                .id(state.settingsPane)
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
            MacRouteView(route: .connection, model: model, path: path, openConversation: open)
        case .activityLog:
            MacRouteView(route: .activityLog, model: model, path: path, openConversation: open)
        }
    }

    /// Opens a conversation in the main window.
    private func open(_ destination: Data) {
        state.model?.requestConversation(destination)
    }
}

/// A pane in the Settings sidebar: a colored tile with the symbol, and the title.
private struct MacSettingsPaneRow: View {
    let pane: MacSettingsPane

    /// The tile and the title.
    var body: some View {
        Label {
            Text(pane.title)
        } icon: {
            Image(systemName: pane.systemImage)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(tint, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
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
