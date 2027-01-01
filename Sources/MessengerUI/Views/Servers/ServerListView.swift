// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// Settings → Servers: every server with its address, status, and active peers, and Add server.
///
/// No mockup yet: built from the Settings and Connection screens with the design system's
/// rows and status labels. Needs a design review.
///
/// Where a radio can be used it is TCP servers, and it may be empty (`empty-servers` boards of
/// design/radio).
struct ServerListView: View {
    @ViewState private var servers: ServersModel
    /// Whether the form of a new server is open from the empty list.
    @ViewState private var addsServer = false
    @Environment(\.magHopSettingsPane) private var settingsPane

    /// Creates the screen for the app model.
    init(model: MessengerModel) {
        _servers = ViewState(initialValue: ServersModel(model: model))
    }

    /// The screen, refreshed every few seconds for the active peer counts.
    var body: some View {
        TimelineView(.periodic(from: .now, by: 5)) { context in
            content(now: context.date)
        }
        .magHopNavigationTitle()
        .firstServerForm(isPresented: $addsServer, servers: servers)
    }

    /// The screen at a given time.
    @ViewBuilder private func content(now: Date) -> some View {
        if servers.servers.isEmpty { empty } else { list(now: now) }
    }

    /// The name of the screen, in the type of a Mac Settings pane there.
    @ViewBuilder private var title: some View {
        let text = Text(servers.model.radioSetup == nil ? "Servers" : "TCP servers")
        if settingsPane {
            text.magHopLargeTitle().accessibilityAddTraits(.isHeader)
        } else {
            text.font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
        }
    }

    /// No servers saved, with the one thing to do.
    private var empty: some View {
        ScrollView {
            VStack(spacing: 24) {
                title
                    .frame(maxWidth: .infinity, alignment: .leading)
                VStack(spacing: 8) {
                    Image(systemName: "server.rack")
                        .font(.system(size: settingsPane ? 24 : 30))
                        .foregroundStyle(MagHopThemedStyle.accent)
                        .accessibilityHidden(true)
                    Text("No servers saved")
                        .font(settingsPane ? .system(size: 15, weight: .bold) : .title3.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text("Add a TCP server to connect over the internet or a local network.")
                        .font(settingsPane ? .system(size: 12) : .subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 320)
                }
                .padding(.top, 8)
                addButton
            }
            .frame(maxWidth: .infinity)
            .magHopScreenInsets(top: 12)
            .padding(.bottom, 24)
        }
        .background(MagHopSurface.background.ignoresSafeArea())
    }

    /// Add server, as the main action of the empty list.
    @ViewBuilder private var addButton: some View {
        #if os(macOS)
        Button("Add server") { addsServer = true }
            .buttonStyle(.macPanel(.main))
        #else
        MagHopPrimaryButton(title: "Add server") { addsServer = true }
        #endif
    }

    /// The servers at a given time.
    private func list(now: Date) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MagHopStyle.groupGap) {
                VStack(alignment: .leading, spacing: 8) {
                    title
                    Text("MagHop uses every server that is on. More servers can reach more people.")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                RowGroup {
                    ServerReorderList(servers: servers) { server in
                        ServerRow(
                            server: server,
                            status: servers.status(of: server.id),
                            activePeerCount: servers.activePeerCount(on: server.id, now: now)
                        )
                    }
                }

                VStack(alignment: .leading, spacing: 7) {
                    RowGroup {
                        NavigationLink {
                            ServerFormView(servers: servers, mode: .add)
                                .clearOfDuoFold(.above)
                        } label: {
                            CardRow(systemImage: "plus.circle", title: "Add server", showsChevron: true)
                        }
                        .buttonStyle(.plain)
                    }
                    Text("A message that arrives through more than one server is shown once.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, MagHopStyle.screenInset)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .background(MagHopSurface.background.ignoresSafeArea())
    }
}

extension View {
    /// Pushes the form of the first server. It belongs to the whole screen and not to its button, which
    /// goes once the server is saved, while the form is still open.
    func firstServerForm(isPresented: Binding<Bool>, servers: ServersModel) -> some View {
        navigationDestination(isPresented: isPresented) {
            #if os(macOS)
            ServerFormView(servers: servers, mode: .add)
                .macPushedPane()
            #else
            ServerFormView(servers: servers, mode: .add)
                .clearOfDuoFold(.above)
            #endif
        }
    }
}
