// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import ImageIO
@testable import MessengerCore
import RNSKit
import Testing
import UniformTypeIdentifiers

/// A clock that tests move by hand.
@MainActor
private final class HandClock {
    var time = Date(timeIntervalSince1970: 1_798_000_000)
}

/// One run of the app on a store: a model, its engine and the tools whose preparations end when the
/// test says so.
@MainActor
private final class Run {
    let directory: TemporaryDirectory
    let clock: HandClock
    let preparer: FakePreparer
    let engine: MockMessengerEngine
    let store: MessengerStore
    let model: MessengerModel

    static let peer = Fixture.destination(0x42)

    /// Opens the app on a new store, or on a copy of the store folder `previous`.
    init(clock: HandClock = HandClock(), previous: URL? = nil, hasServer: Bool = true) throws {
        directory = try TemporaryDirectory()
        self.clock = clock
        let folder = directory.url.appendingPathComponent("store", isDirectory: true)
        if let previous { try FileManager.default.copyItem(at: previous, to: folder) }
        store = try MessengerStore(directory: folder)
        var settings = store.settings
        settings.displayName = "Tester"
        if hasServer { settings.endpoint = NodeEndpoint(host: "192.0.2.10", port: 4242) }
        store.updateSettings(settings)
        engine = MockMessengerEngine(ownDestination: Fixture.destination(0x11), maximumContentLength: 16_000)
        model = MessengerModel(engine: engine, store: store, now: { clock.time })
        preparer = FakePreparer(directory: directory.url)
        model.videoTools = VideoTools(inspector: FakeInspector(), preparer: preparer)
    }

    /// What a message asks about our radio.
    func question(_ id: UUID) -> RadioFileQuestion? {
        message(id).flatMap { model.radioDecision(for: $0) }
    }

    /// The folder of the store.
    var folder: URL {
        directory.url.appendingPathComponent("store", isDirectory: true)
    }

    /// The app was killed now, and is opened again: a copy of what is on the disk, with nothing that
    /// was only in memory.
    func killedAndReopened(hasServer: Bool = true) async throws -> Run {
        let next = try Run(clock: clock, previous: folder, hasServer: hasServer)
        await next.model.launch()
        return next
    }

    /// A picked file of 900 bytes.
    func picked(name: String = "Lake.mov") throws -> PickedVideo {
        let url = directory.url.appendingPathComponent(UUID().uuidString)
        try Data(repeating: 9, count: 900).write(to: url)
        return try PickedVideo(copying: url, name: name)
    }

    /// Puts a video into the draft and waits until its preparation runs.
    func attachVideo(quality: PhotoQuality = .small, range: VideoRange? = nil) async throws {
        let before = await preparer.requests.count
        let file = try picked()
        await model.addVideo(name: "Lake.mov", to: Self.peer) { file }
        try await wait("the preparation starts") { await self.preparer.requests.count == before + 1 }
        // Each edit starts another one, and the earlier one ends without a use.
        var count = before + 1
        if quality != .small {
            model.setVideoQuality(quality, for: Self.peer)
            count += 1
            try await wait("the preparation at that quality") { await self.preparer.requests.count == count }
            await preparer.end(size: 1)
        }
        if let range {
            model.setVideoRange(range, for: Self.peer)
            count += 1
            try await wait("the preparation of that part") { await self.preparer.requests.count == count }
            await preparer.end(size: 1)
        }
        try await wait("only the last one runs") { self.model.videoWork.attempts.count == 1 }
        let last = await preparer.requests.last
        #expect(last?.quality == quality && last?.range == range)
    }

    /// Sends the draft with a text, and returns the message.
    @discardableResult
    func send(_ text: String = "The bridge is open again.", sendDirectly: Bool = false) async throws -> StoredMessage {
        let draft = model.attachmentDraft(for: Self.peer)
        #expect(await model.send(text, attachments: draft, sendDirectly: sendDirectly, to: Self.peer) == .sent)
        return try #require(messages.last)
    }

    /// The conversation.
    var messages: [StoredMessage] {
        model.messages(with: Self.peer)
    }

    /// The message as it is now.
    func message(_ id: UUID) -> StoredMessage? {
        messages.first { $0.id == id }
    }

    /// The receipt of a message.
    func receipt(_ id: UUID) -> DeliveryReceipt? {
        message(id).map { DeliveryReceipt(message: $0, now: clock.time) }
    }

    /// What the engine was given to send with attachments.
    var sent: [(id: UUID, text: String, fields: LXMFAttachmentFields, directOnly: Bool)] {
        engine.calls.compactMap {
            if case .sendAttachments(let id, _, let text, let fields, let directOnly) = $0 { return (id, text, fields, directOnly) }
            return nil
        }
    }

    /// The ids of everything the engine was given to send, in order.
    var order: [UUID] {
        engine.calls.compactMap {
            switch $0 {
            case .send(let id, _, _), .sendAttachments(let id, _, _, _, _), .sendReply(let id, _, _, _): id
            default: nil
            }
        }
    }

