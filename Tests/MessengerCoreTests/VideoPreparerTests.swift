// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import AVFoundation
import Foundation
import Testing
import os
@testable import MessengerCore

@Suite("Preparing videos")
struct VideoPreparerTests {
    /// A clip whose picture and rate make Small compress it.
    static let large = SampleVideo.Options(
        duration: 3, width: 1920, height: 1080, captureDate: Date(timeIntervalSince1970: 1_717_230_030),
        place: .init(latitude: 45, longitude: 7), captions: [.init("The bridge", start: 0.5, end: 1.5), .init("The lake", start: 2, end: 2.8)],
        hasTimedMetadata: true, bitRate: 12_000_000
    )

    /// The files below a folder.
    private func files(in folder: URL) -> [String] {
        ((try? FileManager.default.subpathsOfDirectory(atPath: folder.path)) ?? []).filter { !($0 as NSString).pathExtension.isEmpty }
    }

    @Test("The working copy is private, checked and named safely; discarding removes everything")
    func importing() async throws {
        let folder = try VideoTestFolder()
        defer { folder.remove() }
        let work = folder.url.appendingPathComponent("work")
        let preparer = VideoPreparer(directory: work)
        let original = try await folder.sample("a.mov", .init(duration: 1, rotation: 90, captions: [.init("Hi", start: 0, end: 1)]))
        let bytes = try Data(contentsOf: original)
        let source = try await preparer.importVideo(from: original, name: "../Lake\u{202E}\ntrail.MOV")
        #expect(source.name == "_Lake_ trail.MOV")
        #expect(source.facts.geometry == PhotoGeometry(pixelWidth: 360, pixelHeight: 640))
        #expect(source.facts.hasAudio && source.facts.hasCaptions && source.facts.size == bytes.count)
        #expect(try Data(contentsOf: source.url) == bytes)
        #expect(source.url.path.hasPrefix(work.path))
        // The picked file can go: the copy is on its own.
        try FileManager.default.removeItem(at: original)
        let same = try await preparer.prepare(.init(source: source, quality: .original)) { _ in }
        #expect(try Data(contentsOf: same.url) == bytes)
        await preparer.discard(source)
        #expect(files(in: work).isEmpty)
    }

    @Test("Another kind of file, or a damaged one, is refused and leaves no copy")
    func refused() async throws {
        let folder = try VideoTestFolder()
        defer { folder.remove() }
        let work = folder.url.appendingPathComponent("work")
        let preparer = VideoPreparer(directory: work)
        let text = folder.url.appendingPathComponent("notes.mov")
        try Data("Not a movie at all, only a name that says so.".utf8).write(to: text)
        await #expect(throws: VideoPreparationError.unreadable) { _ = try await preparer.importVideo(from: text, name: "notes.mov") }
        let missing = folder.url.appendingPathComponent("missing.mov")
        await #expect(throws: VideoPreparationError.unreadable) { _ = try await preparer.importVideo(from: missing, name: "missing.mov") }
        #expect(files(in: work).isEmpty)
    }

    @Test("Small fits 720p, is upright and keeps date, place, camera, captions and timed values", arguments: ["clip.mov", "clip.mp4"])
    func small(name: String) async throws {
        let folder = try VideoTestFolder()
        defer { folder.remove() }
        let preparer = VideoPreparer(directory: folder.url.appendingPathComponent("work"))
        var options = Self.large
        options.rotation = 90
        options.hasTimedMetadata = name.hasSuffix("mov")
        let source = try await preparer.importVideo(from: try await folder.sample(name, options), name: name)
        let shares = OSAllocatedUnfairLock(initialState: [Double]())
        let result = try await preparer.prepare(.init(source: source, quality: .small)) { share in shares.withLock { $0.append(share) } }
        #expect(result.name == name)
        #expect(result.facts.geometry == PhotoGeometry(pixelWidth: 720, pixelHeight: 1280))
        #expect(result.facts.hasAudio && result.facts.hasCaptions)
        #expect(abs((result.facts.duration ?? 0) - 3) < 0.05)
        let reported = shares.withLock { $0 }
        #expect(reported == reported.sorted() && reported.last == 1 && reported.count > 3)
        try expectSameMetadata(result.url, source.url)
        #expect(try MovieFile(contentsOf: result.url).tracks.first?.formats == ["avc1"])
    }

