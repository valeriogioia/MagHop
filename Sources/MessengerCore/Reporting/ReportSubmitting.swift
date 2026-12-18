// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// The service's acknowledgement of a report.
public struct ReportReceipt: Equatable, Sendable {
    /// The id of the accepted report (`AbuseReport.id`).
    public var reportID: String
    /// When the app received the acceptance.
    public var acceptedAt: Date

    /// Creates a receipt.
    public init(reportID: String, acceptedAt: Date) {
        self.reportID = reportID
        self.acceptedAt = acceptedAt
    }
}

/// Why a report was not accepted. Each case maps to a state of the report boards
/// (`mvp-report-delivery`: service error, offline).
public enum ReportSubmissionError: Error, Equatable, Sendable {
    /// The device is offline (`rpOffline`).
    case offline
    /// The request was sent but no answer came in time: the report may or may not have arrived.
    /// Retrying with the same id is safe (`rpFailed`, "We couldn’t confirm submission").
    case unconfirmed
    /// The service is unavailable, overloaded or failed (503, 5xx) (`rpFailed`).
    case unavailable
    /// The service limits reports from this device for now (429), with its Retry-After delay.
    case rateLimited(retryAfter: TimeInterval?)
    /// The service refused the report as invalid (400, 401, 403, 405 or 415 `invalid`).
    case invalid
    /// The report is too large (413 `too_large`): select fewer messages.
    case tooLarge
    /// The device clock differs from the service's by more than ten minutes (400 `stale`, again
    /// after one resend with the current time).
    case clockOff
    /// The submission was cancelled (the user left the screen).
    case cancelled
    /// No report service is configured in this build.
    case notConfigured

    /// The kind of recovery screen the boards show.
    public var isOffline: Bool {
        self == .offline
    }

    /// The title of the recovery screen.
    public var title: String {
        self == .offline ? "You’re offline" : "Couldn’t submit report"
    }

    /// The explanation under the title. Never says that an ambiguous request was rejected.
    public var message: String {
        switch self {
        case .offline:
            return "Reconnect to the internet, then try again."
        case .unconfirmed:
            return "We couldn’t confirm submission. Try again."
        case .unavailable, .notConfigured:
            return "MagHop support is unavailable. Try again in a moment."
        case .rateLimited:
            return "Too many reports were sent from this device. Try again later."
        case .invalid:
            return "MagHop support couldn’t accept this report. Review it and try again."
        case .tooLarge:
            return "The report is too large. Select fewer messages."
        case .clockOff:
            return "Your device’s date and time are off. Correct them in Settings, then try again."
        case .cancelled:
            return "The report wasn’t submitted."
        }
    }
}

/// Sends a reviewed report to MagHop support. One call is one attempt: implementations never
/// retry in the background (an explicit Try again calls again with the same report id).
public protocol ReportSubmitting: Sendable {
    /// Submits `report` and returns once the service accepted it.
    func submit(_ report: AbuseReport) async throws(ReportSubmissionError) -> ReportReceipt
}

/// The submitter before the app configures one: refuses every report.
public struct UnconfiguredReportSubmitter: ReportSubmitting {
    /// Creates the submitter.
    public init() {}

    /// Refuses the report with `.notConfigured`.
    public func submit(_ report: AbuseReport) async throws(ReportSubmissionError) -> ReportReceipt {
        throw .notConfigured
    }
}

/// A submitter for tests, previews and the mock engine: records the reports and answers with
/// scripted outcomes, in order (acceptance when the script is empty). Sends nothing.
public final class MockReportSubmitter: ReportSubmitting, @unchecked Sendable {
    private let lock = NSLock()
    private var script: [ReportSubmissionError?]
    private var recorded: [AbuseReport] = []

    /// Creates the submitter; `outcomes` lists the answers in order, nil meaning acceptance.
    public init(outcomes: [ReportSubmissionError?] = []) {
        script = outcomes
    }

    /// The reports submitted so far, in order.
    public var submitted: [AbuseReport] {
        lock.withLock { recorded }
    }

    /// Records the report and answers with the next scripted outcome.
    public func submit(_ report: AbuseReport) async throws(ReportSubmissionError) -> ReportReceipt {
        let outcome: ReportSubmissionError? = lock.withLock {
            recorded.append(report)
            return script.isEmpty ? nil : script.removeFirst()
        }
        if let outcome {
            throw outcome
        }
        return ReportReceipt(reportID: report.id, acceptedAt: Date())
    }
}

/// Submits reports to the MagHop report service over HTTPS (report API v1, docs/blocking.md).
///
/// One `submit` makes one POST, plus at most one resend for each of two answers of the
/// contract (docs/report-api.md): `pow_required` resends the same body with a proof of the
/// announced difficulty, and `stale` resends once with `createdAt` refreshed and the same id.
/// It never loops. A 409 `conflict` (this id already arrived with another body) counts as
/// delivered. The request has a 20-second timeout; a timeout after the request left is reported
/// as `.unconfirmed`, so the user can retry with the same id.
public struct HTTPSReportSubmitter: ReportSubmitting {
    /// Sends one request and returns the response.
    public typealias Transport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    /// Seconds to wait for the response of one request.
    public static let requestTimeout: TimeInterval = 20

