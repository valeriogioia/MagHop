// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// The messages that wait for their sender's key (`MessageAwaitingKey`), saved so that their
/// signature is still checked after a relaunch, for up to seven days.
///
/// Each message is one file, `awaiting-key/<message hash>.json`, in the store directory, so a new
/// message writes one small file and a checked one deletes one, instead of rewriting up to
/// `MessageAwaitingKey.byteCapacity` bytes. The files follow the rules of the other store files:
/// written atomically with the same file protection, and under the store directory, so the
/// device backup setting (`DeviceBackupLocations`) and the removal of the identity cover them.
///
/// The bytes come from strangers: every file is checked when it is read (name, size, fields,
/// the packed message unpacks to the same hash and source, not expired), and a file that fails
/// is deleted rather than moved aside. The limits of the engine apply: at most
/// `MessageAwaitingKey.capacity` messages and `MessageAwaitingKey.byteCapacity` bytes, the
/// oldest dropped first, each kept at most `MessageAwaitingKey.lifetime`.
extension MessengerStore {
    /// The directory of the saved messages.
    var awaitingKeyDirectory: URL {
        directory.appendingPathComponent("awaiting-key", isDirectory: true)
    }

    /// The file of one saved message.
    func awaitingKeyFile(_ messageHash: Data) -> URL {
        awaitingKeyDirectory.appendingPathComponent("\(messageHash.hex).json")
    }

    /// The saved messages still inside their lifetime at `now`, oldest first. Expired ones are
    /// dropped (and deleted with the next `flush()`).
    public func messagesAwaitingKey(at now: Date = Date()) -> [MessageAwaitingKey] {
        let expired = awaitingKey.values.filter { !$0.isPlausible(at: now) }.map(\.messageHash)
        removeAwaitingKey(expired)
        return awaitingKey.values.sorted { $0.receivedAt < $1.receivedAt }
    }

    /// Applies a change the engine reported (`MessengerEvent.messagesAwaitingKey`): saves the
    /// new messages, forgets those that no longer wait, and keeps the limits. Messages from
    /// `refusing` sources (blocked) are not saved.
    public func applyAwaitingKeyChange(
        _ change: MessagesAwaitingKeyChange,
        at now: Date = Date(),
        refusing: (Data) -> Bool = { _ in false }
    ) {
        removeAwaitingKey(change.removed)
        for message in change.added where message.isPlausible(at: now) && !refusing(message.source) {
            awaitingKey[message.messageHash] = message
            awaitingKeyDeletes.remove(message.messageHash)
            awaitingKeyWrites.insert(message.messageHash)
        }
        boundAwaitingKey()
    }

    /// Forgets the saved messages from `source` (a blocked sender, a deleted chat). Their files
    /// are deleted with the next `flush()`.
    public func removeMessagesAwaitingKey(from source: Data) {
        removeAwaitingKey(awaitingKey.values.filter { $0.source == source }.map(\.messageHash))
    }

    /// Forgets the saved messages with these hashes.
    func removeAwaitingKey(_ hashes: [Data]) {
        for hash in hashes {
            let saved = awaitingKey.removeValue(forKey: hash) != nil
            guard saved || awaitingKeyWrites.contains(hash) else { continue }
            awaitingKeyWrites.remove(hash)
            awaitingKeyDeletes.insert(hash)
        }
    }

    /// Drops the oldest saved messages beyond the count and byte limits.
    func boundAwaitingKey() {
        let bounded = MessageAwaitingKey.bounded(Array(awaitingKey.values))
        removeAwaitingKey(bounded.dropped)
    }

    /// Writes the new saved messages and deletes the forgotten ones. Entries that fail stay
    /// pending for the next flush.
    func flushAwaitingKey() throws {
        var firstError: Error?
        for hash in awaitingKeyDeletes {
            let file = awaitingKeyFile(hash)
            do {
                if FileManager.default.fileExists(atPath: file.path) {
                    try FileManager.default.removeItem(at: file)
                }
                awaitingKeyDeletes.remove(hash)
            } catch {
                firstError = firstError ?? error
            }
        }
        if !awaitingKeyWrites.isEmpty {
            do {
                try FileManager.default.createDirectory(at: awaitingKeyDirectory, withIntermediateDirectories: true)
            } catch {
                throw firstError ?? error
            }
        }
        for hash in awaitingKeyWrites {
            guard let message = awaitingKey[hash] else {
                awaitingKeyWrites.remove(hash)
                continue
            }
            do {
                try Self.save(message, to: awaitingKeyFile(hash))
                awaitingKeyWrites.remove(hash)
            } catch {
                firstError = firstError ?? error
            }
        }
        if let firstError {
            throw firstError
        }
    }

    /// Reads the saved messages, deleting every file that is not a valid, unexpired message,
    /// then keeps the limits.
    func loadAwaitingKey(now: Date) {
        let fileManager = FileManager.default
        let files = (try? fileManager.contentsOfDirectory(
            at: awaitingKeyDirectory, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]
        )) ?? []
        // Base64 grows the bytes by a third; the JSON fields add a little.
        let largestFile = MessageAwaitingKey.maximumSize / 3 * 4 + 4096
        for file in files {
            guard let message = Self.validAwaitingKey(file, largestFile: largestFile, now: now) else {
                try? fileManager.removeItem(at: file)
                continue
            }
            awaitingKey[message.messageHash] = message
        }
        boundAwaitingKey()
    }

    /// The message saved in `file`, or nil when the file is not a valid, unexpired saved message.
    static func validAwaitingKey(_ file: URL, largestFile: Int, now: Date) -> MessageAwaitingKey? {
        guard file.pathExtension == "json",
              let hash = Data(hex: file.deletingPathExtension().lastPathComponent),
              hash.count == MessageAwaitingKey.hashLength,
              let values = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
              values.isRegularFile == true, let size = values.fileSize, size <= largestFile,
              let data = try? Data(contentsOf: file),
              var message = try? awaitingKeyDecoder.decode(MessageAwaitingKey.self, from: data),
              message.messageHash == hash,
              // A time far in the future (a clock that moved back) would never expire.
              message.receivedAt <= now.addingTimeInterval(86_400),
              message.isPlausible(at: now),
              let unpacked = try? LXMFMessage.unpack(message.packed),
              unpacked.hash == message.messageHash, unpacked.sourceHash == message.source else { return nil }
        message.receivedAt = min(message.receivedAt, now)
        return message
    }

    /// A JSON decoder with the store's encodings.
    private static var awaitingKeyDecoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        decoder.dataDecodingStrategy = .base64
        return decoder
    }
}