    @Test("A shortened clip keeps the captions of its part at their time", arguments: [PhotoQuality.small, .original])
    func shortened(quality: PhotoQuality) async throws {
        let folder = try VideoTestFolder()
        defer { folder.remove() }
        let preparer = VideoPreparer(directory: folder.url.appendingPathComponent("work"))
        let source = try await preparer.importVideo(from: try await folder.sample("clip.mov", Self.large), name: "clip.mov")
        // The start is inside a caption and 1.7 ms before a frame.
        let result = try await preparer.prepare(.init(source: source, range: .init(start: 1.1317, end: 2.5), quality: quality)) { _ in }
        #expect(abs((result.facts.duration ?? 0) - 1.3683) < 0.02)
        try expectSameMetadata(result.url, source.url)
        let captions = try await captions(in: result.url)
        #expect(captions.map(\.text) == ["The bridge", "The lake"])
        for (caption, expected) in zip(captions, [(0.0, 0.3683), (0.8683, 1.3683)]) {
            #expect(abs(caption.start - expected.0) < 0.01 && abs(caption.end - expected.1) < 0.01)
        }
    }

    @Test("A clip that is small already stays as it is, unless it is shortened")
    func unchanged() async throws {
        let folder = try VideoTestFolder()
        defer { folder.remove() }
        let preparer = VideoPreparer(directory: folder.url.appendingPathComponent("work"))
        let source = try await preparer.importVideo(from: try await folder.sample("clip.mov", .init(duration: 2, bitRate: 300_000)), name: "clip.mov")
        #expect(try await preparer.prepare(.init(source: source, quality: .small)) { _ in }.url == source.url)
        // A range over everything is no range.
        let whole = VideoPreparationRequest(source: source, range: .init(start: 0, end: 2), quality: .original)
        #expect(try await preparer.prepare(whole) { _ in }.url == source.url)
        let part = VideoPreparationRequest(source: source, range: .init(start: 0.5, end: 1.5), quality: .small)
        #expect(try await preparer.prepare(part) { _ in }.url != source.url)
    }

    @Test("Cancelling throws, reports nothing more and leaves only the working copy")
    func cancelled() async throws {
        let folder = try VideoTestFolder()
        defer { folder.remove() }
        let work = folder.url.appendingPathComponent("work")
        let preparer = VideoPreparer(directory: work)
        let source = try await preparer.importVideo(from: try await folder.sample("clip.mov", Self.large), name: "clip.mov")
        let count = OSAllocatedUnfairLock(initialState: 0)
        let (started, start) = AsyncStream.makeStream(of: Void.self)
        let job = Task {
            try await preparer.prepare(.init(source: source, quality: .small)) { _ in
                count.withLock { $0 += 1 }
                start.yield()
            }
        }
        for await _ in started { break }
        job.cancel()
        await #expect(throws: CancellationError.self) { _ = try await job.value }
        let reports = count.withLock { $0 }
        #expect(files(in: work).count == 1)
        try await Task.sleep(for: .milliseconds(200))
        #expect(count.withLock { $0 } == reports)
        // The same video can be prepared again.
        #expect(try await preparer.prepare(.init(source: source, quality: .small)) { _ in }.facts.size > 0)
    }

    /// Holds every read of a track from the `free`th on, until it is opened.
    private final class HeldReader: Sendable {
        private let count = OSAllocatedUnfairLock(initialState: 0)
        private let gate = DispatchSemaphore(value: 0)
        private let free: Int
        /// How many reads are held.
        var held: Int { count.withLock { max(0, $0 - free) } }

        /// Creates a reader that delivers `free` times.
        init(free: Int) { self.free = free }

        /// Blocks the thread, as the system does.
        func read() {
            if count.withLock({ $0 += 1; return $0 }) > free { gate.wait() }
        }

        /// Waits until a read is held. The preparation first waits in the queue for those of other
        /// tests, which takes long on a loaded machine; the five minutes only end a test that hangs.
        func waitUntilHeld() async throws {
            let giveUp = Date().addingTimeInterval(300)
            while held == 0, Date() < giveUp { try await Task.sleep(for: .milliseconds(5)) }
            try #require(held > 0)
        }

        /// Lets the held reads go on, so that their threads end.
        func open() {
            for _ in 0 ..< 100 { gate.signal() }
        }
    }

