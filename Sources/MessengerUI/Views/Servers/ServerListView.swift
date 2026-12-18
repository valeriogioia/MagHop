// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import SwiftUI

/// Settings → Servers: every server with its address, status, and active peers, and Add server.
///
/// No mockup yet: built from the Settings and Connection screens with the design system's
/// rows and status labels. Needs a design review.
struct ServerListView: View {
    @ViewState private var servers: ServersModel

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
    }

    /// The screen at a given time.
    private func content(now: Date) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MagHopStyle.groupGap) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Servers")
                        .font(.largeTitle.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text("MagHop uses every server that is on. More servers can reach more people.")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                RowGroup {
                    ForEach(Array(servers.servers.enumerated()), id: \.element.id) { index, server in
                        if index > 0 {
                            Divider().padding(.leading, 56)
                        }
                        NavigationLink {
                            ServerDetailView(servers: servers, serverID: server.id)
                        } label: {
                            ServerRow(
                                server: server,
                                status: servers.status(of: server.id),
                                activePeerCount: servers.activePeerCount(on: server.id, now: now)
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Shows the server's details")
                    }
                }

                VStack(alignment: .leading, spacing: 7) {
                    RowGroup {
                        NavigationLink {
                            ServerFormView(servers: servers, mode: .add)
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
