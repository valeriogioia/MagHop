// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

/// An inspector that answers as told, without reading a movie.
private final class FakeInspector: VideoInspecting, @unchecked Sendable {
    private let lock = NSLock()
    private var verdicts: [String: VideoVerdict]
    private var inspected: [String] = []

    /// Creates an inspector with the verdict of each file name; others are `.unsupported`.
    init(_ verdicts: [String: VideoVerdict] = [:]) {
        self.verdicts = verdicts
    }

    /// The names inspected so far.
    var names: [String] {
        lock.withLock { inspected }
    }

    func isCandidate(name: String) -> Bool {
        ["mov", "mp4", "webm"].contains((name as NSString).pathExtension.lowercased())
    }

    func inspect(_ url: URL, name: String) async -> VideoVerdict {
        lock.withLock {
            inspected.append(name)
            return verdicts[name] ?? .unsupported
        }
    }

    func poster(of url: URL, name: String, at time: Double, maximumPixelSize: Int) async -> Data? {
        Data("poster".utf8)
    }
}

/// A preparer whose preparations end when the test says so.
private actor FakePreparer: VideoPreparing {
    private let directory: URL
    private var waiting: [(request: VideoPreparationRequest, resume: CheckedContinuation<Int, any Error>)] = []
    private(set) var requests: [VideoPreparationRequest] = []
    private(set) var discarded: [UUID] = []
    private var importError: VideoPreparationError?

    init(directory: URL, importError: VideoPreparationError? = nil) {
        self.directory = directory
        self.importError = importError
    }

    func importVideo(from url: URL, name: String) async throws -> VideoSource {
        if let importError { throw importError }
        let copy = directory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.copyItem(at: url, to: copy)
        let size = try Data(contentsOf: copy).count
        return VideoSource(url: copy, name: name, facts: VideoModelTests.facts(duration: 18, size: size))
    }

    func prepare(_ request: VideoPreparationRequest, progress: @escaping @Sendable (Double) -> Void) async throws -> PreparedVideo {
        requests.append(request)
        let size = try await withCheckedThrowingContinuation { waiting.append((request, $0)) }
        let url = directory.appendingPathComponent(UUID().uuidString)
        try Data(repeating: 5, count: size).write(to: url)
        let facts = VideoModelTests.facts(duration: request.range?.duration ?? 18, size: size)
        return PreparedVideo(request: request, url: url, name: request.source.name, facts: facts)
    }

    func discard(_ source: VideoSource) async {
        discarded.append(source.id)
    }

    func removeLeftovers() async {}

    /// Ends the oldest waiting preparation with a file of `size` bytes, or with an error.
    func end(size: Int = 300, error: VideoPreparationError? = nil) {
        guard !waiting.isEmpty else { return }
        let next = waiting.removeFirst()
        if let error { next.resume.resume(throwing: error) } else { next.resume.resume(returning: size) }
    }
}

// One after the other: launching a model removes the picked files that earlier runs left.
@Suite("Videos in chats", .serialized)
@MainActor
struct VideoModelTests {
    private static let peer = Fixture.destination(0x42)

    /// The facts of an upright 16:9 video.
    nonisolated static func facts(duration: Double, size: Int) -> VideoFacts {
        VideoFacts(
            duration: duration, geometry: PhotoGeometry(pixelWidth: 1280, pixelHeight: 720, orientation: 1),
            hasAudio: true, hasCaptions: false, size: size
        )
    }