    @Test("A reader that never delivers ends as a failure to try again, and the next video is prepared", arguments: [0, 7])
    func stuckReader(free: Int) async throws {
        let folder = try VideoTestFolder()
        defer { folder.remove() }
        let work = folder.url.appendingPathComponent("work")
        let reader = HeldReader(free: free)
        defer { reader.open() }
        let stuck = VideoPreparer(directory: work, stallLimit: 1, willRead: reader.read)
        let source = try await stuck.importVideo(from: try await folder.sample("clip.mov", Self.large), name: "clip.mov")
        let request = VideoPreparationRequest(source: source, quality: .small)
        // The next one waits in the queue already.
        let first = Task { try await stuck.prepare(request) { _ in } }
        try await reader.waitUntilHeld()
        let next = Task { try await VideoPreparer(directory: work).prepare(request) { _ in } }
        let error = await #expect(throws: VideoPreparationError.self) { try await first.value }
        #expect(error == .interrupted && error?.isFinal == false)
        // The working copy and the result: nothing is left of the stuck one.
        let result = try await next.value
        #expect(result.facts.size > 0 && files(in: work).count == 2)
    }

    @Test("The reader may be cancelled only when no track reads any more, the writer only when none appends")
    func closing() async throws {
        let activity = MediaActivity()
        try activity.beginRead()
        #expect(await activity.close(seconds: 0.05) == (reader: false, writer: true))
        #expect(throws: CancellationError.self) { try activity.beginRead() }
        #expect(throws: CancellationError.self) { try activity.append { Issue.record("It was closed") } }
        async let isQuiet = activity.close(seconds: 20)
        try await Task.sleep(for: .milliseconds(20))
        activity.endRead()
        #expect(await isQuiet == (reader: true, writer: true))
        #expect(activity.steps == 1)

        let writing = MediaActivity(), gate = DispatchSemaphore(value: 0)
        let (held, hold) = AsyncStream.makeStream(of: Void.self)
        let append = Task(executorPreference: MediaThread()) {
            try writing.append {
                hold.yield()
                gate.wait()
            }
        }
        for await _ in held { break }
        #expect(await writing.close(seconds: 0.05) == (reader: true, writer: false))
        async let isDone = writing.close(seconds: 20)
        gate.signal()
        #expect(await isDone == (reader: true, writer: true))
        try await append.value
    }

    @Test("A cancelled preparation lets a running append end before it cancels the writer", arguments: [AVMediaType.audio, .video])
    func cancelledDuringAppend(kind: AVMediaType) async throws {
        let folder = try VideoTestFolder()
        defer { folder.remove() }
        let source = try await folder.sample("clip.mov", .init(duration: 1))
        let target = folder.url.appendingPathComponent("copy.mov")
        let appends = OSAllocatedUnfairLock(initialState: 0), gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let (held, hold) = AsyncStream.makeStream(of: Void.self)
        let job = Task {
            defer { hold.finish() }
            try await VideoTranscoding(source: source, range: nil, quality: .small, target: target, grace: 60, willAppend: {
                guard $0 == kind, appends.withLock({ $0 += 1; return $0 }) == 3 else { return }
                hold.yield()
                gate.wait()
            }).run(VideoProgress { _ in })
        }
        for await _ in held { break }
        try #require(FileManager.default.fileExists(atPath: target.path))
        job.cancel()
        try await Task.sleep(for: .milliseconds(500))
        // Cancelling the writer deletes its file, and an append that meets it ends the app.
        #expect(FileManager.default.fileExists(atPath: target.path))
        gate.signal()
        await #expect(throws: CancellationError.self) { try await job.value }
        #expect(!FileManager.default.fileExists(atPath: target.path))
        // Nothing was appended after it.
        #expect(kind == .video || appends.withLock { $0 } == 3)
    }

    @Test("Cancelling a preparation that is stuck frees the queue")
    func cancelledWhileStuck() async throws {
        let folder = try VideoTestFolder()
        defer { folder.remove() }
        let work = folder.url.appendingPathComponent("work")
        let reader = HeldReader(free: 5)
        defer { reader.open() }
        let stuck = VideoPreparer(directory: work, stallLimit: 600, willRead: reader.read)
        let source = try await stuck.importVideo(from: try await folder.sample("clip.mov", Self.large), name: "clip.mov")
        let request = VideoPreparationRequest(source: source, quality: .small)
        let first = Task { try await stuck.prepare(request) { _ in } }
        try await reader.waitUntilHeld()
        first.cancel()
        await #expect(throws: CancellationError.self) { _ = try await first.value }
        #expect(try await VideoPreparer(directory: work).prepare(request) { _ in }.facts.size > 0)
        #expect(files(in: work).count == 2)
    }

