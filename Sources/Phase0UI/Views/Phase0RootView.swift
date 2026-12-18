// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import RNSKit
import SwiftUI

/// Entry point of the Phase 0 screens: a listen-only view of a Reticulum node.
///
/// Shows the connection form until a node is connected, then the announces heard through it.
public struct Phase0RootView: View {
    @ViewState private var monitor = NodeMonitor()
    @ViewState private var path: [AnnounceRoute] = []
    @ViewState private var didAutoConnect = false

    /// Whether the connection to the saved node starts as soon as the view appears.
    private let autoConnect: Bool

    /// Creates the root view. The node address is read from the user defaults.
    ///
    /// - Parameter autoConnect: When true, the connection to the saved node starts as soon as
    ///   the view appears, without waiting for the user. Meant for automated runs.
    public init(autoConnect: Bool = false) {
        self.autoConnect = autoConnect
    }

    /// The navigation stack with the screen that matches the connection state.
    public var body: some View {
        NavigationStack(path: $path) {
            Group {
                if monitor.phase == .connected {
                    AnnounceListView(monitor: monitor)
                } else {
                    ConnectionView(monitor: monitor)
                }
            }
            .navigationDestination(for: AnnounceRoute.self) { route in
                AnnounceDetailView(monitor: monitor, destinationHash: route.destinationHash)
            }
        }
        .onChange(of: monitor.phase) { _, phase in
            // A dropped connection brings the user back to the connection screen.
            if phase != .connected {
                path.removeAll()
            }
        }
        .task {
            // Runs once per launch, so that a later disconnect is not undone.
            if autoConnect, !didAutoConnect {
                didAutoConnect = true
                monitor.connect()
            }
        }
    }
}
