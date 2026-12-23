// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// The copies that wait for the MagHop inbox (`RelayCopy`), one file each,
/// `relay-copies/<message id>.json`, under the rules of the other store files: written atomically
/// with the same file protection, and under the store directory, so the device backup setting and
/// the removal of the identity cover them. A copy is worth keeping only while its message is
/// "Stored for delivery".
extension MessengerStore {
    /// The directory of the saved copies.
    var relayCopiesDirectory: URL {
        directory.appendingPathComponent("relay-copies", isDirectory: true)
    }

    /// The file of one saved copy.
    func relayCopyFile(_ id: UUID) -> URL {
        relayCopiesDirectory.appendingPathComponent("\(id.uuidString).json")
    }

    /// Whether the message `id` still waits for its recipient on a relay.
    private func awaitsDelivery(_ id: UUID) -> Bool {
        if case .storedForDelivery? = outboundMessage(id: id)?.delivery { return true }
        return false
    }

    /// The saved copies still wanted at `now`, oldest first. The others are dropped: expired, or
    /// their message was delivered or deleted.
    public func relayCopies(at now: Date = Date()) -> [RelayCopy] {
        removeRelayCopies(relayCopyRecords.values.filter { !$0.isPlausible(at: now) || !awaitsDelivery($0.id) }.map(\.id))
        return relayCopyRecords.values.sorted { $0.storedAt < $1.storedAt }
    }

    /// Applies a change the engine reported (`MessengerEvent.relayCopies`).
    public func applyRelayCopiesChange(_ change: RelayCopiesChange, at now: Date = Date()) {
        removeRelayCopies(change.removed)
        for copy in change.saved where copy.isPlausible(at: now) && awaitsDelivery(copy.id) {
            relayCopyRecords[copy.id] = copy
            relayCopyDeletes.remove(copy.id)
            relayCopyWrites.insert(copy.id)
        }
        removeRelayCopies(RelayCopy.dropped(from: relayCopyRecords.values))
    }

    /// Forgets the saved copies of these messages; their files go with the next `flush()`.
    func removeRelayCopies(_ ids: [UUID]) {
        for id in ids where relayCopyRecords.removeValue(forKey: id) != nil {
            relayCopyWrites.remove(id)
            relayCopyDeletes.insert(id)
        }
    }

    /// Writes the new copies and deletes the forgotten ones. What fails stays pending.
    func flushRelayCopies() throws {
        var firstError: Error?
        for id in relayCopyDeletes {
            let file = relayCopyFile(id)
            do {
                if FileManager.default.fileExists(atPath: file.path) {
                    try FileManager.default.removeItem(at: file)
                }
                relayCopyDeletes.remove(id)
            } catch {
                firstError = firstError ?? error
            }
        }
        for id in relayCopyWrites {
            do {
                if let copy = relayCopyRecords[id] {
                    try FileManager.default.createDirectory(at: relayCopiesDirectory, withIntermediateDirectories: true)
                    try Self.save(copy, to: relayCopyFile(id))
                }
                relayCopyWrites.remove(id)
            } catch {
                firstError = firstError ?? error
            }
        }
        if let firstError {
            throw firstError
        }
    }

    /// Reads the saved copies, deleting every file that is not a valid, wanted one. Call it after
    /// the conversations are read.
    func loadRelayCopies(now: Date) {
        let fileManager = FileManager.default
        let files = (try? fileManager.contentsOfDirectory(at: relayCopiesDirectory, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        decoder.dataDecodingStrategy = .base64
        // Base64 grows the bytes by a third; the JSON fields add a little.
        let largestFile = RelayCopy.maximumSize / 3 * 4 + 4096
        for file in files {
            guard let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= largestFile,
                  let data = try? Data(contentsOf: file), let copy = try? decoder.decode(RelayCopy.self, from: data),
                  file.lastPathComponent == relayCopyFile(copy.id).lastPathComponent,
                  copy.isPlausible(at: now), awaitsDelivery(copy.id) else {
                try? fileManager.removeItem(at: file)
                continue
            }
            relayCopyRecords[copy.id] = copy
        }
        removeRelayCopies(RelayCopy.dropped(from: relayCopyRecords.values))
    }
}