    @Test("Cancelling at any moment ends every track at once")
    func cancelledAnywhere() async throws {
        let folder = try VideoTestFolder()
        defer { folder.remove() }
        let source = try await folder.sample("clip.mov", .init(duration: 1, captions: [.init("Hi", start: 0, end: 1)]))
        for round in 0 ..< 40 {
            let reads = OSAllocatedUnfairLock(initialState: 0)
            let (moment, reached) = AsyncStream.makeStream(of: Void.self)
            let target = folder.url.appendingPathComponent("\(round).mov")
            let job = Task {
                try await VideoTranscoding(source: source, range: .init(start: 0.1, end: 0.9), quality: .small, target: target, grace: 60, willRead: {
                    if reads.withLock({ $0 += 1; return $0 }) == round + 1 { reached.yield() }
                }).run(VideoProgress { _ in })
            }
            let end = Task { _ = try? await job.value; reached.finish() }
            for await _ in moment { break }
            job.cancel()
            let start = ContinuousClock.now
            await end.value
            // One that does not end by itself is given up after a minute.
            #expect(ContinuousClock.now - start < .seconds(30), "round \(round)")
        }
    }

    @Test("More videos at once than there are cores do not block each other")
    func manyAtOnce() async throws {
        // Blocked threads also stop time limits made of tasks or on the global queues, so this one
        // has a serial queue, which gets a thread anyway.
        let limit = DispatchWorkItem { fatalError("The videos block each other") }
        DispatchQueue(label: "limit").asyncAfter(deadline: .now() + 300, execute: limit)
        defer { limit.cancel() }
        let folder = try VideoTestFolder()
        defer { folder.remove() }
        let source = try await folder.sample("clip.mov", .init(duration: 1, captions: [.init("Hi", start: 0, end: 1)]))
        // Straight to the transcoding: the preparer would let only one at a time in.
        try await withThrowingTaskGroup(of: URL.self) { group in
            for index in 0 ..< 3 * ProcessInfo.processInfo.activeProcessorCount {
                let target = folder.url.appendingPathComponent("\(index).mov")
                group.addTask {
                    let range = VideoRange(start: 0.2, end: 0.8)
                    // So many at once are slow on a busy Mac, which is no lack of progress.
                    try await VideoTranscoding(source: source, range: range, quality: .small, target: target, stallLimit: 240)
                        .run(VideoProgress { _ in })
                    return target
                }
            }
            for try await target in group { #expect(try MovieFile(contentsOf: target).hasVideo) }
        }
    }

    @Test("One job runs at a time, in order; one that is cancelled while it waits leaves at once")
    func turns() async throws {
        let turns = MediaTurns()
        let order = OSAllocatedUnfairLock(initialState: [Int]())
        let (gate, open) = AsyncStream.makeStream(of: Void.self)
        let (entered, enter) = AsyncStream.makeStream(of: Void.self)
        let first = Task {
            try await turns.run {
                enter.yield()
                for await _ in gate { break }
                order.withLock { $0.append(1) }
            }
        }
        for await _ in entered { break }
        let cancelled = Task { try await turns.run { order.withLock { $0.append(2) } } }
        let last = Task { try await turns.run { order.withLock { $0.append(3) } } }
        try await Task.sleep(for: .milliseconds(50))
        cancelled.cancel()
        // The first job still has the turn.
        await #expect(throws: CancellationError.self) { try await cancelled.value }
        #expect(order.withLock { $0 }.isEmpty)
        open.yield()
        try await first.value
        try await last.value
        #expect(order.withLock { $0 } == [1, 3])
        // A job that fails gives the turn back.
        await #expect(throws: VideoPreparationError.failed) { try await turns.run { throw VideoPreparationError.failed } }
        #expect(try await turns.run { 4 } == 4)
    }

    @Test("A result that is no longer wanted goes; the working copy and the other results stay")
    func discardingResults() async throws {
        let folder = try VideoTestFolder()
        defer { folder.remove() }
        let work = folder.url.appendingPathComponent("work")
        let preparer = VideoPreparer(directory: work)
        let source = try await preparer.importVideo(from: try await folder.sample("clip.mov", .init(duration: 2)), name: "clip.mov")
        let first = try await preparer.prepare(.init(source: source, range: .init(start: 0, end: 1), quality: .small)) { _ in }
        let second = try await preparer.prepare(.init(source: source, range: .init(start: 1, end: 2), quality: .small)) { _ in }
        #expect(files(in: work).count == 3)
        await preparer.discard(first)
        #expect(files(in: work).count == 2 && FileManager.default.fileExists(atPath: second.url.path))
        // The original is its own result, and stays.
        await preparer.discard(try await preparer.prepare(.init(source: source, quality: .original)) { _ in })
        #expect(FileManager.default.fileExists(atPath: source.url.path))
        // A result that names a file elsewhere removes nothing.
        let other = folder.url.appendingPathComponent("clip.mov")
        await preparer.discard(PreparedVideo(request: first.request, url: other, name: "clip.mov", facts: first.facts))
        #expect(FileManager.default.fileExists(atPath: other.path))
    }

    @Test("Leftovers of an earlier launch are removed")
    func leftovers() async throws {
        let folder = try VideoTestFolder()
        defer { folder.remove() }
        let work = folder.url.appendingPathComponent("work")
        let source = try await VideoPreparer(directory: work).importVideo(from: try await folder.sample(), name: "clip.mov")
        #expect(FileManager.default.fileExists(atPath: source.url.path))
        await VideoPreparer(directory: work).removeLeftovers()
        #expect(files(in: work).isEmpty)
    }

    @Test("Names lose folders, line breaks and wrong extensions")
    func names() {
        #expect(VideoPreparer.safeName("Lake trail.mov", container: .quickTime) == "Lake trail.mov")
        #expect(VideoPreparer.safeName("Lake.trail", container: .mpeg4) == "Lake.trail.mp4")
        #expect(VideoPreparer.safeName("clip.avi", container: .mpeg4) == "clip.mp4")
        #expect(VideoPreparer.safeName("/etc/x.mov", container: .quickTime) == "_etc_x.mov")
        #expect(VideoPreparer.safeName("", container: .quickTime) == "Video.mov")
        #expect(VideoPreparer.safeName(".mov", container: .quickTime) == "mov.mov")
        #expect(VideoPreparer.safeName(String(repeating: "é", count: 400) + ".mp4", container: .mpeg4).utf8.count <= 200)
    }

    @Test("Ranges are kept inside the video")
    func ranges() {
        #expect(VideoPreparer.selection(nil, of: 10) == nil)
        #expect(VideoPreparer.selection(.init(start: 0, end: 10), of: 10) == nil)
        #expect(VideoPreparer.selection(.init(start: -5, end: 50), of: 10) == nil)
        #expect(VideoPreparer.selection(.init(start: 2, end: 50), of: 10) == .init(start: 2, end: 10))
        #expect(VideoPreparer.selection(.init(start: .nan, end: 3), of: 10) == nil)
        #expect(VideoPreparer.selection(.init(start: 8, end: 3), of: 10).map { $0.end > $0.start } == true)
    }

    // MARK: - Helpers

    /// Checks that every metadata box and date of a copy is the source's.
    func expectSameMetadata(_ copy: URL, _ source: URL) throws {
        let original = try MovieFile(contentsOf: source), written = try MovieFile(contentsOf: copy)
        #expect(written.metadata.map { written.movie[$0.range] } == original.metadata.map { original.movie[$0.range] })
        #expect(MovieMetadata.dates(written.movieHeader, in: written.movie) == MovieMetadata.dates(original.movieHeader, in: original.movie))
        #expect(!original.metadata.isEmpty)
        for track in written.tracks {
            let same = original.tracks.first { $0.handler == track.handler }
            #expect(same.map { MovieMetadata.dates($0.header, in: original.movie) } == MovieMetadata.dates(track.header, in: written.movie))
            #expect(same.map { MovieMetadata.dates($0.mediaHeader, in: original.movie) } == MovieMetadata.dates(track.mediaHeader, in: written.movie))
        }
    }

    /// The captions of a movie with their times.
    func captions(in url: URL) async throws -> [SampleVideo.Caption] {
        try await withTaskExecutorPreference(MediaThread()) { try await readCaptions(in: url) }
    }

    /// Reads the captions on the thread of the caller, and blocks it meanwhile.
    private func readCaptions(in url: URL) async throws -> [SampleVideo.Caption] {
        let asset = AVURLAsset(url: url)
        let track = try #require(try await asset.loadTracks(withMediaType: .subtitle).first)
        let reader = try AVAssetReader(asset: asset)
        let provider = reader.outputProvider(for: AVAssetReaderTrackOutput(track: track, outputSettings: nil))
        try reader.start()
        var result: [SampleVideo.Caption] = []
        while let sample = try await provider.next() {
            sample.withUnsafeSampleBuffer { buffer in
                guard let data = try? buffer.dataBuffer?.dataBytes(), data.count > 2 else { return }
                let start = buffer.presentationTimeStamp.seconds
                result.append(.init(String(decoding: data.dropFirst(2), as: UTF8.self), start: start, end: start + buffer.duration.seconds))
            }
        }
        return result
    }
}
