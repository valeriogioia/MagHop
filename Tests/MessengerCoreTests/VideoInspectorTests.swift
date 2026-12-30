// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import AVFoundation
import Foundation
import ImageIO
import os
import Testing
@testable import MessengerCore

@Suite("Checking videos")
struct VideoInspectorTests {
    /// The bytes of a small clip with sound, captions and metadata.
    private func clip(_ folder: VideoTestFolder, _ name: String = "clip.mov") async throws -> [UInt8] {
        [UInt8](try Data(contentsOf: try await folder.sample(name, .init(
            duration: 1, width: 320, height: 180, captureDate: Date(timeIntervalSince1970: 1_717_230_030),
            captions: [.init("Hi", start: 0, end: 1)]
        ))))
    }

    /// Writes `bytes` under a name without an extension, as the attachment store does.
    private func stored(_ bytes: [UInt8], _ folder: VideoTestFolder) throws -> URL {
        let url = folder.url.appendingPathComponent(UUID().uuidString)
        try Data(bytes).write(to: url)
        return url
    }

    /// The offset of the first box of a type after `start`.
    private func offset(of type: String, in bytes: [UInt8], after start: Int = 0) throws -> Int {
        let range = try #require(Data(bytes).range(of: Data(type.utf8), in: start ..< bytes.count))
        return range.lowerBound - 4
    }