    /// The names of all files kept for a message, also the hidden ones.
    func files(of id: UUID) -> [String] {
        let folder = store.attachmentFiles.directory.appendingPathComponent(id.uuidString)
        return (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
    }

    /// Lets the work that is on its way to the main actor finish, to show that it changes nothing.
    func settle() async throws {
        try await wait("the preparations end") { self.model.videoWork.attempts.isEmpty && self.model.photoWork.messages.isEmpty }
        for _ in 0 ..< 50 { await Task.yield() }
    }

    /// Waits until `condition` holds, for ten seconds at most.
    func wait(_ what: Comment, until condition: () async -> Bool) async throws {
        for _ in 0 ..< 2_000 {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("Timed out: \(what)")
    }
}

extension VideoModelTests {
    /// Messages whose photo or video was not ready at the tap on Send. In this suite, because
    /// launching a model removes the picked files of the others.
    @Suite("Send without waiting", .serialized)
    @MainActor
    struct SendWithoutWaitingTests {
        private static let peer = Run.peer

        // MARK: The usual way

        @Test("Send before the video is ready: one bubble at once, then it goes out by itself, once")
        func tapBeforeReady() async throws {
            let run = try Run()
            await run.model.launch()
            var files = AttachmentDraft()
            _ = files.addFile(name: "North ridge.gpx", data: Data("ridge".utf8))
            run.model.setAttachmentDraft(files, for: Self.peer)
            try await run.attachVideo()
            #expect(run.model.announcement == nil)
            let message = try await run.send()

            #expect(run.model.attachmentDraft(for: Self.peer).isEmpty && run.model.draft(for: Self.peer).isEmpty)
            #expect(run.messages.count == 1 && message.text == "The bridge is open again." && message.date == run.clock.time)
            #expect(message.video?.duration == 18 && message.video?.size == 0)
            let receipt = try #require(run.receipt(message.id))
            #expect(receipt.kind == .preparingMedia && receipt.text == "Preparing video…" && receipt.note == nil && !receipt.canRetry)
            #expect(MessageAction.actions(for: message) == [.copy, .stopSending, .info])
            #expect(run.model.announcement?.text == "Preparing video.")
            #expect(run.sent.isEmpty)
            let video = try #require(message.video)
            #expect(!run.files(of: message.id).contains(video.id.uuidString))
            // What is on screen is the chosen file, which nothing can save or share.
            #expect(run.model.displayURL(video, of: message).map { FileManager.default.contents(atPath: $0.path)?.count } == 900)
            #expect(!run.model.hasLocalCopy(video, of: message) && FileExport.files(of: message).isEmpty)

            run.clock.time += 60
            await run.preparer.end(size: 300)
            try await run.wait("it is sent") { !run.sent.isEmpty }
            // The work of the draft was used.
            #expect(await run.preparer.requests.count == 1)
            try await run.settle()
            #expect(run.sent.count == 1)
            let sent = try #require(run.sent.first)
            #expect(sent.id == message.id && sent.text == message.text && !sent.directOnly)
            #expect(sent.fields.files.map(\.name) == ["Lake.mov", "North ridge.gpx"])
            #expect(sent.fields.files.first?.data == Data(repeating: 5, count: 300))
            let after = try #require(run.message(message.id))
            #expect(after.preparation == nil && after.date == message.date && after.video?.size == 300)
            #expect(run.receipt(message.id)?.kind != .preparingMedia)
            // Only the attachments themselves are left, and the still picture.
            #expect(run.files(of: message.id).filter { $0.hasPrefix(".") && !$0.hasSuffix(".poster.jpg") } == [])
        }

        @Test("The measured size is that of the same message sent when ready")
        func sameMessage() async throws {
            let (early, late) = try (Run(), Run())
            for run in [early, late] {
                await run.model.launch()
                try await run.attachVideo()
            }
            let first = try await early.send()
            await early.preparer.end(size: 300)
            try await early.wait("it is sent") { !early.sent.isEmpty }
            await late.preparer.end(size: 300)
            try await late.wait("it is ready") { late.model.attachmentDraft(for: Self.peer).isReady }
            let second = try await late.send()
            #expect(second.preparation == nil)
            // Ready media never says that it is prepared.
            #expect(late.model.announcement == nil)
            let size = try #require(second.encodedSize)
            #expect(early.message(first.id)?.encodedSize == size)
            #expect(early.sent.first?.fields == late.sent.first?.fields)
        }

        @Test("Later texts leave at once, a newer draft stays, and the chat keeps the order of the taps")
        func meanwhile() async throws {
            let run = try Run()
            await run.model.launch()
            try await run.attachVideo()
            let video = try await run.send()
            run.clock.time += 5
            #expect(await run.model.send("I will be there at ten.", to: Self.peer))
            let text = try #require(run.messages.last)
            #expect(run.order == [text.id])
            var newer = AttachmentDraft()
            _ = newer.addFile(name: "Notes.txt", data: Data("notes".utf8))
            run.model.setAttachmentDraft(newer, for: Self.peer)
            run.model.setDraft("Next", for: Self.peer)

            run.clock.time += 5
            await run.preparer.end()
            try await run.wait("the video is sent") { run.order.count == 2 }
            #expect(run.order == [text.id, video.id])
            #expect(run.messages.map(\.id) == [video.id, text.id])
            #expect(run.model.draft(for: Self.peer) == "Next" && run.model.attachmentDraft(for: Self.peer) == newer)
        }

        @Test("A video that is still being loaded is accepted too, and prepared once it arrives")
        func sentWhileLoading() async throws {
            let run = try Run()
            await run.model.launch()
            let (gate, file) = try (Gate(), run.picked())
            let choice = Task { await run.model.addVideo(name: "Video", to: Self.peer) { await gate.pass(); return file } }
            try await run.wait("the file is loaded") { await gate.arrivals == 1 }
            let message = try await run.send()
            #expect(run.receipt(message.id)?.kind == .preparingMedia)
            #expect(await run.preparer.requests.isEmpty)
            #expect(run.model.attachmentDraft(for: Self.peer).isEmpty)
            await gate.open()
            _ = await choice.value
            try await run.wait("the preparation starts") { await run.preparer.requests.count == 1 }
            #expect(run.message(message.id)?.video?.name == "Lake.mov" && run.message(message.id)?.video?.duration == 18)
            // It did not come back into the draft.
            #expect(run.model.attachmentDraft(for: Self.peer).isEmpty)
            await run.preparer.end()
            try await run.wait("it is sent") { run.sent.count == 1 }
        }

        @Test("The choice of Remove metadata at the tap stays, also when it is turned off afterwards")
        func metadataChoice() async throws {
            let run = try Run()
            await run.model.launch()
            run.model.setRemovesMediaMetadata(true)
            try await run.attachVideo(quality: .medium, range: VideoRange(start: 2, end: 9))
            let message = try await run.send()
            run.model.setRemovesMediaMetadata(false)
            let next = try await run.killedAndReopened()
            try await next.wait("the preparation starts again") { await next.preparer.requests.count == 1 }
            let request = try #require(await next.preparer.requests.first)
            #expect(request.removesMetadata && request.quality == .medium && request.range == VideoRange(start: 2, end: 9))
            await next.preparer.end()
            try await next.wait("it is sent") { next.sent.map(\.id) == [message.id] }
        }

        // MARK: Restart, stop and time

        @Test("Closed while preparing: the next opening prepares again from its own copy and sends once, within the same 24 hours")
        func restart() async throws {
            let run = try Run()
            await run.model.launch()
            try await run.attachVideo()
            let message = try await run.send()
            let next = try await { run.clock.time += 3_600; return try await run.killedAndReopened() }()
            try await next.wait("the preparation starts again") { await next.preparer.requests.count == 1 }
            #expect(next.receipt(message.id)?.text == "Preparing video…" && next.sent.isEmpty)
            let kept = try #require(next.message(message.id))
            #expect(kept.date == message.date && kept.retryDeadline == message.retryDeadline)
            await next.preparer.end()
            try await next.wait("it is sent") { !next.sent.isEmpty }
            #expect(next.sent.map(\.text) == [message.text])
            // Opened once more: there is nothing left to prepare.
            let last = try await next.killedAndReopened()
            try await last.wait("it is handed over again") { last.sent.count == 1 }
            #expect(await last.preparer.requests.isEmpty)
            #expect(last.messages.count == 1)
        }

        @Test("Closed before the file arrived: the message keeps its caption and says so")
        func sourceNeverArrived() async throws {
            let run = try Run()
            await run.model.launch()
            let (gate, file) = try (Gate(), run.picked())
            let choice = Task { await run.model.addVideo(name: "Video", to: Self.peer) { await gate.pass(); return file } }
            try await run.wait("the file is loaded") { await gate.arrivals == 1 }
            let message = try await run.send()
            let next = try await run.killedAndReopened()
            let receipt = try #require(next.receipt(message.id))
            #expect(receipt.text == "Not sent" && receipt.note == "Couldn’t prepare video." && !receipt.canRetry)
            #expect(next.sent.isEmpty)
            #expect(await next.model.editDraft(messageID: message.id) == .restored)
            #expect(next.model.draft(for: Self.peer) == message.text && next.messages.isEmpty)
            await gate.open()
            _ = await choice.value
        }

        @Test("Stop sending ends the work; its late end sends nothing, and Try again starts a new 24 hours")
        func stop() async throws {
            let run = try Run()
            await run.model.launch()
            try await run.attachVideo()
            let message = try await run.send()
            #expect(await run.model.stopSending(messageID: message.id))
            #expect(run.receipt(message.id)?.spokenText.contains("Sending stopped") == true)
            await run.preparer.end(size: 111)
            try await run.settle()
            #expect(run.sent.isEmpty && run.message(message.id)?.delivery == .stopped)

            // It stays stopped after another opening, until the person tries again.
            run.clock.time += 7_200
            let next = try await run.killedAndReopened()
            #expect(await next.preparer.requests.isEmpty)
            #expect(next.message(message.id)?.delivery == .stopped)
            #expect(await next.model.retry(messageID: message.id))
            try await next.wait("the preparation starts again") { await next.preparer.requests.count == 1 }
            #expect(next.message(message.id)?.retryDeadline == next.clock.time.addingTimeInterval(24 * 3_600))
            #expect(next.message(message.id)?.date == message.date)
            await next.preparer.end(size: 222)
            try await next.wait("it is sent") { next.sent.count == 1 }
            #expect(next.sent.first?.fields.files.first?.data.count == 222 && next.messages.count == 1)
        }

        @Test("The 24 hours start at Send and end the preparation, with the app open or closed", arguments: [false, true])
        func expiry(isClosed: Bool) async throws {
            var run = try Run()
            await run.model.launch()
            try await run.attachVideo()
            let message = try await run.send()
            run.clock.time += 24 * 3_600
            if isClosed {
                run = try await run.killedAndReopened()
                #expect(await run.preparer.requests.isEmpty)
            } else {
                run.model.expirePreparations()
                await run.preparer.end()
                try await run.settle()
            }
            #expect(run.message(message.id)?.delivery == .failed(reason: "The video was not prepared within 24 hours"))
            #expect(run.receipt(message.id)?.canRetry == true && run.sent.isEmpty)
        }

        @Test("Deleting the message, blocking the person or deleting the chat ends the work and takes the files", arguments: 0 ..< 3)
        func removed(way: Int) async throws {
            let run = try Run()
            await run.model.launch()
            try await run.attachVideo()
            let message = try await run.send()
            #expect(!run.files(of: message.id).isEmpty)
            switch way {
            case 0:
                await run.model.stopSending(messageID: message.id)
                #expect(await run.model.deleteMessage(messageID: message.id) == .deleted)
            case 1:
                #expect(await run.model.block(Self.peer) == .changed)
                #expect(run.message(message.id)?.delivery == .stopped)
            default:
                _ = await run.model.deleteChat(with: Self.peer)
            }
            await run.preparer.end()
            try await run.settle()
            #expect(run.sent.isEmpty)
            if way != 1 { #expect(run.files(of: message.id).isEmpty && run.messages.isEmpty) }
        }

        // MARK: Failures after Send

        @Test("A failure says so under the bubble; Try again prepares the same message with the protection of now")
        func failure() async throws {
            let run = try Run()
            await run.model.launch()
            try await run.attachVideo()
            let message = try await run.send()
            await run.preparer.end(error: .failed)
            try await run.wait("the failure") { run.receipt(message.id)?.kind == .failed }
            let receipt = try #require(run.receipt(message.id))
            #expect(receipt.text == "Not sent" && receipt.note == "Couldn’t prepare video." && receipt.canRetry)
            #expect(run.model.announcement?.text == "Couldn’t prepare video. Try again.")
            #expect(run.sent.isEmpty)

            run.model.setRemovesMediaMetadata(true)
            #expect(await run.model.retry(messageID: message.id))
            try await run.wait("the second preparation") { await run.preparer.requests.count == 2 }
            #expect(await run.preparer.requests.last?.removesMetadata == true)
            await run.preparer.end(size: 222)
            try await run.wait("it is sent") { run.sent.count == 1 }
            #expect(run.sent.first?.id == message.id && run.sent.first?.text == message.text && run.messages.count == 1)
        }

        @Test("Details that cannot be removed: the file is never sent, and only Edit draft goes on")
        func metadataFailure() async throws {
            let run = try Run()
            await run.model.launch()
            run.model.setRemovesMediaMetadata(true)
            try await run.attachVideo()
            let message = try await run.send()
            await run.preparer.end(error: .metadataNotRemoved)
            try await run.wait("the failure") { run.receipt(message.id)?.kind == .failed }
            let text = "The details could not be removed from “Lake.mov”. Remove it or choose another video."
            #expect(run.receipt(message.id)?.note == text && run.receipt(message.id)?.canRetry == false)
            let failed = try #require(run.message(message.id))
            #expect(MessageAction.actions(for: failed) == [.copy, .info, .deleteMessage])
            // Turning the option off does not send what failed.
            run.model.setRemovesMediaMetadata(false)
            #expect(await run.model.retry(messageID: message.id) == false)
            let next = try await run.killedAndReopened()
            #expect(next.receipt(message.id)?.note == text)
            #expect(await next.preparer.requests.isEmpty)
            #expect(run.sent.isEmpty && next.sent.isEmpty)
        }

        @Test("Too large after Send: nothing goes, and Edit draft brings everything back as it was", arguments: [PhotoQuality.small, .medium])
        func tooLarge(quality: PhotoQuality) async throws {
            let run = try Run()
            await run.model.launch()
            run.model.handle(.received(InboundMessage(
                messageHash: Fixture.hash(7), source: Self.peer, sentAt: run.clock.time, receivedAt: run.clock.time, title: "",
                content: "Is it open?", signature: .valid, route: .direct
            )))
            let question = try #require(run.messages.first)
            #expect(run.model.setReplyTarget(question.id, in: Self.peer))
            var files = AttachmentDraft()
            _ = files.addFile(name: "North ridge.gpx", data: Data("ridge".utf8))
            run.model.setAttachmentDraft(files, for: Self.peer)
            let range = VideoRange(start: 2, end: 9)
            try await run.attachVideo(quality: quality, range: range)
            let message = try await run.send()
            #expect(message.reply != nil && run.model.replyTarget(for: Self.peer) == nil)
            await run.preparer.end(size: 25_000_000)
            try await run.wait("the failure") { run.receipt(message.id)?.kind == .failed }
            #expect(run.receipt(message.id)?.note == (quality == .small
                ? "Video too large. Shorten it to stay within 25 MB." : "Video too large. Shorten it or choose Small."))
            #expect(await run.model.retry(messageID: message.id) == false)
            #expect(run.sent.isEmpty)

            // A newer draft stays, and so does the message.
            run.model.setDraft("Something else", for: Self.peer)
            #expect(await run.model.editDraft(messageID: message.id) == .occupied)
            #expect(run.model.draft(for: Self.peer) == "Something else" && run.message(message.id) != nil)
            run.model.setDraft("", for: Self.peer)

            let requests = await run.preparer.requests.count
            #expect(await run.model.editDraft(messageID: message.id) == .restored)
            #expect(await run.model.editDraft(messageID: message.id) == .unavailable)
            #expect(run.messages.map(\.id) == [question.id] && run.files(of: message.id).isEmpty)
            let draft = run.model.attachmentDraft(for: Self.peer)
            #expect(run.model.draft(for: Self.peer) == message.text && draft.files.map(\.name) == ["North ridge.gpx"])
            #expect(draft.video?.quality == quality && draft.video?.range == range && draft.video?.name == "Lake.mov")
            #expect(run.model.replyTarget(for: Self.peer)?.messageID == question.id)
            // It is prepared again as a draft, and only a new Send sends it.
            try await run.wait("the draft is prepared") { await run.preparer.requests.count == requests + 1 }
            #expect(run.sent.isEmpty)
            await run.preparer.end()
            try await run.wait("the draft is ready") { run.model.attachmentDraft(for: Self.peer).isReady }
            #expect(run.sent.isEmpty)
        }

        /// A run whose radio is on, without any server for a while.
        private func runByRadio() async throws -> (run: Run, radio: RadioModel, line: FakeLine) {
            let run = try Run()
            run.model.serverGraceTime = 0.05
            await run.model.launch()
            let (radio, line) = try await connectRadio(run)
            try await run.wait("no server for a while") { run.model.isWithoutServer }
            return (run, radio, line)
        }

        /// Gives a run a radio, and turns it on.
        private func connectRadio(_ run: Run, settings: RNodeSettings = radioSettings) async throws -> (radio: RadioModel, line: FakeLine) {
            let clock = ManualClock()
            let line = FakeLine(clock: clock)
            let engine = LXMFMessengerEngine(
                identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: testConfiguration(), now: clock.now
            )
            let radio = RadioModel(engine: engine, directory: run.directory.url.appendingPathComponent("radio"), store: RadioStore()) { _ in line }
            run.model.radio = radio
            radio.use(RadioConfiguration(way: .wifi(host: "radio.local", port: 7633), settings: settings))
            try await run.wait("the radio connects") { line.state.withLock { $0.continuation != nil } }
            line.say(.session(.ready(settings)))
            try await run.wait("the radio is on") { radio.isReady }
            return (radio, line)
        }

        /// SF8 at 125 kHz in a band of 1 %.
        private static let radioSettings = RNodeSettings(frequency: 867_200_000, bandwidth: 125_000, txPower: 14, spreadingFactor: 8, codingRate: 5)

        /// Sends a file of `size` bytes while a server is there, and loses the server. The message asks then.
        private func sendThenLoseServer(_ run: Run, size: Int = 2000) async throws -> UUID {
            run.model.handle(.connection(.connected))
            var draft = AttachmentDraft()
            draft.addFile(name: "a.bin", data: Data(count: size))
            #expect(await run.model.send("", attachments: draft, sendDirectly: false, to: Self.peer) == .sent)
            let id = try #require(run.messages.last).id
            run.model.handle(.connection(.connecting))
            try await run.wait("it asks") { run.question(id) != nil }
            return id
        }

        @Test("Sent by radio before its size was known, and too large: it asks, cannot go by radio, and can wait for a server")
        func tooLargeForRadio() async throws {
            let (run, _, _) = try await runByRadio()
            try await run.attachVideo()
            let draft = run.model.attachmentDraft(for: Self.peer)
            let question = try #require(run.model.radioFileQuestion(caption: "", draft: draft))
            #expect(question.item == .video && question.size == nil && !question.isTooLarge)
            #expect(await run.model.send("Lake", attachments: draft, sendDirectly: false, byRadio: true, to: Self.peer) == .sent)
            let message = try #require(run.messages.last)
            #expect(run.question(message.id) == nil)
            await run.preparer.end(size: 60_000)
            try await run.wait("it asks") { run.question(message.id) != nil }
            let asked = try #require(run.message(message.id))
            let decision = try #require(run.question(message.id))
            #expect(decision.isTooLarge && decision.deadline == asked.retryDeadline && asked.delivery == .queued)
            let receipt = DeliveryReceipt(message: asked, now: run.clock.time, radioDecision: decision)
            #expect(receipt.kind == .radioChoice && receipt.text == "Too large for radio" && receipt.note == nil && !receipt.canRetry)
            #expect(await run.model.decideAboutRadio(messageID: message.id, byRadio: true) == false)
            #expect(run.question(message.id) == decision)
            // It is no draft any more: only Stop sending takes it back.
            #expect(await run.model.editDraft(messageID: message.id) == .unavailable)
            #expect(await run.model.decideAboutRadio(messageID: message.id, byRadio: false))
            #expect(run.message(message.id)?.radioChoice == RadioChoice(isByRadio: false))
            #expect(run.question(message.id) == nil)
        }

        @Test("Nobody chose: the message stays as it was sent, and says so after 24 hours, also after a restart", arguments: [false, true])
        func nobodyChose(isClosed: Bool) async throws {
            let (run, _, _) = try await runByRadio()
            let id = try await sendThenLoseServer(run)
            try await run.wait("it is noted") { run.message(id)?.awaitsRadioChoice == true }
            let message = try #require(run.message(id))
            run.clock.time += 3600 + 60
            let info = run.model.outboundMessageInfo(message, now: run.clock.time)
            #expect(info.route == "Needs review")
            #expect(info.hint == "MagHop will use a server if one connects before the deadline. Choose Review in the chat to see your options.")
            let receipt = DeliveryReceipt(message: message, now: run.clock.time, radioDecision: run.question(id))
            #expect(receipt.text == "Send by radio?" && receipt.deadlineText?.hasPrefix("Trying until ") == true)
            #expect(run.messages.map(\.id).last == id && run.message(id)?.retryDeadline == message.retryDeadline)

            run.model.saveNow()
            run.clock.time = message.retryDeadline.addingTimeInterval(1)
            let end = isClosed ? try await run.killedAndReopened() : run
            if !isClosed { run.model.handle(.outbound(id: id, status: .failed(reason: "No server route within 24 hours"))) }
            try await end.wait("it failed") { end.message(id)?.delivery?.isInProgress == false }
            let failed = try #require(end.message(id))
            #expect(failed.delivery == .failed(reason: "No delivery option chosen within 24 hours") && failed.radioChoice == nil)
            #expect(DeliveryReceipt(message: failed, now: run.clock.time).text == "Not delivered: No delivery option chosen within 24 hours.")
            #expect(await end.model.decideAboutRadio(messageID: id, byRadio: true) == false)
        }

        @Test("Wait for server is a choice: after 24 hours the server is the reason, and a new try starts afresh")
        func choseServer() async throws {
            let (run, _, _) = try await runByRadio()
            let id = try await sendThenLoseServer(run)
            try await run.wait("it is noted") { run.message(id)?.awaitsRadioChoice == true }
            #expect(await run.model.decideAboutRadio(messageID: id, byRadio: false))
            // Another short stay of the server does not ask again.
            run.model.handle(.connection(.connected))
            run.model.handle(.connection(.connecting))
            try await run.wait("no server for a while") { run.model.isWithoutServer }
            #expect(run.question(id) == nil && run.message(id)?.awaitsRadioChoice == nil)
            run.clock.time += 24 * 3600 + 1
            run.model.handle(.outbound(id: id, status: .failed(reason: "No server route within 24 hours")))
            #expect(run.message(id)?.delivery == .failed(reason: "No server route within 24 hours"))
        }

        @Test("A server that returns ends the question, and what is noted; Stop sending does too")
        func endsWithTheServer() async throws {
            let (run, _, _) = try await runByRadio()
            let id = try await sendThenLoseServer(run)
            try await run.wait("it is noted") { run.message(id)?.awaitsRadioChoice == true }
            let count = run.messages.count
            let deadline = run.message(id)?.retryDeadline
            run.clock.time += 3600
            run.model.handle(.connection(.connected))
            // The engine has it since Send: the same message goes, with its time.
            #expect(run.order == [id] && run.message(id)?.retryDeadline == deadline && run.message(id)?.delivery == .queued)
            #expect(run.question(id) == nil && run.message(id)?.awaitsRadioChoice == nil)
            // An answer that comes too late changes nothing.
            for byRadio in [true, false] {
                #expect(await run.model.decideAboutRadio(messageID: id, byRadio: byRadio) == false)
            }
            #expect(run.message(id)?.radioChoice == nil && run.messages.count == count)
            run.model.handle(.connection(.connecting))
            try await run.wait("it is noted again") { run.message(id)?.awaitsRadioChoice == true }
            #expect(await run.model.stopSending(messageID: id))
            #expect(run.message(id)?.awaitsRadioChoice == nil && run.question(id) == nil)
        }

        @Test(
            "The last server is removed, or was never chosen: only Send by radio, nothing for a file that is too large, and a wait stays one",
            arguments: [false, true]
        )
        func radioAlone(isRemoved: Bool) async throws {
            let (run, _, _) = try await runByRadio()
            let small = try await sendThenLoseServer(run)
            let large = try await sendThenLoseServer(run, size: 15_000)
            let waiting = try await sendThenLoseServer(run)
            #expect(await run.model.decideAboutRadio(messageID: waiting, byRadio: false))
            let deadlines = run.messages.map(\.retryDeadline)
            let saved = run.model.settings
            let servers = ServersModel(model: run.model)
            // What the open chat and the open sheet ask for again.
            #expect(run.question(small)?.hasServer == true && run.question(large)?.hasServer == true)
            if isRemoved {
                #expect(await servers.remove(run.model.settings.servers.primary.id).isSaved)
                #expect(run.model.settings.servers.isEmpty)
            } else {
                var settings = run.store.settings
                settings.endpoint = NodeEndpoint(host: "", port: 4242)
                run.model.settings = settings
            }
            #expect(!run.model.settings.isComplete && !run.model.hasSavedServer)
            let (one, two) = (try #require(run.question(small)), try #require(run.question(large)))
            #expect(!one.hasServer && !one.isTooLarge && !two.hasServer && two.isTooLarge)
            #expect(one.cancelTitle == "Decide later" && two.cancelTitle == "Decide later")
            let info = run.model.outboundMessageInfo(try #require(run.message(small)), now: run.clock.time)
            #expect(info.hint == "Choose Review in the chat to see your options. You can also add a server in Connection.")
            // There is no server to wait for, and the large one cannot go.
            for (id, byRadio) in [(small, false), (large, false), (large, true)] {
                #expect(await run.model.decideAboutRadio(messageID: id, byRadio: byRadio) == false)
                #expect(run.message(id)?.radioChoice == nil)
            }
            #expect(await run.model.decideAboutRadio(messageID: small, byRadio: true))
            #expect(run.message(small)?.radioChoice?.isByRadio == true && run.message(large)?.radioChoice == nil)

            // Wait for server holds: it is not asked again and says what is missing.
            let kept = try #require(run.message(waiting))
            #expect(run.question(waiting) == nil && kept.radioChoice == RadioChoice(isByRadio: false))
            let wait = run.model.outboundMessageInfo(kept, now: run.clock.time)
            #expect(wait.status == "Waiting for server · Add a server in Connection")
            #expect(wait.hint == "Add a server in Connection. MagHop won’t send this message by radio.")
            // A draft asks at once, and never offers a wait.
            var draft = AttachmentDraft()
            draft.addFile(name: "a.bin", data: Data(count: 15_000))
            let asked = try #require(run.model.radioFileQuestion(caption: "", draft: draft))
            #expect(!asked.hasServer && asked.isTooLarge && asked.cancelTitle == "Back to draft")

            // A new server ends the questions and changes neither the messages nor their time.
            if isRemoved {
                #expect(await servers.add(ServerDraft(name: "Cabin", host: "192.0.2.20")).isSaved)
                #expect(run.question(large)?.hasServer == true && run.question(waiting) == nil)
            } else {
                run.model.settings = saved
            }
            run.model.handle(.connection(.connected))
            // The engine has each message since it was sent, and is not given it again.
            #expect(run.order.filter { $0 == waiting }.count == 1 && run.order.count == 3)
            #expect(run.question(large) == nil && !run.model.needsNewServer(kept))
            #expect(run.messages.map(\.retryDeadline) == deadlines)
        }

        // MARK: A text without an answer by radio

        /// Sends a text with no server saved, and lets the engine use up its attempts by radio.
        private func sendUnanswered(_ run: Run) async throws -> UUID {
            #expect(await ServersModel(model: run.model).remove(run.model.settings.servers.primary.id).isSaved)
            #expect(await run.model.send("Yes, I saved it.", to: Self.peer))
            let id = try #require(run.messages.last).id
            run.model.handle(.outbound(id: id, status: .sent(at: run.clock.time)))
            #expect(run.receipt(id)?.text == "Sent")
            run.clock.time += 180
            run.model.handle(.outboundAttempt(id: id, at: run.clock.time))
            run.model.handle(.outboundSchedule(id: id, .waitingForContact))
            return id
        }

        /// The receipt as the chat shows it.
        private func receipt(_ run: Run, _ id: UUID) throws -> DeliveryReceipt {
            let message = try #require(run.message(id))
            return DeliveryReceipt(
                message: message, now: run.clock.time, attempt: run.model.attemptState(for: message),
                radioWait: run.model.radioTextWait(for: message)
            )
        }

        @Test("No answer and no server: it waits for the contact, says so, and can be stopped, also after a restart", arguments: [false, true])
        func waitsForTheContact(isReopened: Bool) async throws {
            var (run, radio, _) = try await runByRadio()
            let id = try await sendUnanswered(run)
            let deadline = try #require(run.messages.last).date.addingTimeInterval(24 * 3600)
            if isReopened {
                run.model.saveNow()
                run = try await run.killedAndReopened(hasServer: false)
                // Without a radio nothing waits for one.
                #expect(try receipt(run, id).kind != .waitingForContact)
                radio = try await connectRadio(run).radio
            }
            let shown = try receipt(run, id)
            #expect(shown.kind == .waitingForContact && shown.text == "No answer by radio. Waiting for a signal from your contact.")
            #expect(shown.note == nil && !shown.canRetry && shown.deadlineText == nil)
            let message = try #require(run.message(id))
            #expect(message.retryDeadline == deadline)
            #expect(MessageAction.actions(for: message) == [.copy, .stopSending, .info])
            let info = run.model.outboundMessageInfo(message, now: run.clock.time)
            #expect(info.route.hasPrefix("Radio") && info.tryingUntil != nil && info.nextAttempt == nil && info.windowEnded == nil)
            let attemptAt = try #require(message.lastAttemptAt)
            #expect(info.lastAttempt == MessageInfo.describeRelative(attemptAt, now: run.clock.time, calendar: .current, locale: .current))
            #expect(info.hint == "MagHop can try again if it hears your contact on the radio before the deadline. They don’t need to reply.")
            // After an hour it also says until when.
            run.clock.time += 3600
            #expect(try receipt(run, id).deadlineText?.hasPrefix("Trying until ") == true)

            #expect(await run.model.stopSending(messageID: id))
            #expect(run.message(id)?.delivery == .stopped && run.message(id)?.isUnansweredByRadio == nil)
            #expect(try receipt(run, id).text == "Not delivered: Sending stopped.")
            withExtendedLifetime(radio) {}
        }

        @Test("Another attempt is Sent, and without an answer it waits again, with the same id and time")
        func triesOnceMore() async throws {
            let (run, _, _) = try await runByRadio()
            let id = try await sendUnanswered(run)
            let deadline = run.message(id)?.retryDeadline
            run.clock.time += 7200
            run.model.handle(.outboundSchedule(id: id, nil))
            run.model.handle(.outbound(id: id, status: .sent(at: run.clock.time)))
            #expect(try receipt(run, id).kind == .sent)
            run.model.handle(.outboundSchedule(id: id, .waitingForContact))
            #expect(try receipt(run, id).kind == .waitingForContact)
            #expect(run.messages.map(\.id) == [id] && run.message(id)?.retryDeadline == deadline && run.order == [id])
            run.model.handle(.outbound(id: id, status: .delivered(at: run.clock.time)))
            #expect(try receipt(run, id).kind == .delivered)
        }

        @Test("After 24 hours it says so once, with no prefix, and a new try starts afresh", arguments: [false, true])
        func expiresByRadio(isClosed: Bool) async throws {
            let (run, _, _) = try await runByRadio()
            let id = try await sendUnanswered(run)
            run.model.saveNow()
            run.clock.time = try #require(run.message(id)).retryDeadline.addingTimeInterval(1)
            let end = isClosed ? try await run.killedAndReopened(hasServer: false) : run
            if !isClosed { run.model.handle(.outbound(id: id, status: .failed(reason: "No server route within 24 hours"))) }
            try await end.wait("it failed") { end.message(id)?.delivery?.isInProgress == false }
            let failed = try #require(end.message(id))
            let shown = try receipt(end, id)
            #expect(shown.kind == .failed && shown.text == "Not delivered by radio within 24 hours." && shown.note == nil && shown.canRetry)
            #expect(failed.isLocallyDeletable)
            #expect(DeliveryReceipt.transitionAnnouncement(for: try #require(failed.delivery)) == "Not delivered by radio within 24 hours.")
            let info = end.model.outboundMessageInfo(failed, now: end.clock.time)
            #expect(info.route.hasPrefix("Radio") && info.status == shown.text)
            #expect(info.lastAttempt != nil && info.windowEnded != nil && info.tryingUntil == nil && info.hint == nil)

            let radio = isClosed ? try await connectRadio(end).radio : nil
            try await end.wait("the engine runs for the radio") { end.model.isEngineRunning }
            let before = end.order.count
            #expect(await end.model.retry(messageID: id))
            let again = try #require(end.message(id))
            #expect(end.messages.map(\.id) == [id] && end.order.count == before + 1)
            #expect(again.retryDeadline == end.clock.time.addingTimeInterval(24 * 3600) && again.isUnansweredByRadio == nil)
            #expect(try receipt(end, id).kind != .waitingForContact)
            withExtendedLifetime(radio) {}
        }

        @Test("A server that is added takes over the wait, and without it the contact is waited for again")
        func addsAndRemovesAServer() async throws {
            let (run, _, _) = try await runByRadio()
            let id = try await sendUnanswered(run)
            let deadline = run.message(id)?.retryDeadline
            let servers = ServersModel(model: run.model)
            #expect(await servers.add(ServerDraft(name: "Cabin", host: "192.0.2.20")).isSaved)
            #expect(try receipt(run, id).text == "Waiting for a connection.")
            #expect(await servers.remove(run.model.settings.servers.primary.id).isSaved)
            #expect(try receipt(run, id).kind == .waitingForContact)
            #expect(await servers.add(ServerDraft(name: "Cabin", host: "192.0.2.20")).isSaved)
            #expect(run.message(id)?.retryDeadline == deadline && run.order == [id])
            run.clock.time += 24 * 3600
            run.model.handle(.outbound(id: id, status: .failed(reason: "No server route within 24 hours")))
            #expect(run.receipt(id)?.text == "Not delivered: No server route within 24 hours.")
        }

        @Test("A file and the airtime keep their own words; the last server's removal counts at once")
        func keepsTheOtherWaits() async throws {
            let (run, _, _) = try await runByRadio()
            #expect(await run.model.send("Hello", to: Self.peer))
            let text = try #require(run.messages.last).id
            run.model.handle(.outboundSchedule(id: text, .waitingForContact))
            #expect(try receipt(run, text).text == "Waiting for a connection.")
            let file = try await sendThenLoseServer(run)
            run.model.handle(.outboundSchedule(id: file, .waitingForContact))
            #expect(await ServersModel(model: run.model).remove(run.model.settings.servers.primary.id).isSaved)
            #expect(run.message(file)?.isUnansweredByRadio == nil && run.message(text)?.isUnansweredByRadio == true)
            #expect(try receipt(run, file).kind != .waitingForContact)
            #expect(try receipt(run, text).kind == .waitingForContact)
            run.model.handle(.outboundSchedule(id: text, .waitingForAirtime(until: nil)))
            #expect(try receipt(run, text).kind == .waitingForAirtime)
        }

        // MARK: A text that a radio cannot bring further

        /// The same radio on a channel for alarms, where it may only receive.
        private static var alarmSettings: RNodeSettings {
            var settings = radioSettings
            settings.frequency = 868_650_000
            return settings
        }

        /// What the chat and Message info say about a text that waits: that they agree, and its end.
        private func expectWait(_ run: Run, _ id: UUID, _ text: String, route: String, hint: String, until deadline: Date) throws {
            let message = try #require(run.message(id))
            let shown = try receipt(run, id)
            let info = run.model.outboundMessageInfo(message, now: run.clock.time)
            #expect(shown.text == text && shown.note == nil && !shown.canRetry)
            #expect(info.status == text && info.route == route && info.hint == hint)
            #expect(info.tryingUntil != nil && info.windowEnded == nil && message.retryDeadline == deadline)
            #expect(MessageAction.actions(for: message).contains(.stopSending))
        }

        @Test("With no server saved a text names what is missing: a radio that may send, its connection, or any way", arguments: [false, true])
        func namesWhatIsMissing(isUnanswered: Bool) async throws {
            let (run, radio, _) = try await runByRadio()
            let id: UUID
            if isUnanswered {
                id = try await sendUnanswered(run)
            } else {
                #expect(await ServersModel(model: run.model).remove(run.model.settings.servers.primary.id).isSaved)
                #expect(await run.model.send("Yes, I saved it.", to: Self.peer))
                id = try #require(run.messages.last).id
                // On its way with a radio that may send.
                #expect(run.model.radioTextWait(for: try #require(run.message(id))) == nil)
            }
            let deadline = try #require(run.message(id)).date.addingTimeInterval(24 * 3600)
            let (away, none, silent) = (
                "MagHop can continue once your radio is connected again before the deadline. You can also add a server in Connection.",
                "Add a radio or a server in Connection before the deadline to send this message.",
                "Your radio can’t send on this frequency. Change it in Connection, or add a server there, before the deadline."
            )
            radio.disconnect()
            try expectWait(run, id, "Waiting for the radio to reconnect.", route: "Radio · radio.local", hint: away, until: deadline)
            radio.remove()
            try expectWait(run, id, "Waiting to send. Add a radio or server.", route: "Pending", hint: none, until: deadline)
            let alarm = try await connectRadio(run, settings: Self.alarmSettings)
            // The engine names a server, and none is saved.
            run.model.handle(.outboundSchedule(id: id, .waitingForServer))
            try expectWait(run, id, "Waiting to send. This radio can only receive.", route: "Pending", hint: silent, until: deadline)
            alarm.radio.disconnect()
            #expect(run.model.radioTextWait(for: try #require(run.message(id))) == .receiveOnly)

            // After a restart, before and after the radio is on.
            run.model.saveNow()
            let again = try await run.killedAndReopened(hasServer: false)
            #expect(again.model.radioTextWait(for: try #require(again.message(id))) == nil, "no radio can be used")
            let (next, line) = try await connectRadio(again)
            again.model.handle(.outboundSchedule(id: id, .waitingForConnection))
            if isUnanswered {
                #expect(again.model.radioTextWait(for: try #require(again.message(id))) == .contact)
            } else {
                #expect(again.model.radioTextWait(for: try #require(again.message(id))) == nil)
            }
            line.say(.closed(.pairingRemoved))
            try await again.wait("the radio is away") { !next.isReady }
            try expectWait(again, id, "Waiting for the radio to reconnect.", route: "Radio · radio.local", hint: away, until: deadline)
            #expect(await again.model.stopSending(messageID: id))
            #expect(try receipt(again, id).text == "Not delivered: Sending stopped.")
        }

        @Test("Without a radio and a server the 24 hours end on time too, and say what is true", arguments: [false, true], [false, true])
        func endsWithoutAWay(isUnanswered: Bool, isClosed: Bool) async throws {
            let (run, radio, _) = try await runByRadio()
            let id: UUID
            if isUnanswered {
                id = try await sendUnanswered(run)
                radio.remove()
            } else {
                #expect(await ServersModel(model: run.model).remove(run.model.settings.servers.primary.id).isSaved)
                radio.remove()
                #expect(await run.model.send("Yes, I saved it.", to: Self.peer))
                id = try #require(run.messages.last).id
            }
            try await run.wait("the engine stops") { !run.model.isEngineRunning }
            let deadline = try #require(run.message(id)).retryDeadline
            run.clock.time = deadline.addingTimeInterval(-1)
            await run.model.sceneDidBecomeActive()
            #expect(run.message(id)?.delivery?.isInProgress == true)
            run.model.saveNow()
            run.clock.time = deadline
            var end = run
            if isClosed {
                end = try Run(clock: run.clock, previous: run.folder, hasServer: false)
                end.model.radio = radio
                await end.model.launch()
            } else {
                await run.model.sceneDidBecomeActive()
            }
            let shown = try receipt(end, id)
            #expect(shown.kind == .failed && shown.canRetry)
            #expect(shown.text == (isUnanswered ? "Not delivered by radio within 24 hours."
                : "Not delivered: No radio or server could send it within 24 hours."))
            #expect(DeliveryReceipt.transitionAnnouncement(for: try #require(end.message(id)?.delivery)) == shown.text)
        }

        @Test("With a radio that may only receive the end does not blame a server that nobody saved")
        func endsWhileListening() async throws {
            let (run, _, _) = try await runByRadio()
            let alarm = try await connectRadio(run, settings: Self.alarmSettings)
            #expect(await ServersModel(model: run.model).remove(run.model.settings.servers.primary.id).isSaved)
            #expect(await run.model.send("Hello", to: Self.peer))
            let id = try #require(run.messages.last).id
            run.clock.time += 24 * 3600
            run.model.handle(.outbound(id: id, status: .failed(reason: "No server route within 24 hours")))
            #expect(try receipt(run, id).text == "Not delivered: No radio or server could send it within 24 hours.")
            withExtendedLifetime(alarm) {}
        }

        @Test("With a saved server a text whose attempts are used up waits for a connection, also after a restart")
        func waitsForAConnection() async throws {
            let (run, radio, _) = try await runByRadio()
            #expect(await run.model.send("Hello", to: Self.peer))
            let id = try #require(run.messages.last).id
            let deadline = try #require(run.message(id)).retryDeadline
            run.model.handle(.outbound(id: id, status: .sent(at: run.clock.time)))
            #expect(try receipt(run, id).text == "Sent")
            run.model.handle(.outboundSchedule(id: id, .waitingForContact))
            let both = "MagHop can try again if a server connects, or if it hears your contact on the radio, before the deadline."
            let server = "MagHop can try again if a server connects before the deadline."
            try expectWait(run, id, "Waiting for a connection.", route: "Pending", hint: both, until: deadline)
            radio.disconnect()
            try expectWait(run, id, "Waiting for a connection.", route: "Pending", hint: server, until: deadline)

            run.model.saveNow()
            let again = try await run.killedAndReopened()
            _ = try await connectRadio(again)
            try expectWait(again, id, "Waiting for a connection.", route: "Pending", hint: both, until: deadline)
            // A server carries it: its own words again, and the radio is not blamed at the end.
            again.model.handle(.connection(.connected))
            again.model.handle(.outboundSchedule(id: id, .reachingRecipient))
            #expect(try receipt(again, id).kind == .reaching)
            again.model.handle(.outbound(id: id, status: .sent(at: again.clock.time)))
            again.model.handle(.outboundSchedule(id: id, .trying))
            again.model.handle(.connection(.connecting))
            again.model.handle(.outboundSchedule(id: id, .waitingForConnection))
            #expect(try receipt(again, id).text == "Sent" && again.message(id)?.isUnansweredByRadio == nil)

            run.clock.time = deadline
            let closed = try await run.killedAndReopened()
            #expect(try receipt(closed, id).text == "Not delivered: No server route within 24 hours.")
        }

        @Test("A text that a server sent, and one in an app without a radio, keep their words")
        func leavesTheOthersAlone() async throws {
            let (run, _, _) = try await runByRadio()
            run.model.handle(.connection(.connected))
            #expect(await run.model.send("Hello", to: Self.peer))
            let id = try #require(run.messages.last).id
            run.model.handle(.outbound(id: id, status: .sent(at: run.clock.time)))
            run.model.handle(.connection(.connecting))
            for attempt in [OutboundAttemptState.waitingForConnection, .waitingForServer, .trying] {
                run.model.handle(.outboundSchedule(id: id, attempt))
                #expect(try receipt(run, id).text == "Sent" && run.message(id)?.delivery != .queued)
            }
            // As in a Release build.
            let release = try Run(hasServer: false)
            await release.model.launch()
            #expect(await release.model.send("Hello", to: Self.peer))
            let text = try #require(release.messages.last).id
            for attempt in [OutboundAttemptState.waitingForContact, .waitingForConnection] {
                release.model.handle(.outboundSchedule(id: text, attempt))
                #expect(release.model.radioTextWait(for: try #require(release.message(text))) == nil)
                #expect(try receipt(release, text).text == "Queued" && release.message(text)?.isUnansweredByRadio == nil)
            }
        }

        @Test("VoiceOver hears each wait once: not again after a further attempt, but after a real change and a new try")
        func announcesEachWaitOnce() throws {
            var heard = RadioWaitAnnouncements()
            let start = Date(timeIntervalSince1970: 1_798_000_000)
            var message = StoredMessage(id: UUID(), peer: Self.peer, direction: .outbound, text: "Hello", date: start, delivery: .queued)
            /// Follows the text with this wait.
            func follow(_ wait: RadioTextWait?) -> [String] { heard.follow([message]) { _ in wait } }
            // What is there when the chat opens stays quiet.
            #expect(follow(nil) == [])
            #expect(follow(.contact) == [RadioTextWait.contact.text])
            #expect(follow(.contact) == [])
            // Another attempt, Sent, and no answer again.
            #expect(follow(nil) == [] && follow(.contact) == [])
            #expect(follow(.reconnect) == ["Waiting for the radio to reconnect."])
            #expect(follow(.contact) == [RadioTextWait.contact.text])
            #expect(follow(.connection(hearsContact: true)) == ["Waiting for a connection."])
            #expect(follow(.connection(hearsContact: false)) == [])
            message.retryStartedAt = start.addingTimeInterval(3600)
            #expect(follow(nil) == [] && follow(.connection(hearsContact: false)) == ["Waiting for a connection."])
            // Several texts with the same words are one sentence.
            var all = RadioWaitAnnouncements()
            let other = StoredMessage(id: UUID(), peer: Self.peer, direction: .outbound, text: "Hi", date: start, delivery: .queued)
            #expect(all.follow([message, other]) { _ in nil } == [])
            #expect(all.follow([message, other]) { _ in .route } == ["Waiting to send. Add a radio or server."])
            var opened = RadioWaitAnnouncements()
            #expect(opened.follow([message]) { _ in .contact } == [] && opened.follow([message]) { _ in .contact } == [])
        }

        // MARK: The open question about a draft

        @Test("Only a connected server ends the open question about a draft, which then needs another tap on Send")
        func serverEndsTheDraftQuestion() async throws {
            let (run, _, _) = try await runByRadio()
            var draft = AttachmentDraft()
            draft.addFile(name: "a.bin", data: Data(count: 2000))
            draft.addFile(name: "b.bin", data: Data(count: 500))
            run.model.setAttachmentDraft(draft, for: Self.peer)
            run.model.setDraft("The map", for: Self.peer)
            /// What the open sheet asks.
            func open() -> RadioFileQuestion? {
                run.model.radioFileQuestion(caption: "The map", draft: run.model.attachmentDraft(for: Self.peer), isOpen: true)
            }
            #expect(run.model.radioFileQuestion(caption: "The map", draft: draft) != nil)
            // A saved server that does not answer, and the first seconds after the app comes back.
            run.model.serverGraceTime = 60
            run.model.handle(.connection(.connected))
            run.model.handle(.connection(.connecting))
            #expect(run.model.radioFileQuestion(caption: "The map", draft: draft) == nil && open() != nil)

            run.model.handle(.connection(.connected))
            #expect(open() == nil)
            #expect(run.model.attachmentDraft(for: Self.peer) == draft && run.model.draft(for: Self.peer) == "The map")
            #expect(run.messages.isEmpty && run.order.isEmpty)
            #expect(await run.model.send("The map", attachments: draft, sendDirectly: false, to: Self.peer) == .sent)
            #expect(run.messages.count == 1 && run.order == run.messages.map(\.id) && run.messages.last?.radioChoice == nil)
        }

        @Test("Sent with a server that stays away: it asks on this message, and the server's return ends the question")
        func asksOnceTheServersAreGone() async throws {
            let (run, radio, line) = try await runByRadio()
            run.model.handle(.connection(.connected))
            #expect(!run.model.isWithoutServer)
            var draft = AttachmentDraft()
            draft.addFile(name: "a.bin", data: Data(count: 2000))
            #expect(await run.model.send("", attachments: draft, sendDirectly: false, to: Self.peer) == .sent)
            let id = try #require(run.messages.last).id
            #expect(run.question(id) == nil)

            run.model.serverGraceTime = 0.2
            run.model.handle(.connection(.connecting))
            #expect(run.question(id) == nil)
            try await run.wait("it asks") { run.question(id) != nil }
            run.clock.time += 5 * 3600 + 60
            let question = try #require(run.question(id))
            #expect(!question.isTooLarge && question.deadline == run.message(id)?.retryDeadline && question.name == "a.bin")
            run.model.handle(.connection(.connected))
            #expect(run.question(id) == nil)

            // Chosen for the radio. With slower settings the message asks again, with faster ones it does not.
            run.model.serverGraceTime = 0.05
            run.model.handle(.connection(.connecting))
            try await run.wait("it asks again") { run.question(id) != nil }
            #expect(await run.model.decideAboutRadio(messageID: id, byRadio: true))
            #expect(run.question(id) == nil)
            for (factor, asks) in [(UInt8(9), true), (7, false)] {
                var settings = Self.radioSettings
                settings.spreadingFactor = factor
                line.say(.session(.ready(settings)))
                try await run.wait("the radio changed") { radio.state == .connected(settings) }
                #expect((run.question(id) != nil) == asks)
            }
        }

        @Test("Over the relay limit: the message asks, also after a restart, and goes directly only with a yes")
        func relayLimit() async throws {
            let run = try Run()
            await run.model.launch()
            let relay = RelaySelection(destination: Fixture.destination(9), name: "Ridge", hops: 1, transferLimit: 256)
            run.model.handle(.relay(relay))
            try await run.attachVideo()
            let message = try await run.send()
            await run.preparer.end(size: 3_800_000)
            try await run.wait("the question") { run.receipt(message.id)?.kind == .directChoice }
            let receipt = try #require(run.receipt(message.id))
            #expect(receipt.text == "Send directly?" && !receipt.canRetry)
            #expect(receipt.note == "3.8 MB is over the 256 KB relay limit. This message will wait for a direct link.")
            #expect(run.message(message.id).map { MessageAction.actions(for: $0) }?.contains(.stopSending) == true)
            #expect(await run.model.send("Meanwhile", to: Self.peer))
            #expect(run.sent.isEmpty && run.order.count == 1)

            let next = try await run.killedAndReopened()
            next.model.handle(.relay(relay))
            #expect(next.receipt(message.id)?.note == receipt.note)
            #expect(await next.preparer.requests.isEmpty)
            #expect(next.sent.isEmpty)
            #expect(await next.model.sendDirectly(messageID: message.id))
            #expect(await next.model.sendDirectly(messageID: message.id) == false)
            #expect(next.sent.count == 1 && next.sent.first?.directOnly == true)
            #expect(next.message(message.id)?.sendsDirectly == true && next.message(message.id)?.date == message.date)
        }

        @Test("Over 1 MB with no relay known: the same question; one the relay takes goes by itself")
        func unknownRelay() async throws {
            let run = try Run()
            await run.model.launch()
            try await run.attachVideo()
            let first = try await run.send()
            await run.preparer.end(size: 1_200_000)
            try await run.wait("the question") { run.receipt(first.id)?.kind == .directChoice }
            #expect(run.sent.isEmpty)
            #expect(await run.model.editDraft(messageID: first.id) == .restored)
            try await run.wait("the draft is prepared") { await run.preparer.requests.count == 2 }
            run.model.handle(.relay(RelaySelection(destination: Fixture.destination(9), name: nil, hops: 1, transferLimit: 5_000)))
            let second = try await run.send()
            await run.preparer.end(size: 1_200_000)
            try await run.wait("it is sent") { run.sent.map(\.id) == [second.id] }
            #expect(run.sent.first?.directOnly == false)
        }

        // MARK: Photos

        @Test("A photo sent before it is encoded says Preparing photo…, then goes with the bytes of its quality", arguments: [false, true])
        func photo(isReopened: Bool) async throws {
            var run = try Run()
            await run.model.launch()
            let gate = Gate()
            run.model.photoWork.encode = { data, quality, removed in
                await gate.pass()
                return try await AttachmentDraft.encodePhoto(data, quality: quality, removingMetadata: removed)
            }
            let source = AttachmentSamples.jpeg(width: 1_600, height: 1_200)
            #expect(await run.model.setDraftPhoto(source, name: "Lake.heic", to: Self.peer) == .photo)
            #expect(!run.model.attachmentDraft(for: Self.peer).isReady && run.model.announcement == nil)
            let message = try await run.send()
            #expect(run.receipt(message.id)?.text == "Preparing photo…" && run.model.announcement?.text == "Preparing photo.")
            #expect(message.attachments?.first?.geometry?.pixelWidth == 1_600)
            #expect(run.sent.isEmpty)
            if isReopened { run = try await run.killedAndReopened() }
            await gate.open()
            try await run.wait("it is sent") { run.sent.count == 1 }
            let small = try await AttachmentDraft.encodePhoto(source, quality: .small, removingMetadata: false)
            #expect(run.sent.first?.fields.image?.data == small.data && run.sent.first?.text == message.text)
            #expect(run.message(message.id)?.attachments?.first?.name == "Lake.\(small.format)")
            #expect(run.files(of: message.id).filter { $0.hasPrefix(".") && !$0.hasSuffix(".poster.jpg") } == [])
        }

        @Test("A photo whose metadata cannot be removed after Send is never sent; Edit draft brings it back")
        func photoMetadataFailure() async throws {
            let run = try Run()
            await run.model.launch()
            run.model.setRemovesMediaMetadata(true)
            let gate = Gate()
            run.model.photoWork.encode = { _, _, _ in
                await gate.pass()
                throw PhotoEncoder.EncodeError.unreadable
            }
            let source = AttachmentSamples.jpeg(width: 400, height: 300)
            await run.model.setDraftPhoto(source, name: "Lake.jpg", to: Self.peer)
            let message = try await run.send()
            await gate.open()
            try await run.wait("the failure") { run.receipt(message.id)?.kind == .failed }
            #expect(run.receipt(message.id)?.note == "The details could not be removed from “Lake.jpg”. Remove it or choose another photo.")
            #expect(run.sent.isEmpty)
            #expect(await run.model.editDraft(messageID: message.id) == .restored)
            #expect(run.model.attachmentDraft(for: Self.peer).photo?.source == source)
            try await run.wait("the draft says it too") { run.model.attachmentDraft(for: Self.peer).isBlocked }
            #expect(run.sent.isEmpty)
        }

        @Test("A photo or a video that was ready comes back as it was chosen when a picture beside it fails", arguments: [false, true])
        func readyBesidePending(isVideo: Bool) async throws {
            let run = try Run()
            await run.model.launch()
            run.model.setRemovesMediaMetadata(true)
            let gate = Gate()
            run.model.photoWork.encode = { data, quality, removed in
                // Only the picture beside the photo is asked for at Original.
                guard quality == .original else { return try await AttachmentDraft.encodePhoto(data, quality: quality, removingMetadata: removed) }
                await gate.pass()
                throw PhotoEncoder.EncodeError.unreadable
            }
            let source = AttachmentSamples.jpeg(width: 1_600, height: 1_200)
            let range = VideoRange(start: 2, end: 9)
            if isVideo {
                try await run.attachVideo(quality: .medium, range: range)
                await run.preparer.end(size: 300)
            } else {
                #expect(await run.model.setDraftPhoto(source, name: "Lake.heic", to: Self.peer) == .photo)
                var draft = run.model.attachmentDraft(for: Self.peer)
                draft.selectPhotoQuality(.medium)
                run.model.setAttachmentDraft(draft, for: Self.peer)
            }
            try await run.wait("the draft is ready") { run.model.attachmentDraft(for: Self.peer).isReady }
            #expect(run.model.addDraftPicture(AttachmentSamples.jpeg(width: 400, height: 300), name: "Map.jpg", to: Self.peer))
            let message = try await run.send()
            #expect(run.receipt(message.id)?.text == "Preparing photo…")
            // Nothing has its own name before everything is ready.
            #expect(run.files(of: message.id).allSatisfy { $0.hasPrefix(".") })
            await gate.open()
            try await run.wait("the failure") { run.receipt(message.id)?.kind == .failed }
            #expect(run.sent.isEmpty)
            #expect(await run.model.editDraft(messageID: message.id) == .restored)
            let draft = run.model.attachmentDraft(for: Self.peer)
            #expect(draft.files.map(\.name) == ["Map.jpg"])
            if isVideo {
                #expect(draft.video?.quality == .medium && draft.video?.range == range && draft.video?.name == "Lake.mov")
            } else {
                #expect(draft.photo?.quality == .medium && draft.photo?.source == source && draft.photo?.sourceName == "Lake.heic")
            }
        }

        // MARK: What the review of the feature found

        @Test("A picture beside the media loses its metadata at Try again when the option was turned on meanwhile", arguments: [false, true])
        func pictureBesideAtTryAgain(isReopened: Bool) async throws {
            var run = try Run()
            await run.model.launch()
            try await run.attachVideo()
            let picture = try MetadataSamples.photo(.jpeg, width: 400, height: 300)
            #expect(run.model.addDraftPicture(picture, name: "Map.jpg", to: Self.peer))
            let message = try await run.send()
            // It has no name of its own before the message may go, and its bytes are those that were added.
            #expect(run.files(of: message.id).allSatisfy { $0.hasPrefix(".") })
            await run.preparer.end(error: .failed)
            try await run.wait("the failure") { run.receipt(message.id)?.kind == .failed }
            if isReopened { run = try await run.killedAndReopened() }
            run.model.setRemovesMediaMetadata(true)
            let requests = await run.preparer.requests.count
            #expect(await run.model.retry(messageID: message.id))
            try await run.wait("the second preparation") { await run.preparer.requests.count == requests + 1 }
            await run.preparer.end()
            try await run.wait("it is sent") { run.sent.count == 1 }
            let files = try #require(run.sent.first?.fields.files)
            #expect(files.map(\.name) == ["Lake.mov", "Map.jpg"])
            #expect(try MetadataSamples.read(files[1].data)[kCGImagePropertyGPSDictionary] == nil)
            #expect(run.files(of: message.id).filter { $0.hasPrefix(".") && !$0.hasSuffix(".poster.jpg") } == [])
        }

        @Test("A picture beside the media goes as it was added when Remove metadata stays off")
        func pictureBesideUnchanged() async throws {
            let run = try Run()
            await run.model.launch()
            try await run.attachVideo()
            let picture = try MetadataSamples.photo(.jpeg, width: 400, height: 300)
            #expect(run.model.addDraftPicture(picture, name: "Map.jpg", to: Self.peer))
            try await run.send()
            await run.preparer.end()
            try await run.wait("it is sent") { run.sent.count == 1 }
            #expect(run.sent.first?.fields.files.last?.data == picture)
        }

        @Test("A picture beside the media opens its details once the message left, a file at once")
        func detailsOfHeldPicture() async throws {
            let run = try Run()
            await run.model.launch()
            var files = AttachmentDraft()
            _ = files.addFile(name: "North ridge.gpx", data: Data("ridge".utf8))
            run.model.setAttachmentDraft(files, for: Self.peer)
            try await run.attachVideo()
            #expect(run.model.addDraftPicture(AttachmentSamples.jpeg(width: 400, height: 300), name: "Map.jpg", to: Self.peer))
            let id = try await run.send().id
            func canOpen(_ name: String) throws -> Bool {
                let message = try #require(run.message(id))
                let attachment = try #require(message.attachments?.first { $0.name == name })
                #expect(attachment.size > 0)
                return run.model.canOpenDetails(of: attachment, of: message)
            }
            // The picture is ready, but its file has no name of its own yet.
            #expect(try canOpen("Map.jpg") == false)
            #expect(try canOpen("North ridge.gpx"))
            await run.preparer.end()
            try await run.wait("it is sent") { run.sent.count == 1 }
            #expect(try canOpen("Map.jpg"))
            #expect(try canOpen("North ridge.gpx"))
        }

        /// The ways a message ends while its file is still loaded.
        enum Ending: CaseIterable {
            case stopped, blocked, expired, expiredWhileClosed
        }

        @Test("Ended while the file was loaded, then closed: Edit draft brings back the rest", arguments: Ending.allCases)
        func lostWhileLoading(ending: Ending) async throws {
            let run = try Run()
            await run.model.launch()
            var files = AttachmentDraft()
            _ = files.addFile(name: "North ridge.gpx", data: Data("ridge".utf8))
            run.model.setAttachmentDraft(files, for: Self.peer)
            let (gate, file) = try (Gate(), run.picked())
            let choice = Task { await run.model.addVideo(name: "Video", to: Self.peer) { await gate.pass(); return file } }
            try await run.wait("the file is loaded") { await gate.arrivals == 1 }
            let message = try await run.send()
            switch ending {
            case .stopped: await run.model.stopSending(messageID: message.id)
            case .blocked: await run.model.block(Self.peer)
            case .expired:
                run.clock.time += 24 * 3_600
                run.model.expirePreparations()
            case .expiredWhileClosed: run.clock.time += 24 * 3_600
            }
            let next = try await run.killedAndReopened()
            if ending == .blocked { await next.model.unblock(Self.peer) }
            #expect(next.message(message.id)?.preparation?.canRetry == false)
            #expect(await next.model.retry(messageID: message.id) == false)
            #expect(await next.model.editDraft(messageID: message.id) == .restored)
            let draft = next.model.attachmentDraft(for: Self.peer)
            #expect(next.model.draft(for: Self.peer) == message.text && draft.files.map(\.name) == ["North ridge.gpx"] && draft.video == nil)
            #expect(next.messages.isEmpty && next.sent.isEmpty)
            await gate.open()
            _ = await choice.value
        }

        @Test("A picture that fails beside a video that is still loaded: Edit draft goes on loading, or leaves out what never came", arguments: 0 ..< 3)
        func pictureFailsWhileLoading(way: Int) async throws {
            var run = try Run()
            await run.model.launch()
            run.model.setRemovesMediaMetadata(true)
            let encoding = Gate()
            run.model.photoWork.encode = { _, _, _ in
                await encoding.pass()
                throw PhotoEncoder.EncodeError.unreadable
            }
            #expect(run.model.addDraftPicture(AttachmentSamples.jpeg(width: 400, height: 300), name: "Map.jpg", to: Self.peer))
            let (gate, file, first) = try (Gate(), run.picked(), run)
            let choice = Task {
                await first.model.addVideo(name: "Video", quality: .medium, to: Self.peer) {
                    await gate.pass()
                    if way == 1 { throw CocoaError(.fileReadUnknown) }
                    return file
                }
            }
            try await run.wait("the file is loaded") { await gate.arrivals == 1 }
            let message = try await run.send()
            await encoding.open()
            try await run.wait("the failure") { run.receipt(message.id)?.kind == .failed }
            switch way {
            case 0: break
            case 1:
                await gate.open()
                _ = await choice.value
            default: run = try await run.killedAndReopened()
            }
            #expect(await run.model.editDraft(messageID: message.id) == .restored)
            #expect(run.model.draft(for: Self.peer) == message.text && run.messages.isEmpty)
            #expect(run.model.attachmentDraft(for: Self.peer).files.map(\.name) == ["Map.jpg"])
            if way == 0 {
                // The video is in the tray again, and still on its way.
                #expect(run.model.attachmentDraft(for: Self.peer).video?.quality == .medium && run.model.isLoadingVideo(for: Self.peer))
                await gate.open()
                #expect(await choice.value == .added)
                #expect(run.model.attachmentDraft(for: Self.peer).video?.source?.name == "Lake.mov")
                try await run.wait("the draft is prepared") { await run.preparer.requests.count == 1 }
                await run.preparer.end()
            } else {
                #expect(run.model.attachmentDraft(for: Self.peer).video == nil)
                await gate.open()
                _ = await choice.value
            }
            #expect(run.sent.isEmpty)
        }

        @Test("Failed for a full disk, then its video never came: Edit draft instead of a Try again that does nothing", arguments: [false, true])
        func lostAfterFailure(isReopened: Bool) async throws {
            var run = try Run()
            await run.model.launch()
            run.model.setRemovesMediaMetadata(true)
            let encoding = Gate()
            run.model.photoWork.encode = { data, _, _ in
                await encoding.pass()
                return EncodedPhoto(data: data, format: "jpg")
            }
            #expect(run.model.addDraftPicture(AttachmentSamples.jpeg(width: 400, height: 300), name: "Map.jpg", to: Self.peer))
            let (gate, first) = (Gate(), run)
            let choice = Task {
                await first.model.addVideo(name: "Video", to: Self.peer) {
                    await gate.pass()
                    throw CocoaError(.fileReadUnknown)
                }
            }
            try await run.wait("the file is loaded") { await gate.arrivals == 1 }
            let id = try await run.send().id
            let folder = run.store.attachmentFiles.directory.appendingPathComponent(id.uuidString).path
            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder) }
            await encoding.open()
            try await run.wait("the failure") { run.receipt(id)?.kind == .failed }
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder)
            // The video can still come: Try again helps.
            #expect(run.message(id)?.preparation?.problem == .failed && run.receipt(id)?.canRetry == true)

