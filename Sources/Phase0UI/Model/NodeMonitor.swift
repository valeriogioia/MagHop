// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import Observation
import RNSKit

/// Owns the connection to a Reticulum node and keeps what was heard through it.
///
/// The monitor only listens: nothing is ever sent to the node.
@MainActor
@Observable
final class NodeMonitor {
    /// Where the connection stands.
    enum Phase: Equatable, Sendable {
        case idle
        case connecting
        case connected
    }

    /// The node address being edited or in use.
    var settings: NodeSettings
    /// Where the connection stands.
    private(set) var phase: Phase = .idle
    /// Counters of the packets received during the current connection.
    private(set) var counts = PacketCounts()
    /// One entry per destination, most recently heard first.
    private(set) var entries: [AnnounceEntry] = []
    /// Why the last attempt ended, or nil when it did not fail.
    private(set) var lastFailure: ConnectionFailure?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var interface: TCPClientInterface?
    @ObservationIgnored private var consumer: Task<Void, Never>?
    /// Identifies the current connection, so that events of an older one are ignored.
    @ObservationIgnored private var generation = 0

    /// Creates a monitor with the settings saved in `defaults`.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.settings = NodeSettings.load(from: defaults)
    }

    /// Starts listening to the node described by the settings.
    ///
    /// Does nothing when a connection is already open or the settings are not valid.
    func connect() {
        guard phase == .idle, settings.isValid, let port = settings.portNumber else { return }
        settings.save(to: defaults)
        lastFailure = nil
        counts = PacketCounts()
        entries = []
        phase = .connecting

        generation += 1
        let generation = generation
        let interface = TCPClientInterface(host: settings.trimmedHost, port: port)
        self.interface = interface
        consumer = Task { [weak self] in
            for await event in interface.start() {
                guard let self else {
                    interface.stop()
                    return
                }
                guard self.generation == generation else { return }
                self.handle(event)
            }
            self?.streamEnded(generation: generation)
        }
    }

    /// Closes the connection at the user's request, without reporting an error.
    func disconnect() {
        tearDown()
        lastFailure = nil
    }

    /// Returns the entry of a destination, or nil when it was never heard.
    func entry(for destinationHash: Data) -> AnnounceEntry? {
        entries.first { $0.id == destinationHash }
    }

    /// Records one frame received from the node.
    func receive(frame: Data, at date: Date = Date()) {
        counts.total += 1
        let packet: Packet
        do {
            packet = try Packet(raw: frame)
        } catch Packet.ParseError.ifacProtected {
            counts.ifacProtected += 1
            return
        } catch {
            counts.unparseable += 1
            return
        }

        switch packet.packetType {
        case .data:
            counts.data += 1
        case .announce:
            counts.announce += 1
            guard let announce = try? Announce(packet: packet) else {
                counts.malformedAnnounces += 1
                return
            }
            record(announce, at: date)
        case .linkRequest:
            counts.linkRequest += 1
        case .proof:
            counts.proof += 1
        }
    }

    /// Stores an announce and moves its destination to the top of the list.
    private func record(_ announce: Announce, at date: Date) {
        if let index = entries.firstIndex(where: { $0.id == announce.destinationHash }) {
            let entry = entries.remove(at: index).updated(with: announce, at: date)
            entries.insert(entry, at: 0)
        } else {
            entries.insert(AnnounceEntry(first: announce, at: date), at: 0)
        }
    }

    /// Applies one event of the current connection.
    private func handle(_ event: TCPClientInterface.Event) {
        switch event {
        case .frame(let frame):
            receive(frame: frame)
        case .state(.connecting):
            phase = .connecting
        case .state(.connected):
            phase = .connected
        case .state(.failed(let reason)):
            fail(reason: reason)
        case .state(.disconnected):
            fail(reason: phase == .connected ? "The node closed the connection" : nil)
        }
    }

    /// Handles a stream that finished without reporting why.
    private func streamEnded(generation: Int) {
        guard self.generation == generation, phase != .idle else { return }
        fail(reason: nil)
    }

    /// Closes the connection and keeps the reason to show on the connection screen.
    private func fail(reason: String?) {
        let message: String
        if phase == .connected {
            message = "The connection to the node was lost."
        } else {
            message = "The node didn't respond. Check the host and port."
        }
        let reason = reason?.trimmingCharacters(in: .whitespacesAndNewlines)
        lastFailure = ConnectionFailure(
            message: message,
            reason: reason?.isEmpty == false ? reason : nil
        )
        tearDown()
    }

    /// Stops consuming events and releases the connection.
    private func tearDown() {
        generation += 1
        consumer?.cancel()
        consumer = nil
        interface?.stop()
        interface = nil
        phase = .idle
    }
}