    @Test("Names suggest a video by their extension only")
    func candidates() {
        let inspector = VideoInspector()
        for name in ["a.mov", "B.MP4", "c.m4v", "d.3gp", "e.webm", "f.mkv"] { #expect(inspector.isCandidate(name: name)) }
        for name in ["a", "mov", "a.mov.exe", "a.m4a", "a.txt", ""] { #expect(!inspector.isCandidate(name: name)) }
    }

    @Test("A stored video without an extension is playable, and its facts are upright", arguments: ["clip.mov", "clip.mp4"])
    func playable(name: String) async throws {
        let folder = try VideoTestFolder()
        defer { folder.remove() }
        let clip = try await folder.sample(name, .init(duration: 2, rotation: 270, captions: [.init("Hi", start: 0, end: 1)]))
        let bytes = [UInt8](try Data(contentsOf: clip))
        let url = try stored(bytes, folder)
        let facts = try #require(await VideoInspector().inspect(url, name: name).facts)
        #expect(facts.geometry == PhotoGeometry(pixelWidth: 360, pixelHeight: 640))
        #expect(abs((facts.duration ?? 0) - 2) < 0.05)
        #expect(facts.hasAudio && facts.hasCaptions && facts.size == bytes.count)
        let poster = try #require(await VideoInspector().poster(of: url, name: name, at: 1, maximumPixelSize: 200))
        let size = try #require(PhotoGeometry.read(poster))
        #expect(size.pixelHeight <= 200 && size.pixelWidth < size.pixelHeight)
        // Times outside the clip give a picture too.
        for time in [-1, 99, Double.nan, .infinity] {
            #expect(await VideoInspector().poster(of: url, name: name, at: time, maximumPixelSize: 100) != nil)
        }
    }

    @Test("Bytes that are no movie are not a video, whatever the name says")
    func notVideos() async throws {
        let folder = try VideoTestFolder()
        defer { folder.remove() }
        let samples: [[UInt8]] = [
            [], [0], Array("ftyp".utf8), Array(repeating: 0, count: 4096), Array(repeating: 0xFF, count: 4096),
            Array("%PDF-1.7 a document with a name like a movie".utf8),
            // A box of its smallest size, and one that says it is larger than any file.
            [0, 0, 0, 8] + Array("ftyp".utf8), [0, 0, 0, 1] + Array("moov".utf8) + Array(repeating: 0xFF, count: 8),
            // A movie box without anything.
            [0, 0, 0, 8] + Array("moov".utf8),
        ]
        for bytes in samples {
            let url = try stored(bytes, folder)
            #expect(await VideoInspector().inspect(url, name: "Lake trail.mov") == .notVideo)
            #expect(await VideoInspector().poster(of: url, name: "Lake trail.mov", at: 0, maximumPixelSize: 100) == nil)
        }
        #expect(await VideoInspector().inspect(folder.url.appendingPathComponent("gone"), name: "a.mov") == .notVideo)
        #expect(await VideoInspector().inspect(folder.url, name: "a.mov") == .notVideo)
    }

    @Test("A sound file in the same container is not a video")
    func soundOnly() async throws {
        let folder = try VideoTestFolder()
        defer { folder.remove() }
        var bytes = try await clip(folder)
        let handler = try offset(of: "vide", in: bytes, after: try offset(of: "moov", in: bytes)) + 4
        bytes.replaceSubrange(handler ..< handler + 4, with: Array("soun".utf8))
        #expect(await VideoInspector().inspect(try stored(bytes, folder), name: "a.mov") == .notVideo)
    }

    @Test("Videos in containers no player opens are unsupported")
    func otherContainers() async throws {
        let folder = try VideoTestFolder()
        defer { folder.remove() }
        let start: [UInt8] = [0x1A, 0x45, 0xDF, 0xA3, 0x9F, 0x42, 0x86, 0x81, 1, 0x42, 0x82, 0x84]
        let webm = start + Array("webm".utf8) + Array(repeating: 0, count: 64)
        let avi = Array("RIFF".utf8) + [0, 1, 0, 0] + Array("AVI LIST".utf8) + Array(repeating: 0, count: 64)
        for bytes in [webm, avi] { #expect(await VideoInspector().inspect(try stored(bytes, folder), name: "a.webm") == .unsupported) }
    }

    @Test("A movie that names another file or address as its media is never opened")
    func references() async throws {
        let folder = try VideoTestFolder()
        defer { folder.remove() }
        var bytes = try await clip(folder)
        let entry = try offset(of: "dref", in: bytes, after: try offset(of: "moov", in: bytes)) + 16
        // Clears "the media is in this file".
        bytes[entry + 11] = 0
        #expect(try MovieFile(contentsOf: try stored(bytes, folder)).tracks[0].refersOutside)
        #expect(await VideoInspector().inspect(try stored(bytes, folder), name: "a.mov") == .unsupported)
    }

    @Test("A codec this device does not know is unsupported")
    func unknownCodec() async throws {
        let folder = try VideoTestFolder()
        defer { folder.remove() }
        var bytes = try await clip(folder)
        let movie = try offset(of: "moov", in: bytes)
        let codec = try offset(of: "avc1", in: bytes, after: movie) + 4
        bytes.replaceSubrange(codec ..< codec + 4, with: Array("zzz9".utf8))
        #expect(await VideoInspector().inspect(try stored(bytes, folder), name: "a.mov") == .unsupported)
    }

    @Test("The track that plays counts: one that is off before it changes nothing", arguments: ["zzz9", "avc1"])
    func firstTrackIsOff(codec: String) async throws {
        let folder = try VideoTestFolder()
        defer { folder.remove() }
        let bytes = try await clip(folder)
        let file = try MovieFile(contentsOf: try stored(bytes, folder))
        try #require(file.topLevel.last?.type == "moov")
        let video = try #require(file.tracks.first { $0.handler == "vide" })
        // A second picture track in front: off, turned by 90 degrees, and perhaps of an unknown codec.
        var track = Array(file.movie[video.box.range])
        let header = video.header.payload.lowerBound - video.box.range.lowerBound
        try #require(track[header] == 0)
        track[header + 3] = 0
        track.replaceSubrange(header + 12 ..< header + 16, with: [0, 0, 0, 99])
        let turned: [UInt32] = [0, 0x10000, 0, 0xFFFF_0000, 0, 0, 180 << 16, 0, 0x4000_0000]
        track.replaceSubrange(header + 40 ..< header + 76, with: turned.flatMap { withUnsafeBytes(of: $0.bigEndian) { Array($0) } })
        let name = try offset(of: "avc1", in: track) + 4
        track.replaceSubrange(name ..< name + 4, with: Array(codec.utf8))
        let content = Array(file.movie[8 ..< video.box.range.lowerBound]) + track + file.movie[video.box.range.lowerBound...]
        let size = withUnsafeBytes(of: UInt32(content.count + 8).bigEndian) { Array($0) }
        let url = try stored(Array(bytes.prefix(file.movieOffset)) + size + Array("moov".utf8) + content, folder)
        #expect(try MovieFile(contentsOf: url).tracks.count == file.tracks.count + 1)
        let facts = try #require(await VideoInspector().inspect(url, name: "a.mov").facts)
        #expect(facts.geometry == PhotoGeometry(pixelWidth: 320, pixelHeight: 180))
    }

    @Test("A check that is stopped says nothing about the file")
    func undecided() async throws {
        let folder = try VideoTestFolder()
        defer { folder.remove() }
        let url = try stored(try await clip(folder), folder)
        let job = Task {
            while !Task.isCancelled { await Task.yield() }
            return await VideoInspector().inspect(url, name: "a.mov")
        }
        job.cancel()
        #expect(await job.value == .undecided)
        for code in [-11_818, -11_819, -11_839, -11_847] {
            #expect(VideoInspector.verdict(after: NSError(domain: AVFoundationErrorDomain, code: code)) == .undecided)
        }
        #expect(VideoInspector.verdict(after: NSError(domain: AVFoundationErrorDomain, code: -11_829)) == .unsupported)
        // A file that is there but cannot be read now.
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: url.path)
        #expect(await VideoInspector().inspect(url, name: "a.mov") == .undecided)
    }

    @Test("A clip cut off anywhere is not playable and does not end the app")
    func truncated() async throws {
        let folder = try VideoTestFolder()
        defer { folder.remove() }
        let bytes = try await clip(folder)
        for share in [0.001, 0.1, 0.5, 0.9, 0.97, 0.995] {
            let url = try stored(Array(bytes.prefix(Int(Double(bytes.count) * share))), folder)
            #expect(await VideoInspector().inspect(url, name: "a.mov").facts == nil)
        }
    }

    @Test("Lengths and counts that lie are found before the file is opened")
    func lyingTables() async throws {
        let folder = try VideoTestFolder()
        defer { folder.remove() }
        let bytes = try await clip(folder)
        let movie = try offset(of: "moov", in: bytes)
        for type in ["stts", "stsc", "stco", "stsz", "stss"] {
            var changed = bytes
            let count = try offset(of: type, in: bytes, after: movie) + (type == "stsz" ? 16 : 12)
            changed.replaceSubrange(count ..< count + 4, with: [0xFF, 0xFF, 0xFF, 0xF0])
            #expect(throws: MovieFile.Failure.damaged) { _ = try MovieFile(contentsOf: try stored(changed, folder)) }
        }
        // Media outside the file.
        var outside = bytes
        let first = try offset(of: "stco", in: bytes, after: movie) + 16
        outside.replaceSubrange(first ..< first + 4, with: [0x7F, 0xFF, 0xFF, 0xFF])
        #expect(throws: MovieFile.Failure.damaged) { _ = try MovieFile(contentsOf: try stored(outside, folder)) }
        // More tracks than any camera writes.
        let track: [UInt8] = [0, 0, 0, 8] + Array("trak".utf8)
        var content: [UInt8] = [0, 0, 0, 8] + Array("mvhd".utf8)
        for _ in 0 ... MovieFile.Limits.tracks { content += track }
        var many: [UInt8] = withUnsafeBytes(of: UInt32(8 + content.count).bigEndian) { Array($0) }
        many += Array("moov".utf8)
        many += content
        #expect(throws: MovieFile.Failure.tooComplex) { _ = try MovieFile(contentsOf: try stored(many, folder)) }
    }

    @Test("Changed bytes in the movie box never end the app")
    func randomDamage() async throws {
        let folder = try VideoTestFolder()
        defer { folder.remove() }
        let bytes = try await clip(folder)
        let movie = try offset(of: "moov", in: bytes)
        // The same changes in every run.
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        func next(_ limit: Int) -> Int {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return Int(state % UInt64(limit))
        }
        var opened = 0
        for _ in 0 ..< 400 {
            var changed = bytes
            for _ in 0 ... next(4) { changed[movie + next(bytes.count - movie)] = UInt8(next(256)) }
            let url = try stored(changed, folder)
            if (try? MovieFile(contentsOf: url)) != nil { opened += 1 }
            try FileManager.default.removeItem(at: url)
        }
        #expect(opened > 0 && opened < 400)
        for _ in 0 ..< 25 {
            var changed = bytes
            for _ in 0 ... next(4) { changed[movie + next(bytes.count - movie)] = UInt8(next(256)) }
            let url = try stored(changed, folder)
            _ = await VideoInspector().inspect(url, name: "a.mov")
            _ = await VideoInspector().poster(of: url, name: "a.mov", at: 0, maximumPixelSize: 100)
        }
    }

    @Test("Work that takes too long, or whose task is cancelled, gives nothing in time")
    func timeLimit() async {
        #expect(await withTimeLimit(seconds: 60) { 7 } == 7)
        // Each work goes on until the test opens its gate, after the result is there: whoever waited
        // for the work would find the gate given up. No time is measured, so a loaded machine changes
        // nothing.
        let ignoring = WorkGate()
        // Ignores its cancellation, as a system framework may.
        #expect(await withTimeLimit(seconds: 0.1) { await ignoring.waitAside(); return 1 } == nil)
        #expect(ignoring.open(), "the result came before the end of the work")
        // Work that blocks its thread, more of it than there are cores, leaves the others running.
        let blocking = WorkGate()
        await withTaskGroup(of: Int?.self) { group in
            for _ in 0 ..< 3 * ProcessInfo.processInfo.activeProcessorCount {
                group.addTask { await withTimeLimit(seconds: 0.1) { blocking.wait(); return 1 } }
            }
            for await result in group { #expect(result == nil) }
        }
        #expect(blocking.open(), "the results came before the end of the work")
        // The end of the task counts at once, long before the limit.
        let cancelled = WorkGate()
        let job = Task { await withTimeLimit(seconds: 3600) { await cancelled.waitAside(); return 1 } }
        #expect(await eventually { cancelled.isReached })
        job.cancel()
        #expect(await job.value == nil)
        #expect(cancelled.open(), "the result came before the end of the work")
    }
}

/// Holds the work of a test until the test lets it go on.
private final class WorkGate: Sendable {
    /// What happened at the gate.
    private struct State {
        var isReached = false
        var isOpen = false
        var isGivenUp = false
    }

    private let condition = NSCondition()
    private let state = OSAllocatedUnfairLock(initialState: State())

    /// Whether work waits, or waited, at the gate.
    var isReached: Bool { state.withLock { $0.isReached } }

    /// Blocks the thread until the gate opens. Gives up after two minutes, for all work at the gate
    /// at once, so that work nobody releases ends too.
    func wait() {
        let giveUp = Date().addingTimeInterval(120)
        condition.lock()
        defer { condition.unlock() }
        state.withLock { $0.isReached = true }
        while !state.withLock({ $0.isOpen || $0.isGivenUp }) {
            guard condition.wait(until: giveUp) else {
                state.withLock { $0.isGivenUp = true }
                condition.broadcast()
                return
            }
        }
    }

    /// Waits as `wait()` does, on a thread of its own.
    func waitAside() async {
        await withCheckedContinuation { done in
            Thread.detachNewThread {
                self.wait()
                done.resume()
            }
        }
    }

    /// Lets the work go on. Returns false when some of it gave up before.
    func open() -> Bool {
        condition.lock()
        defer { condition.unlock() }
        state.withLock { $0.isOpen = true }
        condition.broadcast()
        return !state.withLock { $0.isGivenUp }
    }
}
