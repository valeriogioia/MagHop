// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

// Sample data of the mock engine, in debug builds only.
#if DEBUG
import Foundation
import os
import RNSKit

/// The boards about files and our own radio (design/radio-send), opened with the mock engine and
/// `--screen radio-send-…`: Maya Chen's chat with a radio that says it is on and sends nothing, and
/// a saved server that does not answer.
public enum RadioSendBoard: String, CaseIterable, Sendable {
    /// The draft, with Radio time unavailable beside the size.
    case draft = "radio-send-draft"
    /// Send by radio? over the draft.
    case question = "radio-send-question"
    /// The draft of a file that is too large for the radio.
    case largeDraft = "radio-send-large-draft"
    /// File too large for radio over the draft.
    case large = "radio-send-large"
    /// Review under a message sent before the server was lost.
    case review = "radio-send-review"
    /// Send by radio? about that message.
    case sent = "radio-send-sent"
    /// Review under a message whose file is too large for the radio.
    case reviewLarge = "radio-send-review-large"
    /// File too large for radio about that message.
    case sentLarge = "radio-send-sent-large"
    /// Waiting for server.
    case waiting = "radio-send-waiting"
    /// Message info of that message.
    case info = "radio-send-info"
    /// Message info of a message that waits for the decision.
    case reviewInfo = "radio-send-review-info"
    /// Radio limit reached, with the next try.
    case limit = "radio-send-limit"
    /// Message info of that message.
    case limitInfo = "radio-send-limit-info"
    /// No server within 24 hours.
    case expired = "radio-send-expired"
    /// A text without an answer by radio, with no server saved.
    case textWaiting = "radio-send-text-waiting"
    /// Message info of that text.
    case textWaitingInfo = "radio-send-text-waiting-info"
    /// That text after its 24 hours.
    case textExpired = "radio-send-text-expired"
    /// Message info of that text.
    case textExpiredInfo = "radio-send-text-expired-info"
    /// A text that waits with a radio that may only receive.
    case textListening = "radio-send-text-listening"
    /// A text that waits with a radio that was turned off.
    case textAway = "radio-send-text-away"
    /// A text that waits with neither a radio nor a server saved.
    case textRemoved = "radio-send-text-removed"
    /// A text without an answer by radio, with a saved server that does not answer.
    case textServer = "radio-send-text-server"
    /// A text that nothing could send within its 24 hours.
    case textUnsent = "radio-send-text-unsent"
    /// Message info of these texts.
    case textListeningInfo = "radio-send-text-listening-info"
    case textAwayInfo = "radio-send-text-away-info"
    case textRemovedInfo = "radio-send-text-removed-info"
    case textServerInfo = "radio-send-text-server-info"
    case textUnsentInfo = "radio-send-text-unsent-info"
    /// Connection with the radio.
    case connection = "radio-send-connection"

    /// The board named by a `--screen` value, if any.
    public init?(screen: String?) {
        guard let screen, let board = Self(rawValue: screen) else { return nil }
        self = board
    }

    /// Maya Chen, whose chat is shown.
    public static let peer = DemoReferences.maya

    /// Whether Message info is shown over the chat.
    public var isInfo: Bool { self == .info || rawValue.hasSuffix("-info") }

    /// Whether the message is a text, without a server that carries it.
    private var isText: Bool { rawValue.hasPrefix("radio-send-text-") }

    /// Whether the 24 hours of the text are over.
    private var isExpired: Bool { [.textExpired, .textExpiredInfo, .textUnsent, .textUnsentInfo].contains(self) }

    /// Whether the text never left.
    private var isUnsent: Bool {
        [.textListening, .textListeningInfo, .textRemoved, .textRemovedInfo, .textUnsent, .textUnsentInfo].contains(self)
    }

    /// When the chat of the board happened, at `now`: a day ago for a text whose 24 hours ended.
    public func chatTime(now: Date) -> Date {
        isExpired ? now.addingTimeInterval(-StoredMessage.retryWindow - 360) : now
    }

    /// Whether the chat presses Send by itself.
    public var pressesSend: Bool { self == .question || self == .large }

    /// Whether the chat presses Review by itself.
    public var pressesReview: Bool { self == .sent || self == .sentLarge }

    /// Whether the file is in the draft.
    private var isDraft: Bool { [.draft, .question, .largeDraft, .large].contains(self) }

    /// SF8 at 125 kHz where 10 % of an hour is allowed.
    private static let settings = RNodeSettings(frequency: 869_525_000, bandwidth: 125_000, txPower: 14, spreadingFactor: 8, codingRate: 5)

    /// Adds the chat to a mock store, once.
    public static func seed(_ store: MessengerStore, now: Date) {
        guard store.messages(with: peer).isEmpty else { return }
        _ = store.recordAnnouncement(PeerAnnouncement(
            destination: peer, displayName: DemoReferences.mayaName, identityHash: Data(repeating: 0x6D, count: 16),
            heardAt: now.addingTimeInterval(-660), hops: 1, rawPacket: Data("mock-announce".utf8) + peer
        ))
        /// Adds a message of hers, some seconds ago.
        func receive(_ text: String, _ age: Double) {
            let date = now.addingTimeInterval(-age)
            _ = store.addInbound(InboundMessage(
                messageHash: Data(text.utf8.prefix(16)) + peer, source: peer, sentAt: date, receivedAt: date,
                title: "", content: text, signature: .valid, route: .direct
            ), read: true)
        }
        receive("Did you find the route to the cabin?", 840)
        let id = UUID()
        let date = now.addingTimeInterval(-720)
        _ = store.addOutbound(id: id, to: peer, text: "Yes! The north trail is clear.", at: date)
        _ = store.updateOutbound(id: id, status: .sent(at: date))
        _ = store.updateOutbound(id: id, status: .delivered(at: date.addingTimeInterval(3)))
        receive("Did you save it?", 660)
    }

