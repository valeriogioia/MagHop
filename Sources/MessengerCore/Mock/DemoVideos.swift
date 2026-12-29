// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

// Sample data of the mock engine, in debug builds only.
#if DEBUG
import Foundation
import RNSKit

/// The videos of the `mvp-video-*` boards, for screenshots with the mock engine: a drawn sample
/// clip (`SampleVideo`) that takes the same way through the app as a real one.
@MainActor
public enum DemoVideos {
    /// Maya Chen, a saved contact.
    public static let maya = DemoReferences.maya
    /// The name of the clip.
    public static let name = "Lake trail.mov"

    /// How a tool answers in place of the real one.
    public enum Behavior: Sendable {
        /// As it does.
        case real
        /// It never ends.
        case hold
        /// It fails, or says that the clip does not play here.
        case fail
        /// It cannot remove the details of the clip (Remove metadata).
        case keepDetails
        /// The file it makes is larger than a message can be.
        case tooLarge
    }

    /// Adds Maya's conversation with two texts, once.
    public static func seed(_ store: MessengerStore, now: Date) {
        guard store.messages(with: maya).isEmpty else { return }
        _ = store.recordAnnouncement(PeerAnnouncement(
            destination: maya, displayName: DemoReferences.mayaName, identityHash: Data(repeating: maya[maya.startIndex], count: 16),
            heardAt: now.addingTimeInterval(-60), hops: 1, rawPacket: Data("mock-announce".utf8) + maya
        ))
        for (index, text) in ["How does the trail look?", "The one by the lake. Is the bridge open?"].enumerated() {
            let date = now.addingTimeInterval(Double(index - 3) * 60)
            _ = store.addInbound(InboundMessage(
                messageHash: Data(repeating: 0xB4, count: 31) + Data([UInt8(index)]), source: maya, sentAt: date, receivedAt: date,
                title: "", content: text, signature: .valid, route: .direct
            ), read: true)
        }
        store.markRead(maya)
    }

    /// The tools of the model, held or failing as the state asks; a preparation answers after
    /// `delay` seconds, so that Send can come first.
    public static func tools(checks: Behavior = .real, preparations: Behavior = .real, delay: Double = 0) -> VideoTools {
        VideoTools(inspector: DemoInspector(behavior: checks), preparer: DemoPreparer(behavior: preparations, delay: delay))
    }

    /// Selects a relay that takes messages up to 256 KB, too few for the clip.
    public static func selectSmallRelay(in model: MessengerModel) {
        model.handle(.relay(RelaySelection(destination: Data(repeating: 0xC4, count: 16), name: "North Ridge", hops: 2, transferLimit: 256)))
    }

    /// Writes the clip to a temporary file.
    public static func clip(width: Int, height: Int, duration: Double = 18) async throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DemoVideos", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try await SampleVideo.write(to: url, options: .init(
            duration: duration, width: width, height: height, captureDate: Date(timeIntervalSince1970: 1_797_000_000),
            place: .init(latitude: 46.6, longitude: 12.2), captions: [.init("The bridge is open again.", start: 0, end: duration)],
            bitRate: 1_500_000
        ))
        return url
    }

    /// Receives the clip from Maya, with a caption, as if it came from the network.
    public static func receive(_ url: URL, name: String = DemoVideos.name, caption: String, in model: MessengerModel) throws {
        model.handle(.received(InboundMessage(
            messageHash: Data(repeating: 0xB5, count: 32), source: maya, sentAt: Date(), receivedAt: Date(), title: "",
            content: caption, signature: .valid, route: .direct,
            attachments: LXMFAttachmentFields(files: [.init(name: name, data: try Data(contentsOf: url))])
        )))
    }

    /// Puts the clip into Maya's draft; `isHeld` gives it the name whose sending never ends, and
    /// `isFromFiles` puts it there as one chosen in Files.
    public static func attach(_ url: URL, isHeld: Bool = false, isFromFiles: Bool = false, in model: MessengerModel) async {
        let name = isHeld ? MockMessengerEngine.heldFileName : Self.name
        await model.addVideo(name: name, isFromFiles: isFromFiles, to: maya) { try PickedVideo(copying: url, name: name) }
    }
}

/// The real check, held or answering that the clip does not play.
private struct DemoInspector: VideoInspecting {
    let behavior: DemoVideos.Behavior
    private let real = VideoInspector()

    init(behavior: DemoVideos.Behavior) {
        self.behavior = behavior
    }

    func isCandidate(name: String) -> Bool {
        real.isCandidate(name: name)
    }

    func inspect(_ url: URL, name: String) async -> VideoVerdict {
        switch behavior {
        case .real, .keepDetails, .tooLarge: return await real.inspect(url, name: name)
        case .fail: return .unsupported
        case .hold:
            try? await Task.sleep(for: .seconds(3600))
            return .unsupported
        }
    }

    func poster(of url: URL, name: String, at time: Double, maximumPixelSize: Int) async -> Data? {
        await real.poster(of: url, name: name, at: time, maximumPixelSize: maximumPixelSize)
    }
}

/// The real preparation, held, late or failing.
private struct DemoPreparer: VideoPreparing {
    let behavior: DemoVideos.Behavior
    /// The seconds before it answers.
    let delay: Double
    private let real = VideoPreparer()

    init(behavior: DemoVideos.Behavior, delay: Double) {
        self.behavior = behavior
        self.delay = delay
    }

    func importVideo(from url: URL, name: String) async throws -> VideoSource {
        try await real.importVideo(from: url, name: name)
    }

    func prepare(_ request: VideoPreparationRequest, progress: @escaping @Sendable (Double) -> Void) async throws -> PreparedVideo {
        if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
        switch behavior {
        case .real: return try await real.prepare(request, progress: progress)
        case .tooLarge:
            let prepared = try await real.prepare(request, progress: progress)
            let file = try FileHandle(forWritingTo: prepared.url)
            defer { try? file.close() }
            try file.truncate(atOffset: UInt64(AttachmentLimitDecision.maximumMessageSize))
            var facts = prepared.facts
            facts.size = AttachmentLimitDecision.maximumMessageSize
            return PreparedVideo(request: request, url: prepared.url, name: prepared.name, facts: facts)
        case .fail: throw VideoPreparationError.failed
        case .keepDetails: throw VideoPreparationError.metadataNotRemoved
        case .hold:
            try await Task.sleep(for: .seconds(3600))
            throw CancellationError()
        }
    }

    func discard(_ source: VideoSource) async {
        await real.discard(source)
    }

    func removeLeftovers() async {
        await real.removeLeftovers()
    }
}
#endif
