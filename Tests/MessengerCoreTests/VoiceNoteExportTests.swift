// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

@Suite("Voice note export")
struct VoiceNoteExportTests {
    /// A voice note record of `size` bytes.
    private func note(
        size: Int = 12_000, usability: AttachmentUsability = .ready, isRemoved: Bool = false, mode: UInt8 = LXMFAudioMode.opusOgg
    ) -> StoredAttachment {
        StoredAttachment(kind: .audio, name: "Voice note.ogg", size: size, audioMode: mode, usability: usability, isRemoved: isRemoved)
    }

    @Test("An intact local recording or verified incoming note offers both actions")
    func intactIsAvailable() {
        #expect(VoiceNoteExport.isAvailable(note(), localByteCount: 12_000))
    }

    @Test("Partial bytes offer nothing")
    func partialIsUnavailable() {
        #expect(!VoiceNoteExport.isAvailable(note(), localByteCount: 5_200))
        #expect(!VoiceNoteExport.isAvailable(note(), localByteCount: 0))
        #expect(!VoiceNoteExport.isAvailable(note(), localByteCount: nil))
    }

    @Test("Removed audio offers nothing, even if a file is left")
    func removedIsUnavailable() {
        #expect(!VoiceNoteExport.isAvailable(note(isRemoved: true), localByteCount: 12_000))
    }

    @Test("A verified note in a format that cannot play keeps both actions")
    func unsupportedButVerifiedIsAvailable() {
        let codec2 = note(size: 2_400, usability: .unsupportedAudio, mode: LXMFAudioMode.codec2_2400)
        #expect(VoiceNoteExport.isAvailable(codec2, localByteCount: 2_400))
    }

    @Test("Only voice notes are exported this way")
    func otherKindsAreUnavailable() {
        let photo = StoredAttachment(kind: .image, name: "Photo.jpg", size: 10)
        let file = StoredAttachment(kind: .file, name: "a.txt", size: 10)
        #expect(!VoiceNoteExport.isAvailable(photo, localByteCount: 10))
        #expect(!VoiceNoteExport.isAvailable(file, localByteCount: 10))
    }

