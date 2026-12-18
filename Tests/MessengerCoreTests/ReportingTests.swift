// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

/// Records the requests a fake transport received and answers them from a script.
private final class FakeReportTransport: @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [(Int, String, [String: String])]
    private var received: [URLRequest] = []
    private let failure: URLError?

    /// Creates a transport that answers with `answers` in order, or fails with `failure`.
    init(_ answers: [(Int, String, [String: String])] = [], failure: URLError? = nil) {
        self.answers = answers
        self.failure = failure
    }

    /// The requests so far.
    var requests: [URLRequest] {
        lock.withLock { received }
    }

    /// The transport closure for `HTTPSReportSubmitter`.
    var transport: HTTPSReportSubmitter.Transport {
        { [self] request in
            let answer: (Int, String, [String: String]) = lock.withLock {
                received.append(request)
                return answers.isEmpty ? (202, "", [:]) : answers.removeFirst()
            }
            if let failure {
                throw failure
            }
            let response = HTTPURLResponse(url: request.url!, statusCode: answer.0, httpVersion: "HTTP/1.1", headerFields: answer.2)!
            return (Data(answer.1.utf8), response)
        }
    }
}

@MainActor
@Suite("Reporting")
struct ReportingTests {
    typealias Harness = BlockingModelTests.Harness
    nonisolated static let peer = BlockingModelTests.peer
    nonisolated static let now = BlockingModelTests.now

    /// A model with two messages from the peer and one reply.
    func conversation() async throws -> (Harness, [StoredMessage]) {
        let harness = try await Harness()
        harness.receive("First", hash: 1)
        harness.receive("Second", hash: 2)
        #expect(await harness.model.send("Reply", to: Self.peer))
        return (harness, harness.model.messages(with: Self.peer))
    }

    /// A report of fixed content, for the request tests.
    nonisolated static func sampleReport() -> AbuseReport {
        AbuseReport(
            id: "0b1c2d3e-4f50-4617-8899-aabbccddeeff", createdAt: "2027-01-15T08:00:00Z",
            reportedDestination: Data(repeating: 0x11, count: 16).hex, reason: .spam, note: nil, messages: []
        )
    }

    // MARK: - Builder

    @Test("The report holds exactly the reason, the trimmed note and the selected inbound messages, in a stable JSON shape")
    func builderShape() async throws {
        let (harness, messages) = try await conversation()
        let inbound = harness.model.reportableMessages(about: Self.peer)
        #expect(inbound.map(\.text) == ["First", "Second"])
        var draft = harness.model.startReport(about: Self.peer, message: inbound[1].id)
        #expect(draft.highlightedMessageID == inbound[1].id)
        #expect(draft.selectedMessageIDs.isEmpty)
        #expect(!draft.canReview)
        draft.reason = .harassment
        draft.note = "  Keeps writing  \n"
        draft.includeHighlightedMessage()
        harness.model.updateReportDraft(draft)

        let report = try ReportBuilder.build(draft, conversation: messages, createdAt: Self.now)
        #expect(report.version == 1)
        #expect(report.id == draft.submissionID.uuidString.lowercased())
        #expect(report.reportedDestination == Self.peer.hex)
        #expect(report.note == "Keeps writing")
        #expect(report.messages.map(\.text) == ["Second"])
        #expect(report.messages.first?.direction == "incoming")
        #expect(report.createdAt == "2027-01-15T08:00:00Z")

        let json = try #require(try JSONSerialization.jsonObject(with: report.canonicalBody()) as? [String: Any])
        #expect(Set(json.keys) == ["version", "id", "createdAt", "reportedDestination", "reason", "note", "messages"])
        let body = String(decoding: try report.canonicalBody(), as: UTF8.self)
        #expect(body.hasPrefix("{\"createdAt\":"))
        #expect(!body.contains("appVersion"))
        let message = try #require((json["messages"] as? [[String: Any]])?.first)
        #expect(Set(message.keys) == ["id", "sentAt", "direction", "text", "attachments"])

        // An empty note is left out.
        draft.note = "   "
        let bare = try ReportBuilder.build(draft, conversation: messages, createdAt: Self.now)
        #expect(bare.note == nil)
        #expect(!String(decoding: try bare.canonicalBody(), as: UTF8.self).contains("note"))
    }

