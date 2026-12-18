// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// An engine that applies the local block list itself, before it accepts incoming data.
///
/// The engine drops every message, attachment, voice note, delivery receipt, profile and status
/// message from a blocked `lxmf.delivery` destination on every route, before it proves the
/// packet or reports anything: single packets get no delivery proof, link packets and resources
/// get no proof, and propagation node downloads are dropped after opening (they still count as
/// downloaded, so the node may delete them). The list is never sent on the network.
///
/// The app hands the list over before `start` and after every change. The app model filters the
/// engine's events again, so an engine without this protocol (or a late event) is still safe.
public protocol BlockFiltering: MessengerEngine {
    /// Replaces the blocked destinations (16 bytes each).
    func setBlockedDestinations(_ destinations: Set<Data>) async
}

extension LXMFMessengerEngine: BlockFiltering {
    /// Replaces the blocked destinations. See `BlockFiltering`.
    public func setBlockedDestinations(_ destinations: Set<Data>) async {
        await core.setBlockedSources(destinations)
    }
}

#if DEBUG
extension MockMessengerEngine: BlockFiltering {
    /// Records the blocked destinations. The mock emits only what it is given, so the app
    /// model's own filter is what tests of the mock exercise.
    public func setBlockedDestinations(_ destinations: Set<Data>) async {
        record(.setBlockedDestinations(destinations))
    }
}
#endif