    /// A model on a store, with the given video tools.
    private func makeModel(
        _ directory: TemporaryDirectory, inspector: FakeInspector = FakeInspector(), preparer: FakePreparer? = nil
    ) throws -> (model: MessengerModel, engine: MockMessengerEngine, store: MessengerStore) {
        let store = try MessengerStore(directory: directory.url.appendingPathComponent("store", isDirectory: true))
        var settings = store.settings
        settings.displayName = "Tester"
        settings.endpoint = NodeEndpoint(host: "192.0.2.10", port: 4242)
        store.updateSettings(settings)
        let engine = MockMessengerEngine(ownDestination: Fixture.destination(0x11), maximumContentLength: 16_000)
        let model = MessengerModel(engine: engine, store: store)
        model.videoTools = VideoTools(inspector: inspector, preparer: preparer ?? FakePreparer(directory: directory.url))
        return (model, engine, store)
    }

    /// A picked file of 900 bytes.
    private func picked(_ directory: TemporaryDirectory, name: String = "Lake trail.mov") throws -> PickedVideo {
        let url = directory.url.appendingPathComponent(UUID().uuidString)
        try Data(repeating: 9, count: 900).write(to: url)
        return try PickedVideo(copying: url, name: name)
    }

    /// Waits until `condition` holds, for two seconds at most.
    private func wait(_ what: Comment, until condition: () async -> Bool) async throws {
        for _ in 0 ..< 400 {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("Timed out: \(what)")
    }

    /// A received message with files.
    private func inbound(_ files: [(String, Int)], text: String = "The lake this morning") -> InboundMessage {
        InboundMessage(
            messageHash: Fixture.hash(0x61), source: Self.peer, sentAt: Date(), receivedAt: Date(), title: "", content: text,
            signature: .valid, route: .direct,
            attachments: LXMFAttachmentFields(files: files.map { LXMFAttachmentFields.File(name: $0.0, data: Data(repeating: 3, count: $0.1)) })
        )
    }

    // MARK: Drafts

    @Test("A video is prepared, and only then the message can go: once, as a named file")
    func prepareAndSend() async throws {
        let directory = try TemporaryDirectory()
        let preparer = FakePreparer(directory: directory.url)
        let (model, engine, store) = try makeModel(directory, preparer: preparer)
        await model.launch()
        let file = try picked(directory)
        #expect(await model.addVideo(name: "Video", to: Self.peer) { file } == .added)
        #expect(!FileManager.default.fileExists(atPath: file.url.path))
        let waiting = AttachmentDraft().with(video: model.videoDraft(for: Self.peer))
        #expect(!waiting.isEmpty && !waiting.isReady)
        try await wait("the preparation starts") { await preparer.requests.count == 1 }
        #expect(await preparer.requests.first?.quality == .small)
        await preparer.end(size: 300)
        try await wait("the video is ready") { model.videoDraft(for: Self.peer)?.prepared != nil }

        let draft = AttachmentDraft().with(video: model.videoDraft(for: Self.peer))
        #expect(draft.isReady)
        #expect(await model.send("Look", attachments: draft, sendDirectly: false, to: Self.peer) == .sent)
        let sends = engine.calls.compactMap { call -> LXMFAttachmentFields? in
            if case .sendAttachments(_, _, _, let fields, _) = call { return fields }
            return nil
        }
        let fields = try #require(sends.first)
        #expect(sends.count == 1)
        #expect(fields.image == nil && fields.audio == nil)
        #expect(fields.files.map(\.name) == ["Lake trail.mov"])
        #expect(fields.files.first?.data == Data(repeating: 5, count: 300))
        // Our own message shows its video at once.
        let record = try #require(store.messages(with: Self.peer).first?.video)
        #expect(record.kind == .file && record.video == .playable && record.duration == 18 && record.size == 300)
    }

    @Test("Cancel keeps the draft; Prepare video starts again")
    func cancelAndRestart() async throws {
        let directory = try TemporaryDirectory()
        let preparer = FakePreparer(directory: directory.url)
        let (model, _, _) = try makeModel(directory, preparer: preparer)
        let file = try picked(directory)
        await model.addVideo(name: "Video", to: Self.peer) { file }
        try await wait("the first preparation") { await preparer.requests.count == 1 }
        model.cancelVideoPreparation(for: Self.peer)
        #expect(model.videoDraft(for: Self.peer)?.phase == .cancelled)
        // The end of the cancelled work changes nothing.
        await preparer.end()
        try await Task.sleep(for: .milliseconds(50))
        #expect(model.videoDraft(for: Self.peer)?.phase == .cancelled)

        model.restartVideoPreparation(for: Self.peer)
        #expect(model.videoDraft(for: Self.peer)?.phase == .preparing)
        try await wait("the second preparation") { await preparer.requests.count == 2 }
        await preparer.end(error: .failed)
        try await wait("the failure") { model.videoDraft(for: Self.peer)?.phase == .failed }
    }

    @Test("The result of an earlier choice never becomes the current one")
    func staleResult() async throws {
        let directory = try TemporaryDirectory()
        let preparer = FakePreparer(directory: directory.url)
        let (model, _, _) = try makeModel(directory, preparer: preparer)
        let file = try picked(directory)
        await model.addVideo(name: "Video", to: Self.peer) { file }
        try await wait("Small") { await preparer.requests.count == 1 }
        model.setVideoQuality(.medium, for: Self.peer)
        try await wait("Medium") { await preparer.requests.count == 2 }
        await preparer.end(size: 111)
        try await Task.sleep(for: .milliseconds(50))
        #expect(model.videoDraft(for: Self.peer)?.prepared == nil)
        await preparer.end(size: 222)
        try await wait("the current result") { model.videoDraft(for: Self.peer)?.prepared != nil }
        #expect(model.videoDraft(for: Self.peer)?.prepared?.facts.size == 222)
        #expect(model.videoDraft(for: Self.peer)?.prepared?.request.quality == .medium)
        // A new range asks again.
        model.setVideoRange(VideoRange(start: 2, end: 9), for: Self.peer)
        #expect(model.videoDraft(for: Self.peer)?.phase == .preparing)
        try await wait("the range") { await preparer.requests.count == 3 }
        #expect(await preparer.requests.last?.range == VideoRange(start: 2, end: 9))
        await preparer.end()
    }

    @Test("Removing a video discards its working files; an unreadable file replaces nothing")
    func removeAndFail() async throws {
        let directory = try TemporaryDirectory()
        let preparer = FakePreparer(directory: directory.url)
        let (model, _, _) = try makeModel(directory, preparer: preparer)
        let file = try picked(directory)
        await model.addVideo(name: "Video", to: Self.peer) { file }
        let source = try #require(model.videoDraft(for: Self.peer)?.source)
        #expect(await model.addVideo(name: "Video", to: Self.peer) { throw CocoaError(.fileReadUnknown) } == .failed)
        #expect(model.videoDraft(for: Self.peer)?.source == source)
        model.removeVideo(for: Self.peer)
        #expect(model.videoDraft(for: Self.peer) == nil)
        try await wait("the files are discarded") { await preparer.discarded == [source.id] }
        await preparer.end()

        // A file that is no video comes back, so that it can be attached as a file.
        let other = try TemporaryDirectory()
        let (second, _, _) = try makeModel(other, preparer: FakePreparer(directory: other.url, importError: .unreadable))
        let text = try picked(other, name: "Notes.mov")
        #expect(await second.addVideo(name: "Video", to: Self.peer) { text } == .notVideo(text))
        #expect(FileManager.default.fileExists(atPath: text.url.path))
        #expect(second.videoDraft(for: Self.peer) == nil)
        text.discard()
    }

    // MARK: Received videos

    @Test("Nothing about a received file shows before its check ends")
    func receive() async throws {
        let directory = try TemporaryDirectory()
        let inspector = FakeInspector(["Lake trail.mov": .playable(Self.facts(duration: 18, size: 700))])
        let (model, _, store) = try makeModel(directory, inspector: inspector)
        model.handle(.received(inbound([("Lake trail.mov", 700)])))
        let before = try #require(model.messages(with: Self.peer).first)
        #expect(before.isCheckingAttachment && before.video == nil)
        #expect(FileExport.files(of: before).isEmpty)
        #expect(SharedCollection.items(of: before) { _, _ in true }.isEmpty)
        try await wait("the check ends") { store.messages(with: Self.peer).first?.isCheckingAttachment == false }
        let after = try #require(model.messages(with: Self.peer).first)
        let video = try #require(after.video)
        #expect(video.video == .playable && video.duration == 18 && video.videoChecks == nil)
        #expect(after.text == "The lake this morning")
        let poster = try #require(model.posterURL(video, of: after))
        #expect(try Data(contentsOf: poster) == Data("poster".utf8))

        // Remove takes the copy and the still picture, not the message.
        #expect(model.removeVideo(video, of: after) != nil)
        let removed = try #require(model.messages(with: Self.peer).first)
        #expect(removed.video?.isRemoved == true && removed.text == "The lake this morning")
        #expect(!FileManager.default.fileExists(atPath: poster.path))
        #expect(!model.hasLocalCopy(video, of: removed))
    }

    @Test("A file with a false name stays a file; a video that does not play says so")
    func otherVerdicts() async throws {
        let directory = try TemporaryDirectory()
        let inspector = FakeInspector(["Notes.mov": .notVideo])
        let (model, _, store) = try makeModel(directory, inspector: inspector)
        model.handle(.received(inbound([("Notes.mov", 40), ("Trail.webm", 50)])))
        try await wait("the check ends") { store.messages(with: Self.peer).first?.isCheckingAttachment == false }
        let message = try #require(model.messages(with: Self.peer).first)
        // Only the first candidate of a message is checked.
        #expect(inspector.names == ["Notes.mov"])
        #expect(message.video == nil)
        #expect(FileExport.files(of: message).map(\.name) == ["Notes.mov", "Trail.webm"])

        let second = try TemporaryDirectory()
        let (other, _, otherStore) = try makeModel(second)
        other.handle(.received(inbound([("Trail.webm", 50)])))
        try await wait("the check ends") { otherStore.messages(with: Self.peer).first?.isCheckingAttachment == false }
        #expect(other.messages(with: Self.peer).first?.video?.video == .unsupported)
    }

    @Test("A file whose check never ended twice is not opened again")
    func crashGuard() async throws {
        let directory = try TemporaryDirectory()
        let inspector = FakeInspector(["Lake trail.mov": .playable(Self.facts(duration: 18, size: 700))])
        let (model, _, store) = try makeModel(directory, inspector: inspector)
        model.handle(.received(inbound([("Lake trail.mov", 700)])))
        // Before the check runs, the record says that two earlier ones ended the app.
        let message = try #require(store.messages(with: Self.peer).first)
        store.updateMessage(id: message.id, peer: Self.peer) { message in
            message.attachments?[0].videoChecks = MessengerModel.maximumVideoChecks
            return true
        }
        try await wait("the check ends") { store.messages(with: Self.peer).first?.isCheckingAttachment == false }
        #expect(inspector.names.isEmpty)
        #expect(store.messages(with: Self.peer).first?.video?.video == .unsupported)
    }

    // MARK: Texts

    @Test("The texts of videos")
    func texts() {
        #expect(VideoText.clock(18) == "0:18")
        #expect(VideoText.clock(725) == "12:05")
        #expect(VideoText.clock(3_723) == "1:02:03")
        #expect(VideoText.clock(.infinity) == "0:00")
        #expect(VideoText.clock(-4) == "0:00")
        #expect(VideoText.preparing(0.429) == "Preparing video · 42%")
        #expect(VideoText.preparing(nil) == "Preparing video")
        #expect(VideoText.detail(duration: 18, size: 3_800_000) == "0:18 · 3.8 MB")
        #expect(VideoText.summary(duration: nil) == "Video")
    }
}