    /// The endpoint.
    public let endpoint: URL
    /// The reporter's identity, which signs the request.
    public let identity: Identity
    /// The proof-of-work difficulty to start with.
    public let proofOfWorkBits: Int
    private let transport: Transport

    /// Creates the submitter.
    ///
    /// - Parameters:
    ///   - endpoint: The report endpoint; `SupportContact.reportEndpoint` by default.
    ///   - identity: The reporter's identity; its public key and signature go with the request.
    ///   - proofOfWorkBits: The difficulty to start with.
    ///   - transport: Sends a request; by default an ephemeral `URLSession` without caches or
    ///     cookies. Tests replace it.
    public init(
        endpoint: URL = SupportContact.reportEndpoint,
        identity: Identity,
        proofOfWorkBits: Int = ReportRequestBuilder.defaultProofOfWorkBits,
        transport: Transport? = nil
    ) {
        self.endpoint = endpoint
        self.identity = identity
        self.proofOfWorkBits = proofOfWorkBits
        self.transport = transport ?? Self.urlSessionTransport
    }

    /// Submits `report`.
    public func submit(_ report: AbuseReport) async throws(ReportSubmissionError) -> ReportReceipt {
        var report = report
        var bits = proofOfWorkBits
        var resentForProof = false
        var resentForClock = false
        // At most three requests: the first, one for a harder proof, one with a fresh time.
        for _ in 0..<3 {
            let response = try await send(report, bits: bits)
            switch Self.interpret(status: response.status, body: response.body, retryAfter: response.retryAfter) {
            case .accepted:
                return ReportReceipt(reportID: report.id, acceptedAt: Date())
            case .proofOfWorkRequired(let required) where !resentForProof && required > bits
                && required <= ReportRequestBuilder.maximumProofOfWorkBits:
                resentForProof = true
                bits = required
            case .proofOfWorkRequired:
                throw .unavailable
            case .stale where !resentForClock:
                resentForClock = true
                report.createdAt = ReportBuilder.timestamp(Date())
            case .stale:
                throw .clockOff
            case .failed(let error):
                throw error
            }
        }
        throw .unavailable
    }

    /// What a response means.
    enum Interpretation: Equatable {
        /// 202: accepted.
        case accepted
        /// `pow_required` (401): resend once with this many bits.
        case proofOfWorkRequired(Int)
        /// 400 `stale`: resend once with the current time.
        case stale
        /// Any other answer.
        case failed(ReportSubmissionError)
    }

    /// Reads a response of the report API.
    static func interpret(status: Int, body: Data, retryAfter: String?) -> Interpretation {
        if status == 202 || status == 200 {
            return .accepted
        }
        // The body is untrusted and may be anything; only a small JSON object is read.
        let object = body.count <= 4096 ? (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] : nil
        let code = object?["error"] as? String
        switch (status, code) {
        case (409, _):
            // This id already arrived with another body: the report was delivered.
            return .accepted
        case (400, "pow_required"), (401, "pow_required"):
            let bits = (object?["bits"] as? NSNumber)?.intValue ?? 0
            return .proofOfWorkRequired(bits)
        case (400, "stale"):
            return .stale
        case (413, _), (_, "too_large"):
            return .failed(.tooLarge)
        case (429, _):
            return .failed(.rateLimited(retryAfter: retryAfter.flatMap { TimeInterval($0.trimmingCharacters(in: .whitespaces)) }))
        case (400, _), (401, _), (403, _), (405, _), (415, _), (422, _):
            return .failed(.invalid)
        default:
            return .failed(.unavailable)
        }
    }

    /// Builds and sends one request.
    private func send(_ report: AbuseReport, bits: Int) async throws(ReportSubmissionError)
        -> (status: Int, body: Data, retryAfter: String?) {
        let request: ReportRequest
        do {
            request = try await ReportRequestBuilder.request(for: report, identity: identity, bits: bits)
        } catch is CancellationError {
            throw .cancelled
        } catch {
            throw .invalid
        }
        var urlRequest = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: Self.requestTimeout)
        urlRequest.httpMethod = "POST"
        urlRequest.httpBody = request.body
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (name, value) in request.headers {
            urlRequest.setValue(value, forHTTPHeaderField: name)
        }
        do {
            let (data, response) = try await transport(urlRequest)
            return (response.statusCode, data, response.value(forHTTPHeaderField: "Retry-After"))
        } catch let error as URLError {
            throw Self.map(error)
        } catch is CancellationError {
            throw .cancelled
        } catch {
            throw .unavailable
        }
    }

    /// Maps a transport error to a board state.
    static func map(_ error: URLError) -> ReportSubmissionError {
        switch error.code {
        case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff, .cannotFindHost, .cannotConnectToHost,
             .dnsLookupFailed:
            return .offline
        case .timedOut, .networkConnectionLost:
            return .unconfirmed
        case .cancelled:
            return .cancelled
        default:
            return .unavailable
        }
    }

    /// Sends a request with an ephemeral session: no cache, no cookies, no waiting for
    /// connectivity (an offline device fails at once and the user retries explicitly).
    static let urlSessionTransport: Transport = { request in
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = requestTimeout
        configuration.timeoutIntervalForResource = requestTimeout * 2
        configuration.waitsForConnectivity = false
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }
}