    /// The radio of the board: it is on at once and takes packets without sending them.
    ///
    /// It belongs to an engine of its own that never starts, because the mock engine has no radio. The
    /// server counts as gone at once.
    ///
    /// - Parameter board: The board, for one whose radio may only receive.
    @MainActor
    public static func addRadio(to model: MessengerModel, for board: RadioSendBoard? = nil) {
        model.serverGraceTime = 0.5
        let identity = Identity()
        let engine = LXMFMessengerEngine(identity: identity)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DemoRadio-\(UUID().uuidString)")
        let radio = RadioModel(engine: engine, directory: folder, store: RadioStore()) { DemoRadioLine(settings: $0.settings) }
        var settings = settings
        if board == .textListening || board == .textListeningInfo { settings.frequency = 868_650_000 }
        radio.use(RadioConfiguration(way: .bluetooth(id: UUID(), name: "RNode 4A2F"), settings: settings))
        model.radio = radio
    }

    /// Brings the file into the draft or the chat, once the radio is on.
    @MainActor
    public func prepare(_ model: MessengerModel) async {
        ContactsModel.shared(for: model).save(Self.peer)
        guard self != .connection else { return }
        guard !isText else {
            await prepareText(model)
            return
        }
        let isLarge = [.largeDraft, .large, .reviewLarge, .sentLarge].contains(self)
        var draft = AttachmentDraft()
        _ = draft.addFile(name: "Trail map.pdf", data: Data((0 ..< (isLarge ? 680_000 : 24_000)).map { _ in UInt8.random(in: 0 ... 255) }))
        guard !isDraft else {
            model.setDraft("Here it is.", for: Self.peer)
            model.setAttachmentDraft(draft, for: Self.peer)
            return
        }
        for _ in 0 ..< 40 where model.connectionPhase == .connected || model.radio?.isReady != true {
            try? await Task.sleep(for: .milliseconds(100))
        }
        let isDecided = [.waiting, .info, .limit, .limitInfo, .expired].contains(self)
        let byRadio = self == .limit || self == .limitInfo
        await model.send(
            "Here it is.", attachments: draft, sendDirectly: false, byRadio: isDecided ? byRadio : nil, to: Self.peer
        )
        guard let id = model.messages(with: Self.peer).last?.id else { return }
        try? await Task.sleep(for: .milliseconds(300))
        switch self {
        case .waiting, .info: model.handle(.outboundSchedule(id: id, .waitingForServer))
        case .limit, .limitInfo: model.handle(.outboundSchedule(id: id, .waitingForAirtime(until: Date().addingTimeInterval(1500))))
        case .expired: model.handle(.outbound(id: id, status: .failed(reason: "No server route within 24 hours")))
        default: break
        }
    }

    /// Brings a text into the chat: one that the radio sent three times, the last time three minutes after the
    /// first, or one that never left. Ends its time where the board shows that.
    @MainActor
    private func prepareText(_ model: MessengerModel) async {
        let keepsServer = self == .textServer || self == .textServerInfo
        if !keepsServer { model.settings.servers = .none }
        for _ in 0 ..< 40 where model.radio?.isReady != true || keepsServer && model.connectionPhase == .connected {
            try? await Task.sleep(for: .milliseconds(100))
        }
        let id = UUID()
        let now = Date()
        let sentAt = chatTime(now: now).addingTimeInterval(isExpired ? 0 : -300)
        _ = model.store.addOutbound(id: id, to: Self.peer, text: "Yes, I saved it.", at: sentAt)
        if isUnsent {
            model.handle(.outbound(id: id, status: .queued))
        } else {
            model.handle(.outbound(id: id, status: .sent(at: sentAt)))
            model.handle(.outboundAttempt(id: id, at: sentAt.addingTimeInterval(180)))
            model.handle(.outboundSchedule(id: id, .waitingForContact))
        }
        switch self {
        case .textAway, .textAwayInfo: model.radio?.disconnect()
        case .textRemoved, .textRemovedInfo, .textUnsent, .textUnsentInfo: model.radio?.remove()
        default: break
        }
        if isExpired { model.handle(.outbound(id: id, status: .failed(reason: "No server route within 24 hours"))) }
        model.reloadConversation(Self.peer)
    }
}

/// A radio that is on from the start and loses every packet.
private final class DemoRadioLine: RadioLine {
    let settings: RNodeSettings
    private let continuation = OSAllocatedUnfairLock<AsyncStream<RadioConnection.Event>.Continuation?>(initialState: nil)

    /// Creates a radio with these settings.
    init(settings: RNodeSettings) {
        self.settings = settings
    }

    var reading: RadioReading? { RadioReading(settings: settings) }

    func start() -> AsyncStream<RadioConnection.Event> {
        let (stream, continuation) = AsyncStream<RadioConnection.Event>.makeStream()
        self.continuation.withLock { $0 = continuation }
        continuation.yield(.session(.ready(settings)))
        return stream
    }

    func send(_ packet: Data) throws(RNodeSession.SendError) -> Date { Date().addingTimeInterval(1) }

    func stop() {
        continuation.withLock { $0 }?.yield(.closed(nil))
    }
}
#endif