    @Test("Selected messages of other conversations are ignored; limits are enforced")
    func builderLimits() async throws {
        let (harness, messages) = try await conversation()
        var draft = ReportDraft(destination: Self.peer)
        #expect(throws: ReportBuildError.missingReason) {
            try ReportBuilder.build(draft, conversation: messages, createdAt: Self.now)
        }
        draft.reason = .other
        harness.receive("Elsewhere", from: BlockingModelTests.other, hash: 9)
        let foreign = try #require(harness.model.messages(with: BlockingModelTests.other).first)
        draft.selectedMessageIDs = [foreign.id]
        #expect(try ReportBuilder.build(draft, conversation: messages + [foreign], createdAt: Self.now).messages.isEmpty)

        draft.note = String(repeating: "a", count: AbuseReport.maximumNoteLength + 1)
        #expect(throws: ReportBuildError.noteTooLong(length: AbuseReport.maximumNoteLength + 1)) {
            try ReportBuilder.build(draft, conversation: messages, createdAt: Self.now)
        }
        draft.note = ""
        #expect(ReportBuilder.truncated(String(repeating: "é", count: 5000), to: 4000).unicodeScalars.count == 4000)
        #expect(ReportBuilder.truncated("short", to: 4000) == "short")
    }

    @Test("The id stays across retries of the same evidence and changes when the evidence changes")
    func submissionID() {
        var draft = ReportDraft(destination: Self.peer)
        draft.reason = .spam
        let first = draft.submissionID
        draft.alsoBlock = false
        #expect(draft.submissionID == first)
        draft.note = "More"
        #expect(draft.submissionID != first)
        let second = draft.submissionID
        draft.selectedMessageIDs = [UUID()]
        #expect(draft.submissionID != second)
    }

    @Test("The preview shows every field, the reporter's own address and what else is sent")
    func preview() async throws {
        let (harness, _) = try await conversation()
        var draft = harness.model.startReport(about: Self.peer)
        draft.reason = .spam
        draft.selectedMessageIDs = Set(harness.model.reportableMessages(about: Self.peer).map(\.id))
        harness.model.updateReportDraft(draft)
        let text = try #require(harness.model.reportPreviewText(about: Self.peer))
        #expect(text.contains("To: MagHop moderators (abuse@maghop.app)"))
        #expect(text.contains("From: your MagHop address \(BlockingModelTests.own.hex)"))
        #expect(text.contains("Reported address: \(Self.peer.hex)"))
        #expect(text.contains("Reason: Spam") || text.contains("Reason: \(ReportReason.spam.title)"))
        #expect(text.contains("Note: None"))
        #expect(text.contains("First") && text.contains("Second") && !text.contains("Reply"))
        #expect(text.hasSuffix(ReportPreview.signingNotice))
        #expect(ReportPreview.signingNotice.contains("your MagHop address"))
        #expect(ReportPreview.signingNotice.contains("public key and signature"))
        #expect(ReportPreview.signingNotice.contains("reply to this address over LXMF"))
    }

    // MARK: - Request

    @Test("The proof of work and the Ed25519 signature cover SHA-256 of body and nonce")
    func proofAndSignature() async throws {
        let identity = Identity()
        let report = Self.sampleReport()
        let request = try await ReportRequestBuilder.request(for: report, identity: identity, bits: 8)
        #expect(request.body == (try report.canonicalBody()))
        #expect(request.nonce.count == 8)
        #expect(ReportRequestBuilder.isValidProof(body: request.body, nonce: request.nonce, bits: 8))
        #expect(ReportRequestBuilder.leadingZeroBits(ReportRequestBuilder.digest(body: request.body, nonce: request.nonce)) >= 8)
        #expect(request.publicKey == identity.publicKey)
        #expect(ReportRequestBuilder.verify(body: request.body, nonce: request.nonce, signature: request.signature, publicKey: identity.publicKey))
        var tampered = request.body
        tampered.append(0x20)
        #expect(!ReportRequestBuilder.verify(body: tampered, nonce: request.nonce, signature: request.signature, publicKey: identity.publicKey))
        #expect(!ReportRequestBuilder.verify(body: request.body, nonce: request.nonce, signature: request.signature, publicKey: Identity().publicKey))

        let headers = request.headers
        #expect(headers["X-MagHop-Key"] == identity.publicKey.hex)
        #expect(headers["X-MagHop-Key"]?.count == 128)
        #expect(headers["X-MagHop-PoW"] == request.nonce.hex)
        #expect(headers["X-MagHop-Signature"] == request.signature.hex)
        #expect(Set(headers.keys) == ["X-MagHop-Key", "X-MagHop-PoW", "X-MagHop-Signature"])
    }

    @Test("Leading zero bits are counted across bytes")
    func leadingZeroBits() {
        #expect(ReportRequestBuilder.leadingZeroBits(Data([0x00, 0x00, 0x80])) == 16)
        #expect(ReportRequestBuilder.leadingZeroBits(Data([0x00, 0x01])) == 15)
        #expect(ReportRequestBuilder.leadingZeroBits(Data([0xFF])) == 0)
        #expect(ReportRequestBuilder.leadingZeroBits(Data(count: 4)) == 32)
    }

    // MARK: - HTTPS submitter

    @Test("A 202 is accepted after one POST with the signed headers")
    func httpsAccepted() async throws {
        let fake = FakeReportTransport([(202, "", [:])])
        let submitter = HTTPSReportSubmitter(identity: Identity(), proofOfWorkBits: 4, transport: fake.transport)
        let receipt = try await submitter.submit(Self.sampleReport())
        #expect(receipt.reportID == Self.sampleReport().id)
        let request = try #require(fake.requests.first)
        #expect(fake.requests.count == 1)
        #expect(request.httpMethod == "POST")
        #expect(request.url == SupportContact.reportEndpoint)
        #expect(request.timeoutInterval == 20)
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(request.value(forHTTPHeaderField: "X-MagHop-Key")?.count == 128)
        #expect(request.value(forHTTPHeaderField: "X-MagHop-Install") == nil)
        let nonce = try #require(Data(hex: request.value(forHTTPHeaderField: "X-MagHop-PoW") ?? ""))
        #expect(ReportRequestBuilder.isValidProof(body: request.httpBody ?? Data(), nonce: nonce, bits: 4))
    }

    @Test("pow_required is retried once with the asked difficulty, never more")
    func httpsProofOfWorkRetry() async throws {
        let asked = "{\"error\":\"pow_required\",\"bits\":6}"
        let fake = FakeReportTransport([(401, asked, [:]), (202, "", [:])])
        let submitter = HTTPSReportSubmitter(identity: Identity(), proofOfWorkBits: 2, transport: fake.transport)
        _ = try await submitter.submit(Self.sampleReport())
        #expect(fake.requests.count == 2)
        #expect(fake.requests[0].httpBody == fake.requests[1].httpBody)
        let nonce = try #require(Data(hex: fake.requests[1].value(forHTTPHeaderField: "X-MagHop-PoW") ?? ""))
        #expect(ReportRequestBuilder.isValidProof(body: fake.requests[1].httpBody ?? Data(), nonce: nonce, bits: 6))

        let twice = FakeReportTransport([(401, asked, [:]), (401, "{\"error\":\"pow_required\",\"bits\":8}", [:])])
        let stubborn = HTTPSReportSubmitter(identity: Identity(), proofOfWorkBits: 2, transport: twice.transport)
        await #expect(throws: ReportSubmissionError.unavailable) { try await stubborn.submit(Self.sampleReport()) }
        #expect(twice.requests.count == 2)

        let tooHard = FakeReportTransport([(401, "{\"error\":\"pow_required\",\"bits\":40}", [:])])
        let refused = HTTPSReportSubmitter(identity: Identity(), proofOfWorkBits: 2, transport: tooHard.transport)
        await #expect(throws: ReportSubmissionError.unavailable) { try await refused.submit(Self.sampleReport()) }
        #expect(tooHard.requests.count == 1)
    }

    @Test("Responses map to the board states")
    func httpsInterpretation() {
        typealias S = HTTPSReportSubmitter
        #expect(S.interpret(status: 202, body: Data(), retryAfter: nil) == .accepted)
        #expect(S.interpret(status: 400, body: Data("{\"error\":\"invalid\"}".utf8), retryAfter: nil) == .failed(.invalid))
        #expect(S.interpret(status: 400, body: Data("{\"error\":\"stale\"}".utf8), retryAfter: nil) == .stale)
        #expect(S.interpret(status: 401, body: Data("{\"error\":\"invalid\"}".utf8), retryAfter: nil) == .failed(.invalid))
        #expect(S.interpret(status: 403, body: Data("{\"error\":\"invalid\"}".utf8), retryAfter: nil) == .failed(.invalid))
        #expect(S.interpret(status: 409, body: Data("{\"error\":\"conflict\"}".utf8), retryAfter: nil) == .accepted)
        #expect(S.interpret(status: 401, body: Data("{\"error\":\"pow_required\",\"bits\":22}".utf8), retryAfter: nil) == .proofOfWorkRequired(22))
        #expect(S.interpret(status: 413, body: Data("{\"error\":\"too_large\"}".utf8), retryAfter: nil) == .failed(.tooLarge))
        #expect(S.interpret(status: 429, body: Data("{\"error\":\"rate_limited\"}".utf8), retryAfter: "120") == .failed(.rateLimited(retryAfter: 120)))
        #expect(S.interpret(status: 429, body: Data(), retryAfter: nil) == .failed(.rateLimited(retryAfter: nil)))
        #expect(S.interpret(status: 503, body: Data("{\"error\":\"unavailable\"}".utf8), retryAfter: nil) == .failed(.unavailable))
        #expect(S.interpret(status: 500, body: Data("<html>".utf8), retryAfter: nil) == .failed(.unavailable))
        #expect(S.interpret(status: 400, body: Data("{\"error\":\"pow_required\",\"bits\":22}".utf8), retryAfter: nil) == .proofOfWorkRequired(22))

        #expect(S.map(URLError(.notConnectedToInternet)) == .offline)
        #expect(S.map(URLError(.cannotFindHost)) == .offline)
        #expect(S.map(URLError(.timedOut)) == .unconfirmed)
        #expect(S.map(URLError(.networkConnectionLost)) == .unconfirmed)
        #expect(S.map(URLError(.cancelled)) == .cancelled)
        #expect(S.map(URLError(.badServerResponse)) == .unavailable)
        #expect(ReportSubmissionError.offline.isOffline)
    }

    @Test("stale is resent once with a fresh time and the same id; a second stale means the clock is off")
    func httpsStale() async throws {
        let stale = "{\"error\":\"stale\"}"
        let fake = FakeReportTransport([(400, stale, [:]), (202, "", [:])])
        let submitter = HTTPSReportSubmitter(identity: Identity(), proofOfWorkBits: 2, transport: fake.transport)
        var old = Self.sampleReport()
        old.createdAt = "2020-01-01T00:00:00Z"
        _ = try await submitter.submit(old)
        #expect(fake.requests.count == 2)
        let resent = try JSONDecoder().decode(AbuseReport.self, from: fake.requests[1].httpBody ?? Data())
        #expect(resent.id == old.id)
        #expect(resent.createdAt != old.createdAt)

        let twice = FakeReportTransport([(400, stale, [:]), (400, stale, [:])])
        let wrongClock = HTTPSReportSubmitter(identity: Identity(), proofOfWorkBits: 2, transport: twice.transport)
        await #expect(throws: ReportSubmissionError.clockOff) { try await wrongClock.submit(old) }
        #expect(twice.requests.count == 2)
    }

    @Test("A transport failure is reported once, without a retry")
    func httpsOffline() async {
        let fake = FakeReportTransport(failure: URLError(.notConnectedToInternet))
        let submitter = HTTPSReportSubmitter(identity: Identity(), proofOfWorkBits: 2, transport: fake.transport)
        await #expect(throws: ReportSubmissionError.offline) { try await submitter.submit(Self.sampleReport()) }
        #expect(fake.requests.count == 1)
    }

    // MARK: - Model flow

    @Test("Also block applies only after acceptance; the draft is cleared on success")
    func submitThenBlock() async throws {
        let (harness, _) = try await conversation()
        let submitter = MockReportSubmitter(outcomes: [.offline, nil])
        harness.model.reportSubmitter = submitter
        var draft = harness.model.startReport(about: Self.peer)
        draft.reason = .spam
        harness.model.updateReportDraft(draft)
        #expect(draft.alsoBlock)

        let failed = await harness.model.submitReport(about: Self.peer)
        #expect(failed == .failed(.offline))
        #expect(!harness.model.isBlocked(Self.peer))
        #expect(harness.model.reportDrafts[Self.peer] == draft)

        let sent = await harness.model.submitReport(about: Self.peer)
        guard case .submitted(_, let block) = sent else {
            Issue.record("not submitted: \(sent)")
            return
        }
        #expect(block == .changed)
        #expect(harness.model.isBlocked(Self.peer))
        #expect(harness.model.reportDrafts[Self.peer] == nil)
        // The retry carried the same id.
        #expect(submitter.submitted.map(\.id) == [draft.submissionID.uuidString.lowercased(), draft.submissionID.uuidString.lowercased()])
        harness.model.finishReport(about: Self.peer)
        #expect(harness.model.reportStates[Self.peer] == nil)
    }

    @Test("Block now after a failure blocks at once, keeps the draft, and survives a cancelled report")
    func blockNowAfterFailure() async throws {
        let (harness, _) = try await conversation()
        harness.model.reportSubmitter = MockReportSubmitter(outcomes: [.unavailable])
        var draft = harness.model.startReport(about: Self.peer)
        draft.reason = .illegal
        harness.model.updateReportDraft(draft)
        #expect(await harness.model.submitReport(about: Self.peer) == .failed(.unavailable))
        #expect(await harness.model.blockNowAfterFailedReport(about: Self.peer) == .changed)
        #expect(harness.model.reportDrafts[Self.peer] != nil)
        harness.model.discardReportDraft(about: Self.peer)
        #expect(harness.model.isBlocked(Self.peer))
    }

    @Test("An existing block survives every outcome; Also block off leaves the block state alone")
    func existingBlockSurvives() async throws {
        let (harness, _) = try await conversation()
        #expect(await harness.model.block(Self.peer) == .changed)
        harness.model.reportSubmitter = MockReportSubmitter(outcomes: [.rateLimited(retryAfter: 60), nil])
        var draft = harness.model.startReport(about: Self.peer)
        draft.reason = .spam
        harness.model.updateReportDraft(draft)
        #expect(await harness.model.submitReport(about: Self.peer) == .failed(.rateLimited(retryAfter: 60)))
        #expect(harness.model.isBlocked(Self.peer))
        let sent = await harness.model.submitReport(about: Self.peer)
        guard case .submitted(_, let block) = sent else {
            Issue.record("not submitted: \(sent)")
            return
        }
        #expect(block == nil)
        #expect(harness.model.isBlocked(Self.peer))

        let (fresh, _) = try await conversation()
        fresh.model.reportSubmitter = MockReportSubmitter()
        var noBlock = fresh.model.startReport(about: Self.peer)
        noBlock.reason = .other
        noBlock.alsoBlock = false
        fresh.model.updateReportDraft(noBlock)
        _ = await fresh.model.submitReport(about: Self.peer)
        #expect(!fresh.model.isBlocked(Self.peer))
    }

    @Test("A failed local block after acceptance can be retried without sending the report again")
    func retryBlockOnly() async throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        let blocker = directory.url.appendingPathComponent("blocker")
        try Data().write(to: blocker)
        let unwritable = BlockListStore(file: blocker.appendingPathComponent("blocked.json"), owner: BlockingModelTests.own)
        let model = MessengerModel(
            engine: MockMessengerEngine(ownDestination: BlockingModelTests.own), store: store, now: { Self.now }, blockList: unwritable
        )
        let submitter = MockReportSubmitter()
        model.reportSubmitter = submitter
        var draft = model.startReport(about: Self.peer)
        draft.reason = .spam
        model.updateReportDraft(draft)
        let sent = await model.submitReport(about: Self.peer)
        guard case .submitted(_, .failed?) = sent else {
            Issue.record("expected a failed block: \(sent)")
            return
        }
        guard case .failed = await model.retryBlockAfterReport(about: Self.peer) else {
            Issue.record("the retry should fail again")
            return
        }
        #expect(submitter.submitted.count == 1)
    }

    @Test("A report that cannot be built is refused locally without contacting the service")
    func unbuildable() async throws {
        let (harness, _) = try await conversation()
        let submitter = MockReportSubmitter()
        harness.model.reportSubmitter = submitter
        _ = harness.model.startReport(about: Self.peer)
        #expect(await harness.model.submitReport(about: Self.peer) == .failed(.invalid))
        #expect(submitter.submitted.isEmpty)
        #expect(await UnconfiguredReportSubmitterProbe.outcome() == .notConfigured)
    }
}

/// Reads the unconfigured submitter's answer.
private enum UnconfiguredReportSubmitterProbe {
    /// The error the unconfigured submitter throws.
    static func outcome() async -> ReportSubmissionError? {
        do {
            _ = try await UnconfiguredReportSubmitter().submit(ReportingTests.sampleReport())
            return nil
        } catch {
            return error
        }
    }
}
