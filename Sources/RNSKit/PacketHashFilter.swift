// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// The set of packet hashes already seen, used to drop a packet that arrives a second time,
/// for example through two servers.
///
/// Modelled on the packet hashlist of the reference (RNS 1.6.2, `RNS.Storage.PacketHashlist`
/// with `Transport.hashlist_maxsize`): two generations of hashes; when the current one holds
/// half of the capacity it becomes the previous one, and the old previous one is forgotten.
/// A hash is therefore remembered for at least `capacity / 2` later insertions.
///
/// The reference rotates by size only, which suits a node that runs for weeks. On a phone the
/// filter also rotates when the current generation is older than `generationLifetime`, so a
/// quiet app does not keep hashes forever; a hash stays known for at least one lifetime and at
/// most two.
///
/// The type does no I/O and reads no clock: pass the time to every call.
public struct PacketHashFilter: Sendable, Equatable {
    /// Default largest number of hashes remembered. The reference keeps up to 1,000,000; a
    /// phone with a few servers sees far fewer packets.
    public static let defaultCapacity = 16_384
    /// Default age after which the current generation is rotated.
    public static let defaultGenerationLifetime: TimeInterval = 30 * 60

    /// Largest number of hashes remembered across both generations.
    public let capacity: Int
    /// Age after which the current generation is rotated, or nil to rotate by size only.
    public let generationLifetime: TimeInterval?

    /// Hashes inserted since the last rotation.
    private var current: Set<Data> = []
    /// Hashes of the generation before.
    private var previous: Set<Data> = []
    /// When the current generation received its first hash.
    private var currentStartedAt: Date?

    /// Creates an empty filter.
    ///
    /// - Parameters:
    ///   - capacity: Largest number of hashes remembered; values below 2 are raised to 2.
    ///   - generationLifetime: Age after which the current generation is rotated, or nil to
    ///     rotate by size only, as the reference does.
    public init(capacity: Int = PacketHashFilter.defaultCapacity, generationLifetime: TimeInterval? = PacketHashFilter.defaultGenerationLifetime) {
        self.capacity = max(2, capacity)
        if let generationLifetime, generationLifetime.isFinite, generationLifetime > 0 {
            self.generationLifetime = generationLifetime
        } else {
            self.generationLifetime = nil
        }
    }

    /// Number of entries in both generations; a hash refreshed from the previous generation
    /// is counted in each, as in the reference, so this bounds the memory used.
    public var count: Int {
        current.count + previous.count
    }

    /// Whether `hash` was seen and not forgotten yet.
    public func contains(_ hash: Data) -> Bool {
        current.contains(hash) || previous.contains(hash)
    }

    /// Remembers `hash`, rotating the generations first when the current one is full or old.
    /// A hash known only in the previous generation is added to the current one, as the
    /// reference does, so a packet that keeps coming back stays filtered.
    ///
    /// - Returns: true when the hash was not known before.
    @discardableResult
    public mutating func insert(_ hash: Data, at now: Date) -> Bool {
        rotateIfNeeded(at: now)
        if current.contains(hash) {
            return false
        }
        let known = previous.contains(hash)
        if currentStartedAt == nil {
            currentStartedAt = now
        }
        current.insert(hash)
        return !known
    }

    /// Forgets `hash` in both generations (`PacketHashlist.discard`), so that the next copy is
    /// accepted again.
    public mutating func remove(_ hash: Data) {
        current.remove(hash)
        previous.remove(hash)
    }

    /// Forgets every hash.
    public mutating func removeAll() {
        current = []
        previous = []
        currentStartedAt = nil
    }

    /// Rotates the generations when the current one holds half of the capacity, or when it is
    /// older than the lifetime.
    public mutating func rotateIfNeeded(at now: Date) {
        let full = current.count >= capacity / 2
        var old = false
        if let generationLifetime, let started = currentStartedAt {
            old = now.timeIntervalSince(started) >= generationLifetime || now < started
        }
        guard full || old else { return }
        previous = current
        current = []
        currentStartedAt = nil
    }
}
