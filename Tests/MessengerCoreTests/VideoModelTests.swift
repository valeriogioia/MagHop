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
    private var held: Set<String> = []
    private var active: [String] = []
    private var most = 0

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

    /// The names whose checks run now.
    var running: [String] {
        lock.withLock { active }
    }

    /// The most checks that ran at once.
    var mostAtOnce: Int {
        lock.withLock { most }
    }

    /// Makes the checks of these names last until `set(_:for:)`.
    func hold(_ names: [String]) {
        lock.withLock { held.formUnion(names) }
    }

    /// Changes the verdict of a name, and ends its held check.
    func set(_ verdict: VideoVerdict, for name: String) {
        lock.withLock {
            verdicts[name] = verdict
            held.remove(name)
        }
    }

    func inspect(_ url: URL, name: String) async -> VideoVerdict {
        lock.withLock {
            inspected.append(name)
            active.append(name)
            most = max(most, active.count)
        }
        while lock.withLock({ held.contains(name) }) { try? await Task.sleep(for: .milliseconds(2)) }
        return lock.withLock {
            active.removeAll { $0 == name }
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
    private let leftovers: Gate?

    init(directory: URL, importError: VideoPreparationError? = nil, leftovers: Gate? = nil) {
        self.leftovers = leftovers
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

    func removeLeftovers() async {
        await leftovers?.pass()
    }

    /// Ends the oldest waiting preparation with a file of `size` bytes, or with an error.
    func end(size: Int = 300, error: VideoPreparationError? = nil) {
        guard !waiting.isEmpty else { return }
        let next = waiting.removeFirst()
        if let error { next.resume.resume(throwing: error) } else { next.resume.resume(returning: size) }
    }
}

/// Holds a file back, or the start of the app, until the test lets it go.
private actor Gate {
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    /// How many came to it.
    private(set) var arrivals = 0

    /// Waits until the gate is open.
    func pass() async {
        arrivals += 1
        if !isOpen { await withCheckedContinuation { waiting.append($0) } }
    }

    /// Lets everyone through, now and later.
    func open() {
        isOpen = true
        for next in waiting { next.resume() }
        waiting = []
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
    private func inbound(
        _ files: [(String, Int)], text: String = "The lake this morning", number: UInt8 = 0x61, from source: Data = VideoModelTests.peer
    ) -> InboundMessage {
        InboundMessage(
            messageHash: Fixture.hash(number), source: source, sentAt: Date(), receivedAt: Date(), title: "", content: text,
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
        #expect(record.isPicture == nil)
    }

    /// The bytes of the files of every send so far.
    private func sentFiles(_ engine: MockMessengerEngine) -> [Data] {
        engine.calls.flatMap { call -> [Data] in
            if case .sendAttachments(_, _, _, let fields, _) = call { return fields.files.map(\.data) }
            return []
        }
    }

    @Test("A changed Remove metadata prepares the video again, and what was made before is never sent")
    func metadataSetting() async throws {
        let directory = try TemporaryDirectory()
        let preparer = FakePreparer(directory: directory.url)
        let (model, engine, _) = try makeModel(directory, preparer: preparer)
        await model.launch()
        let file = try picked(directory)
        await model.addVideo(name: "Video", to: Self.peer) { file }
        try await wait("the first preparation") { await preparer.requests.count == 1 }
        #expect(await preparer.requests.last?.removesMetadata == false)
        await preparer.end(size: 111)
        try await wait("it is ready") { model.videoDraft(for: Self.peer)?.prepared != nil }
        let stale = AttachmentDraft().with(video: model.videoDraft(for: Self.peer))

        model.setRemovesMediaMetadata(true)
        #expect(model.videoDraft(for: Self.peer)?.phase == .preparing)
        #expect(model.videoDraft(for: Self.peer)?.results.isEmpty == true)
        // The composer still holds the earlier one, for example when Send was pressed just before.
        #expect(await model.send("Look", attachments: stale, sendDirectly: false, to: Self.peer) == .refused)
        try await wait("the second preparation") { await preparer.requests.count == 2 }
        #expect(await preparer.requests.last?.removesMetadata == true)
        await preparer.end(size: 222)
        try await wait("it is ready again") { model.videoDraft(for: Self.peer)?.prepared != nil }
        #expect(model.videoDraft(for: Self.peer)?.prepared?.facts.size == 222)
        #expect(await model.send("Look", attachments: stale, sendDirectly: false, to: Self.peer) == .refused)
        #expect(sentFiles(engine).isEmpty)
        let current = AttachmentDraft().with(video: model.videoDraft(for: Self.peer))
        #expect(await model.send("Look", attachments: current, sendDirectly: false, to: Self.peer) == .sent)
        #expect(sentFiles(engine) == [Data(repeating: 5, count: 222)])
    }

    @Test("Turning Remove metadata on while a video is prepared drops that result; a cancelled one stays cancelled")
    func metadataSettingMeanwhile() async throws {
        let directory = try TemporaryDirectory()
        let preparer = FakePreparer(directory: directory.url)
        let (model, _, _) = try makeModel(directory, preparer: preparer)
        let file = try picked(directory)
        await model.addVideo(name: "Video", to: Self.peer) { file }
        try await wait("the first preparation") { await preparer.requests.count == 1 }
        model.setRemovesMediaMetadata(true)
        try await wait("the second preparation") { await preparer.requests.count == 2 }
        await preparer.end(size: 111)
        try await Task.sleep(for: .milliseconds(50))
        #expect(model.videoDraft(for: Self.peer)?.prepared == nil)
        model.cancelVideoPreparation(for: Self.peer)
        await preparer.end()
        model.setRemovesMediaMetadata(false)
        #expect(model.videoDraft(for: Self.peer)?.phase == .cancelled)
        #expect(model.videoDraft(for: Self.peer)?.removesMetadata == false)
    }

    @Test("Details that cannot be removed block Send, also with Original; the other files stay")
    func metadataNotRemoved() async throws {
        let directory = try TemporaryDirectory()
        let preparer = FakePreparer(directory: directory.url)
        let (model, engine, _) = try makeModel(directory, preparer: preparer)
        await model.launch()
        model.setRemovesMediaMetadata(true)
        let file = try picked(directory)
        await model.addVideo(name: "Video", to: Self.peer) { file }
        try await wait("the preparation") { await preparer.requests.count == 1 }
        await preparer.end(error: .metadataNotRemoved)
        try await wait("the failure") { model.videoDraft(for: Self.peer)?.phase == .failed }
        let video = try #require(model.videoDraft(for: Self.peer))
        #expect(video.cannotRemoveMetadata && video.isFailureFinal && !video.canUseOriginal(within: 1_000_000))
        #expect(VideoText.metadataNotRemoved(video.name)
            == "The details could not be removed from “Lake trail.mov”. Remove it or choose another video.")
        var files = AttachmentDraft()
        _ = files.addFile(name: "North ridge.gpx", data: Data(count: 10))
        let draft = files.with(video: video)
        #expect(!draft.isReady)
        #expect(await model.send("Look", attachments: draft, sendDirectly: false, to: Self.peer) != .sent)
        #expect(sentFiles(engine).isEmpty)
        model.removeVideo(for: Self.peer)
        #expect(files.with(video: nil).isReady && files.files.count == 1)
        // With the switch off the same video can go.
        model.setRemovesMediaMetadata(false)
        let again = try picked(directory)
        await model.addVideo(name: "Video", to: Self.peer) { again }
        try await wait("the next preparation") { await preparer.requests.count == 2 }
        #expect(await preparer.requests.last?.removesMetadata == false)
        await preparer.end()
    }

    @Test("A video from Files is sent as it is, whatever the switch says, also after Edit message")
    func fromFiles() async throws {
        let directory = try TemporaryDirectory()
        let preparer = FakePreparer(directory: directory.url)
        let (model, engine, store) = try makeModel(directory, preparer: preparer)
        await model.launch()
        model.setRemovesMediaMetadata(true)
        let file = try picked(directory)
        await model.addVideo(name: "Video", isFromFiles: true, to: Self.peer) { file }
        try await wait("the preparation") { await preparer.requests.count == 1 }
        let request = try #require(await preparer.requests.first)
        #expect(request.quality == .original && request.range == nil && !request.removesMetadata)
        await preparer.end(size: 333)
        try await wait("it is ready") { model.videoDraft(for: Self.peer)?.prepared != nil }
        // Neither the switch nor a choice changes it.
        model.setRemovesMediaMetadata(false)
        model.setRemovesMediaMetadata(true)
        model.setVideoQuality(.small, for: Self.peer)
        model.setVideoRange(VideoRange(start: 1, end: 3), for: Self.peer)
        let video = try #require(model.videoDraft(for: Self.peer))
        #expect(video.prepared != nil && video.quality == .original && video.range == nil)
        #expect(await preparer.requests.count == 1)
        #expect(await model.send("Look", attachments: AttachmentDraft().with(video: video), sendDirectly: false, to: Self.peer) == .sent)
        #expect(sentFiles(engine) == [Data(repeating: 5, count: 333)])
        #expect(store.messages(with: Self.peer).first?.video?.isFromFiles == true)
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

    @Test("A failure that would repeat offers the unchanged file, when it fits and is not shortened")
    func finalFailure() async throws {
        let directory = try TemporaryDirectory()
        let preparer = FakePreparer(directory: directory.url)
        let (model, _, _) = try makeModel(directory, preparer: preparer)
        let file = try picked(directory)
        await model.addVideo(name: "Video", to: Self.peer) { file }
        try await wait("the preparation") { await preparer.requests.count == 1 }
        await preparer.end(error: .metadataNotKept)
        try await wait("the failure") { model.videoDraft(for: Self.peer)?.phase == .failed }
        var draft = try #require(model.videoDraft(for: Self.peer))
        #expect(draft.isFailureFinal)
        #expect(draft.canUseOriginal(within: 1_000))
        #expect(!draft.canUseOriginal(within: 900))
        draft.setRange(VideoRange(start: 2, end: 9))
        #expect(!draft.canUseOriginal(within: 1_000))

        // Another reason may pass: the same preparation can be tried again.
        model.setVideoQuality(.original, for: Self.peer)
        #expect(model.videoDraft(for: Self.peer)?.canUseOriginal(within: 1_000) == false)
        try await wait("Original") { await preparer.requests.count == 2 }
        await preparer.end(error: .noSpace)
        try await wait("the second failure") { model.videoDraft(for: Self.peer)?.phase == .failed }
        #expect(model.videoDraft(for: Self.peer)?.isFailureFinal == false)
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

    @Test("While a new video is loaded in place of a ready one, nothing is sent, least of all the old one")
    func replaceThenSend() async throws {
        let directory = try TemporaryDirectory()
        let preparer = FakePreparer(directory: directory.url)
        let (model, engine, _) = try makeModel(directory, preparer: preparer)
        await model.launch()
        let (first, second) = try (picked(directory, name: "Old.mov"), picked(directory, name: "New.mov"))
        await model.addVideo(name: "Old.mov", to: Self.peer) { first }
        try await wait("the first preparation") { await preparer.requests.count == 1 }
        await preparer.end()
        try await wait("the old video is ready") { model.videoDraft(for: Self.peer)?.prepared != nil }
        let before = model.attachmentDraft(for: Self.peer)

        let gate = Gate()
        let choice = Task { await model.addVideo(name: "New.mov", to: Self.peer) { await gate.pass(); return second } }
        try await wait("the new file is loaded") { await gate.arrivals == 1 }
        #expect(model.videoDraft(for: Self.peer)?.name == "New.mov")
        #expect(!model.attachmentDraft(for: Self.peer).isReady)
        // Neither what the screen shows now, nor what it showed a moment ago.
        #expect(await model.send("Look", attachments: model.attachmentDraft(for: Self.peer), sendDirectly: false, to: Self.peer) == .refused)
        #expect(await model.send("Look", attachments: before, sendDirectly: false, to: Self.peer) == .refused)

        await gate.open()
        #expect(await choice.value == .added)
        #expect(await model.send("Look", attachments: before, sendDirectly: false, to: Self.peer) == .refused)
        try await wait("the new preparation") { await preparer.requests.count == 2 }
        await preparer.end(size: 222)
        try await wait("the new video is ready") { model.videoDraft(for: Self.peer)?.prepared != nil }
        #expect(await model.send("Look", attachments: model.attachmentDraft(for: Self.peer), sendDirectly: false, to: Self.peer) == .sent)
        let names = engine.calls.flatMap { call -> [String] in
            if case .sendAttachments(_, _, _, let fields, _) = call { return fields.files.map(\.name) }
            return []
        }
        #expect(names == ["New.mov"])
    }

    @Test("A new video that cannot be read brings the ready one back; Remove takes both")
    func failedReplacement() async throws {
        let directory = try TemporaryDirectory()
        let preparer = FakePreparer(directory: directory.url)
        let (model, _, _) = try makeModel(directory, preparer: preparer)
        let first = try picked(directory)
        await model.addVideo(name: "Video", to: Self.peer) { first }
        try await wait("the preparation") { await preparer.requests.count == 1 }
        await preparer.end()
        try await wait("the video is ready") { model.videoDraft(for: Self.peer)?.prepared != nil }
        let ready = try #require(model.videoDraft(for: Self.peer))
        #expect(await model.addVideo(name: "Video", to: Self.peer) { throw CocoaError(.fileReadUnknown) } == .failed)
        #expect(model.videoDraft(for: Self.peer)?.id == ready.id)
        #expect(model.attachmentDraft(for: Self.peer).isReady)

        let (gate, second) = try (Gate(), picked(directory))
        let choice = Task { await model.addVideo(name: "Video", to: Self.peer) { await gate.pass(); return second } }
        try await wait("the new file is loaded") { await gate.arrivals == 1 }
        model.removeVideo(for: Self.peer)
        await gate.open()
        #expect(await choice.value == .superseded)
        #expect(model.videoDraft(for: Self.peer) == nil)
        try await wait("both working copies are gone") { await preparer.discarded.count == 2 }
    }

    @Test("What a video replaces leaves the stored draft with it, whichever chat is on screen")
    func replacesInStoredDraft() async throws {
        let directory = try TemporaryDirectory()
        let preparer = FakePreparer(directory: directory.url)
        let (model, _, _) = try makeModel(directory, preparer: preparer)
        var draft = AttachmentDraft()
        try draft.setPhoto(AttachmentSamples.jpeg(width: 40, height: 30), name: nil)
        draft.setVoice(AttachmentDraft.Voice(mode: 16, data: Data([1, 2, 3]), duration: 2))
        draft.addFile(name: "Notes.txt", data: Data("notes".utf8))
        model.setAttachmentDraft(draft, for: Self.peer)
        let (gate, file) = try (Gate(), picked(directory))
        let choice = Task { await model.addVideo(name: "Video", to: Self.peer) { await gate.pass(); return file } }
        try await wait("the file is loaded") { await gate.arrivals == 1 }
        // Until it can be read, everything stays, and nothing goes.
        #expect(model.attachmentDraft(for: Self.peer).photo != nil)
        #expect(model.attachmentDraft(for: Self.peer).voice != nil)
        #expect(!model.attachmentDraft(for: Self.peer).isReady)
        await gate.open()
        #expect(await choice.value == .added)
        let after = model.attachmentDraft(for: Self.peer)
        #expect(after.photo == nil && after.voice == nil && after.video != nil)
        #expect(after.files.map(\.name) == ["Notes.txt"])
        await preparer.end()
    }

    @Test("A photo takes the place of the video it was chosen for, and no other")
    func photoInPlaceOfVideo() async throws {
        let directory = try TemporaryDirectory()
        let preparer = FakePreparer(directory: directory.url)
        let (model, _, _) = try makeModel(directory, preparer: preparer)
        let photo = AttachmentSamples.jpeg(width: 1_600, height: 1_200)
        let first = try picked(directory)
        await model.addVideo(name: "Video", to: Self.peer) { first }
        guard case .photo = await model.setDraftPhoto(photo, name: nil, to: Self.peer) else {
            Issue.record("The photo did not join")
            return
        }
        #expect(model.attachmentDraft(for: Self.peer).photo != nil)
        #expect(model.videoDraft(for: Self.peer) == nil)

        // A video chosen while the photo is encoded was not asked about: the photo joins as a file.
        let other = try TemporaryDirectory()
        let (second, _, _) = try makeModel(other)
        let adding = Task { await second.setDraftPhoto(photo, name: "Lake.jpg", to: Self.peer) }
        await Task.yield()
        let choice = second.beginChoice(name: "Video", quality: .small, for: Self.peer)
        #expect(await adding.value == .file)
        #expect(second.videoDraft(for: Self.peer)?.id == choice.id)
        #expect(second.attachmentDraft(for: Self.peer).photo == nil)
        #expect(second.attachmentDraft(for: Self.peer).files.map(\.name) == ["Lake.jpg"])
        #expect(await second.setDraftPhoto(Data("no image".utf8), name: nil, to: Self.peer) == .unreadable)
        await preparer.end()
    }

    @Test("A second launch while the first still cleans up does nothing")
    func launchTwice() async throws {
        let directory = try TemporaryDirectory()
        let gate = Gate()
        let (model, _, _) = try makeModel(directory, preparer: FakePreparer(directory: directory.url, leftovers: gate))
        let first = Task { await model.launch() }
        try await wait("the first launch cleans up") { await gate.arrivals == 1 }
        let second = Task { await model.launch() }
        try await Task.sleep(for: .milliseconds(50))
        #expect(await gate.arrivals == 1)
        await gate.open()
        await first.value
        await second.value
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

    @Test("A check without a result shows the text, runs again later, and gives up after a few times")
    func undecided() async throws {
        let directory = try TemporaryDirectory()
        let name = "Lake trail.mov"
        let inspector = FakeInspector([name: .undecided])
        let (model, _, store) = try makeModel(directory, inspector: inspector)
        model.handle(.received(inbound([(name, 700)])))
        try await wait("the check has no result") { store.messages(with: Self.peer).first?.isCheckingAttachment == false }
        let message = try #require(model.messages(with: Self.peer).first)
        // The text shows; of the file nothing but that it is there.
        #expect(message.visibleText == "The lake this morning")
        #expect(message.hasUncheckedAttachment && message.video == nil)
        #expect(FileExport.files(of: message).isEmpty)
        #expect(SharedCollection.items(of: message) { _, _ in true }.isEmpty)
        // Its check comes again when the app comes back, now with a result.
        inspector.set(.playable(Self.facts(duration: 18, size: 700)), for: name)
        model.showConversationOnScreenAgain()
        try await wait("the second check ends") { store.messages(with: Self.peer).first?.hasUncheckedAttachment == false }
        let video = try #require(store.messages(with: Self.peer).first?.video)
        #expect(video.video == .playable && video.undecidedVideoChecks == nil)
        // A verdict is final: nothing checks the file again.
        model.showConversationOnScreenAgain()
        model.checkRemainingVideos()
        try await Task.sleep(for: .milliseconds(50))
        #expect(inspector.names.count == 2)

        let other = try TemporaryDirectory()
        let stuck = FakeInspector([name: .undecided])
        let (second, _, secondStore) = try makeModel(other, inspector: stuck)
        second.handle(.received(inbound([(name, 700)])))
        for round in 1 ... MessengerModel.maximumUndecidedVideoChecks {
            try await wait("check \(round)") { stuck.names.count == round && second.videoWork.runningChecks.isEmpty }
            second.showConversationOnScreenAgain()
        }
        try await Task.sleep(for: .milliseconds(50))
        #expect(stuck.names.count == MessengerModel.maximumUndecidedVideoChecks)
        #expect(secondStore.messages(with: Self.peer).first?.video?.video == .unsupported)
    }

    @Test("Slow files of strangers hold up neither a friend's video nor each other's senders")
    func sideBySide() async throws {
        let directory = try TemporaryDirectory()
        let playable = VideoVerdict.playable(Self.facts(duration: 18, size: 700))
        let slow = (0 ..< 12).map { "Slow \($0).mov" }
        let inspector = FakeInspector(["Lake trail.mov": playable])
        inspector.hold(slow)
        let (model, _, store) = try makeModel(directory, inspector: inspector)
        _ = ContactsModel.shared(for: model).save(Self.peer)
        try #require(model.savedContacts == [Self.peer])
        // Three strangers with four files each, then a friend.
        for (index, name) in slow.enumerated() {
            model.handle(.received(inbound([(name, 700)], number: UInt8(index + 1), from: Fixture.destination(UInt8(0x70 + index % 3)))))
        }
        try await wait("the first checks run") { inspector.running.count == 2 }
        model.handle(.received(inbound([("Lake trail.mov", 700)])))
        try await wait("the friend's video is ready") { store.messages(with: Self.peer).first?.video != nil }
        // One file of each stranger at a time, and one place left free.
        #expect(Set(inspector.running) == ["Slow 0.mov", "Slow 1.mov"])
        for name in slow { inspector.set(playable, for: name) }
        try await wait("all are checked") { inspector.names.count == 13 && model.videoWork.runningChecks.isEmpty }
        #expect(inspector.mostAtOnce <= MessengerModel.maximumRunningVideoChecks)
        #expect(Set(inspector.names).count == 13)
    }

    @Test("The alert comes at once and says only that an attachment arrived; the check brings no second one")
    func alertAtOnce() async throws {
        let directory = try TemporaryDirectory()
        let name = "Lake trail.mov"
        let inspector = FakeInspector([name: .playable(Self.facts(duration: 18, size: 700))])
        inspector.hold([name])
        let (model, _, store) = try makeModel(directory, inspector: inspector)
        let notifier = RecordingNotifier()
        model.enableNotifications(notifier)
        model.handle(.received(inbound([(name, 700)])))
        model.updateNotifications()
        #expect(notifier.delivered.map(\.body) == ["Attachment"])
        inspector.set(.playable(Self.facts(duration: 18, size: 700)), for: name)
        try await wait("the check ends") { store.messages(with: Self.peer).first?.video != nil }
        model.updateNotifications()
        #expect(notifier.delivered.count == 1)
    }

    @Test("Where the app is suspended in the background, checks wait for the foreground")
    func foregroundOnly() async throws {
        let directory = try TemporaryDirectory()
        let name = "Lake trail.mov"
        let inspector = FakeInspector([name: .playable(Self.facts(duration: 18, size: 700))])
        let (model, _, store) = try makeModel(directory, inspector: inspector)
        model.videoWork.checksNeedForeground = true
        model.isInForeground = false
        model.handle(.received(inbound([(name, 700)])))
        try await Task.sleep(for: .milliseconds(50))
        #expect(inspector.names.isEmpty)
        #expect(store.messages(with: Self.peer).first?.attachments?.first?.videoChecks == nil)
        // A check that runs when the app leaves the screen does not count as one that ended it.
        inspector.hold([name])
        model.showConversationOnScreenAgain()
        try await wait("the check runs") { inspector.running == [name] }
        #expect(store.messages(with: Self.peer).first?.attachments?.first?.videoChecks == 1)
        model.appDidEnterBackground()
        #expect(store.messages(with: Self.peer).first?.attachments?.first?.videoChecks == nil)
        inspector.set(.playable(Self.facts(duration: 18, size: 700)), for: name)
        try await wait("the check ends") { store.messages(with: Self.peer).first?.video != nil }
    }

    // MARK: Texts

    @Test("The texts of videos")
    func texts() {
        #expect(VideoText.clock(18) == "0:18")
        #expect(VideoText.clock(725) == "12:05")
        #expect(VideoText.clock(3_723) == "1:02:03")
        #expect(VideoText.clock(.infinity) == "0:00")
        #expect(VideoText.clock(-4) == "0:00")
        #expect(VideoText.spokenPosition(7.2, of: 18) == "7 of 18 seconds")
        #expect(VideoText.spokenPosition(65, of: 120) == "1 minute 5 seconds of 2 minutes")
        #expect(VideoText.spokenPosition(.nan, of: 18) == "0 of 18 seconds")
        #expect(VideoText.preparing(0.429) == "Preparing video · 42%")
        #expect(VideoText.preparing(nil) == "Preparing video")
        #expect(VideoText.detail(duration: 18, size: 3_800_000) == "0:18 · 3.8 MB")
        #expect(VideoText.summary(duration: nil) == "Video")
    }
}