    @Test("The file name uses the message's local time with English month names")
    func fileName() throws {
        let zone = try #require(TimeZone(identifier: "Europe/Rome"))
        var components = DateComponents()
        components.year = 2026
        components.month = 12
        components.day = 17
        components.hour = 9
        components.minute = 37
        components.timeZone = zone
        let date = try #require(Calendar(identifier: .gregorian).date(from: components))
        #expect(VoiceNoteExport.suggestedFileName(sentAt: date, mode: LXMFAudioMode.opusOgg, timeZone: zone)
            == "Voice note – 17 Dec 2026 09.37.ogg")
        // 24-hour time and a single-digit day, whatever the device's region.
        let evening = date.addingTimeInterval(-16 * 86_400 + 11 * 3_600)
        #expect(VoiceNoteExport.suggestedFileName(sentAt: evening, mode: LXMFAudioMode.codec2_1200, timeZone: zone)
            == "Voice note – 1 Dec 2026 20.37.c2")
        // The time follows the given zone.
        let utc = try #require(TimeZone(identifier: "UTC"))
        #expect(VoiceNoteExport.suggestedFileName(sentAt: date, mode: LXMFAudioMode.opusOgg, timeZone: utc)
            == "Voice note – 17 Dec 2026 08.37.ogg")
    }

    @Test("A late note is named after its original send time, then its arrival, then a plain stem")
    func fileNameFallbacks() throws {
        let zone = try #require(TimeZone(identifier: "Europe/Rome"))
        var components = DateComponents(year: 2026, month: 12, day: 16, hour: 22, minute: 10)
        components.timeZone = zone
        let sent = try #require(Calendar(identifier: .gregorian).date(from: components))
        let arrived = sent.addingTimeInterval(11 * 3_600 + 29 * 60)
        let peer = Data(repeating: 0x11, count: 16)
        let late = StoredMessage(peer: peer, direction: .inbound, text: "", date: sent, senderDate: sent, receivedAt: arrived, route: .propagated)
        #expect(VoiceNoteExport.suggestedFileName(for: late, mode: LXMFAudioMode.opusOgg, timeZone: zone)
            == "Voice note – 16 Dec 2026 22.10.ogg")
        let unusable = StoredMessage(
            peer: peer, direction: .inbound, text: "", date: arrived, senderDate: Date(timeIntervalSince1970: 0),
            receivedAt: arrived, usesReceiveTime: true
        )
        #expect(VoiceNoteExport.suggestedFileName(for: unusable, mode: LXMFAudioMode.opusOgg, timeZone: zone)
            == "Voice note – 17 Dec 2026 09.39.ogg")
        let ours = StoredMessage(peer: peer, direction: .outbound, text: "", date: sent)
        #expect(VoiceNoteExport.suggestedFileName(for: ours, mode: LXMFAudioMode.codec2_2400, timeZone: zone)
            == "Voice note – 16 Dec 2026 22.10.c2")
        #expect(VoiceNoteExport.suggestedFileName(sentAt: nil, receivedAt: nil, mode: LXMFAudioMode.opusOgg) == "Voice note.ogg")
    }

    @Test("The extension and content type follow the audio mode")
    func extensionPerMode() {
        #expect(VoiceNoteExport.fileExtension(mode: LXMFAudioMode.opusOgg) == "ogg")
        #expect(VoiceNoteExport.mimeType(mode: LXMFAudioMode.opusOgg) == "audio/ogg")
        for mode in [LXMFAudioMode.codec2_450PWB, LXMFAudioMode.codec2_700C, LXMFAudioMode.codec2_3200] {
            #expect(VoiceNoteExport.fileExtension(mode: mode) == "c2")
        }
        for mode in [LXMFAudioMode.opusLBW, LXMFAudioMode.opusHQ, LXMFAudioMode.opusLossless] {
            #expect(VoiceNoteExport.fileExtension(mode: mode) == "opus")
        }
        #expect(VoiceNoteExport.fileExtension(mode: LXMFAudioMode.custom) == "bin")
        #expect(VoiceNoteExport.mimeType(mode: LXMFAudioMode.custom) == "application/octet-stream")
    }

    @Test("One temporary copy holds the original bytes and is removed afterwards")
    func temporaryCopyCleanup() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("VoiceNoteExportTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let staging = VoiceNoteExportStaging(folder: folder)
        let bytes = Data([0x4F, 0x67, 0x67, 0x53, 1, 2, 3])
        let first = try staging.stage(bytes, fileName: "Voice note – 17 Dec 2026 09.37.ogg")
        #expect(first.lastPathComponent == "Voice note – 17 Dec 2026 09.37.ogg")
        #expect(try Data(contentsOf: first) == bytes)

        // A second export replaces the first: only one copy exists.
        let second = try staging.stage(bytes, fileName: "Voice note – 17 Dec 2026 09.38.ogg")
        #expect(!FileManager.default.fileExists(atPath: first.path))
        #expect(FileManager.default.fileExists(atPath: second.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 1)

        staging.release()
        #expect(staging.current == nil)
        #expect(!FileManager.default.fileExists(atPath: second.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)

        // A copy left by an earlier launch is removed too.
        _ = try staging.stage(bytes, fileName: "x.ogg")
        VoiceNoteExportStaging(folder: folder).releaseAll()
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test("A copy handed over for sharing outlives the export, until the next start")
    func sharedCopyStays() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("VoiceNoteExportTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let staging = VoiceNoteExportStaging(folder: folder)
        let bytes = Data([0x4F, 0x67, 0x67, 0x53])
        let shared = try staging.stage(bytes, fileName: "shared.ogg")
        #expect(staging.handOver() == shared)
        #expect(staging.current == nil)

        // Neither the end of the export nor a later save touches it.
        staging.release()
        _ = try staging.stage(bytes, fileName: "saved.ogg")
        staging.release()
        #expect(try Data(contentsOf: shared) == bytes)
        #expect(staging.handOver() == nil)

        VoiceNoteExportStaging(folder: folder).releaseAll()
        #expect(!FileManager.default.fileExists(atPath: shared.path))
    }

    @Test("The notice is shown once per identity on this device")
    func noticeOncePerIdentity() throws {
        let suite = "VoiceNoteExportTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let notice = VoiceNoteExportNotice(defaults: defaults)
        let alice = Data(repeating: 0xA1, count: 16)
        let bob = Data(repeating: 0xB2, count: 16)
        #expect(notice.needsNotice(for: alice))
        #expect(notice.needsNotice(for: bob))
        notice.acknowledge(for: alice)
        #expect(!notice.needsNotice(for: alice))
        #expect(notice.needsNotice(for: bob))
        // It is kept across launches.
        #expect(!VoiceNoteExportNotice(defaults: defaults).needsNotice(for: alice))
    }
}
