// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import Observation
import SwiftUI

/// The peer of an open conversation as its screen shows it: the peer with its alias and the
/// title, which tells same-named peers apart. The model's peer list changes with every announce
/// heard from anyone, so a screen reading it directly re-renders many times a second on a busy
/// network. This object watches the list itself and changes, which re-renders its readers,
/// only when this destination's peer or title changes.
@MainActor
@Observable
final class ChatPeerPresentation {
    /// The peer with the local alias as its name.
    private(set) var peer: StoredPeer
    /// The conversation title (`MessengerModel.titleName(_:)`).
    private(set) var title: String

    @ObservationIgnored private let model: MessengerModel
    @ObservationIgnored private let destination: Data
    /// Whether the model is being watched.
    @ObservationIgnored private var isTracking = false

    /// Creates the presentation with the current peer and its alias, read without observing
    /// the peer list (a view builds this in its initializer); `startTracking()` then follows
    /// changes and adds the address digits when another peer shows the same name.
    init(model: MessengerModel, destination: Data) {
        self.model = model
        self.destination = destination
        var shown = model.peerWithoutObserving(destination) ?? StoredPeer(destination: destination)
        if let alias = ContactsModel.shared(for: model).contact(destination)?.alias {
            shown.displayName = alias
        }
        peer = shown
        title = Formatting.peerName(shown)
    }

    /// Starts following the model, once. Call it outside a view's body (from `task` or
    /// `onAppear`), so the body does not observe the peer list itself.
    func startTracking() {
        guard !isTracking else { return }
        isTracking = true
        refresh()
    }

    /// Reads the values again, watching what they depend on, and keeps the ones that changed.
    private func refresh() {
        let (peer, title) = withObservationTracking {
            (model.peerWithAlias(destination), model.titleName(destination))
        } onChange: { [weak self] in
            // Fires once, at the first change; later changes before the refresh are read by it.
            Task { @MainActor in self?.refresh() }
        }
        // Assigning an equal value would still notify the readers.
        if peer != self.peer { self.peer = peer }
        if title != self.title { self.title = title }
    }
}