            if isReopened { run = try await run.killedAndReopened() }
            await gate.open()
            _ = await choice.value
            #expect(run.message(id)?.preparation?.problem == .sourceMissing && run.receipt(id)?.canRetry == false)
            #expect(run.model.announcement?.text == "Couldn’t prepare video. Edit draft.")
            // Told once.
            let announced = run.model.announcement
            run.model.stopPreparation(of: id, problem: .sourceMissing)
            #expect(run.model.announcement == announced)
            #expect(await run.model.retry(messageID: id) == false)
            #expect(await run.model.editDraft(messageID: id) == .restored)
            let draft = run.model.attachmentDraft(for: Self.peer)
            #expect(draft.files.map(\.name) == ["Map.jpg"] && draft.video == nil && run.messages.isEmpty && run.sent.isEmpty)
        }

        @Test("Asked only because no relay was known: a relay that takes the message sends it, one that does not is named", arguments: [false, true])
        func relayReportedLater(takesIt: Bool) async throws {
            let run = try Run()
            await run.model.launch()
            try await run.attachVideo()
            let message = try await run.send()
            await run.preparer.end(size: 1_200_000)
            try await run.wait("the question") { run.receipt(message.id)?.kind == .directChoice }
            // The same answer says nothing new.
            let announced = run.model.announcement
            run.model.handle(.relay(RelaySelection(destination: Fixture.destination(8), name: nil, hops: 1)))
            for _ in 0 ..< 50 { await Task.yield() }
            #expect(run.receipt(message.id)?.kind == .directChoice && run.model.announcement == announced)

            run.model.handle(.relay(RelaySelection(destination: Fixture.destination(9), name: nil, hops: 1, transferLimit: takesIt ? 5_000 : 256)))
            if takesIt {
                try await run.wait("it is sent") { run.sent.map(\.id) == [message.id] }
                #expect(run.sent.first?.directOnly == false && run.message(message.id)?.preparation == nil)
            } else {
                try await run.wait("the limit is named") {
                    run.receipt(message.id)?.note == "1.2 MB is over the 256 KB relay limit. This message will wait for a direct link."
                }
                #expect(run.sent.isEmpty)
            }
        }

        @Test("A video that arrives after the identity was deleted leaves no file")
        func identityDeleted() async throws {
            let run = try Run()
            await run.model.launch()
            let (gate, file) = try (Gate(), run.picked())
            let choice = Task { await run.model.addVideo(name: "Video", to: Self.peer) { await gate.pass(); return file } }
            try await run.wait("the file is loaded") { await gate.arrivals == 1 }
            let message = try await run.send()
            let identity = IdentityStore(secrets: InMemoryKeychain(), account: "test")
            _ = try identity.loadOrCreate()
            run.model.enableIdentityDeletion(IdentityRemoval(identity: identity, directory: run.folder))
            #expect(await run.model.deleteIdentity())
            await gate.open()
            _ = await choice.value
            for _ in 0 ..< 50 { await Task.yield() }
            #expect(run.files(of: message.id).isEmpty && run.model.videoWork.sentChoices.isEmpty)
        }

        @Test("Delete chat while a photo is encoded and earlier messages are being sent leaves no file")
        func chatDeletedWhileEncoding() async throws {
            let run = try Run()
            await run.model.launch()
            for index in 0 ..< 5 { #expect(await run.model.send("Message \(index)", to: Self.peer)) }
            run.engine.stopDelay = .milliseconds(100)
            let begun = Gate()
            await begun.open()
            run.model.photoWork.encode = { data, _, _ in
                await begun.pass()
                // Ends as soon as the chat is gone, while the engine still stops the earlier messages.
                while await MainActor.run(body: { !run.messages.isEmpty }) { await Task.yield() }
                return EncodedPhoto(data: data, format: "jpg")
            }
            let source = AttachmentSamples.jpeg(width: 400, height: 300)
            #expect(await run.model.setDraftPhoto(source, name: "Lake.jpg", to: Self.peer) == .photo)
            let message = try await run.send()
            // Once for the draft, and once for the message.
            try await run.wait("the photo of the message is encoded") { await begun.arrivals == 2 }
            #expect(run.messages.dropLast().allSatisfy { $0.delivery?.isInProgress == true })
            _ = await run.model.deleteChat(with: Self.peer)
            try await run.settle()
            #expect(run.messages.isEmpty && run.files(of: message.id).isEmpty)
        }

        @Test("Not saved, not sent: with a full disk the message stays, keeps its source, and goes once later")
        func saveFails() async throws {
            let run = try Run()
            await run.model.launch()
            try await run.attachVideo()
            let message = try await run.send()
            let conversations = run.folder.appendingPathComponent("conversations").path
            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: conversations)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: conversations) }
            await run.preparer.end()
            try await run.wait("the failure") { run.receipt(message.id)?.kind == .failed || !run.sent.isEmpty }
            #expect(run.sent.isEmpty && run.model.storageError != nil && run.receipt(message.id)?.canRetry == true)
            #expect(run.files(of: message.id).allSatisfy { $0.hasPrefix(".") } && run.files(of: message.id).contains { $0.hasSuffix(".source") })

            // Closed now, the next opening sends it once.
            let next = try await run.killedAndReopened()
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o700], ofItemAtPath: next.folder.appendingPathComponent("conversations").path
            )
            try await next.wait("it is prepared again") { await next.preparer.requests.count == 1 }
            await next.preparer.end()
            try await next.wait("it is sent") { next.sent.map(\.id) == [message.id] }

            // Tried again with room on the disk, it is sent here too, without another preparation.
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: conversations)
            #expect(await run.model.retry(messageID: message.id))
            try await run.wait("it is sent") { run.sent.map(\.id) == [message.id] }
            #expect(await run.preparer.requests.count == 1)
        }

        @Test("A photo sent with Remove metadata on stays protected through a restart and Try again")
        func photoProtectedThroughRestart() async throws {
            let run = try Run()
            await run.model.launch()
            run.model.setRemovesMediaMetadata(true)
            let gate = Gate()
            run.model.photoWork.encode = { data, quality, removed in
                await gate.pass()
                return try await AttachmentDraft.encodePhoto(data, quality: quality, removingMetadata: removed)
            }
            let source = try MetadataSamples.photo(.jpeg, width: 400, height: 300)
            #expect(await run.model.setDraftPhoto(source, name: "Lake.jpg", to: Self.peer) == .photo)
            let message = try await run.send()
            await run.model.stopSending(messageID: message.id)
            let next = try await run.killedAndReopened()
            next.model.setRemovesMediaMetadata(false)
            #expect(await next.model.retry(messageID: message.id))
            try await next.wait("it is sent") { next.sent.count == 1 }
            let image = try #require(next.sent.first?.fields.image)
            #expect(try MetadataSamples.read(image.data)[kCGImagePropertyGPSDictionary] == nil)
            await gate.open()
        }

        // MARK: The store

        @Test("A store of version 1.0.0 opens with its chats, and is written the same way")
        func currentStore() throws {
            let run = try Run()
            let text = run.store.addOutbound(id: UUID(), to: Self.peer, text: "Hello", at: run.clock.time)
            run.store.updateOutbound(id: text.id, status: .delivered(at: run.clock.time))
            try run.store.flush()
            // Nothing new is written for a message that is not being prepared.
            #expect(try conversationFiles(run.folder).allSatisfy { try !String(contentsOf: $0, encoding: .utf8).contains("preparation") })
            let next = try Run(clock: run.clock, previous: run.folder)
            #expect(next.store.messages(with: Self.peer) == run.store.messages(with: Self.peer))
        }

        @Test("Version 1.0.0, which does not know the preparation, sends nothing of such a message", arguments: [false, true])
        func olderVersion(isAsking: Bool) async throws {
            let run = try Run()
            await run.model.launch()
            try await run.attachVideo()
            let message = try await run.send()
            if isAsking {
                await run.preparer.end(size: 1_200_000)
                try await run.wait("the question") { run.receipt(message.id)?.kind == .directChoice }
            }
            // As that version reads the store: without the field.
            for file in try conversationFiles(run.folder) {
                let stripped = Self.removingPreparation(try JSONSerialization.jsonObject(with: Data(contentsOf: file)))
                try JSONSerialization.data(withJSONObject: stripped).write(to: file)
            }
            let old = try await run.killedAndReopened()
            #expect(old.message(message.id)?.preparation == nil)
            try await old.wait("it fails") { old.message(message.id)?.delivery?.isInProgress == false }
            #expect(old.message(message.id)?.delivery == .failed(reason: "The attachments are no longer on this device"))
            #expect(await old.model.retry(messageID: message.id) == false)
            #expect(old.order.isEmpty)
        }

        /// The files with the conversations of a store.
        private func conversationFiles(_ folder: URL) throws -> [URL] {
            let found = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
            let files = found.filter { $0.pathExtension == "json" && $0.deletingLastPathComponent().lastPathComponent != "store" }
            try #require(!files.isEmpty)
            return files
        }

        /// A decoded JSON value without every key `preparation` in it.
        private static func removingPreparation(_ value: Any) -> Any {
            if let object = value as? [String: Any] {
                return object.filter { $0.key != "preparation" }.mapValues(removingPreparation)
            }
            return (value as? [Any])?.map(removingPreparation) ?? value
        }

        // MARK: Screen and background

        @Test("The screen stays on and time in the background is asked for while a sent message is prepared, not for a draft")
        func staysAwake() async throws {
            let run = try Run()
            await run.model.launch()
            let holder = RecordingActivityHolder()
            run.model.backgroundActivity = BackgroundActivityPolicy(
                holder: holder, clock: StoppedClock(), scope: .cutOffByLock, counts: { _ in false }
            )
            try await run.attachVideo()
            #expect(!holder.isHeld)
            let message = try await run.send()
            #expect(holder.isHeld && run.model.hasOutboundWorkInFlight(at: run.clock.time))
            // Losing the server does not end work that needs none.
            run.model.handle(.connection(.disconnected))
            #expect(holder.isHeld)
            await run.model.stopSending(messageID: message.id)
            #expect(!holder.isHeld)
            await run.preparer.end()
            #expect(await run.model.retry(messageID: message.id))
            #expect(holder.isHeld)
            try await run.wait("the preparation starts again") { await run.preparer.requests.count == 2 }
            await run.preparer.end()
            try await run.wait("it is sent") { run.message(message.id)?.preparation == nil }
            try await run.wait("the preparation holds nothing") { !holder.isHeld }
        }
    }
}
