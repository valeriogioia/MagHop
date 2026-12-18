// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CryptoKit
import Foundation
import RNSKit

/// A signed report request, ready for `POST /api/report`.
public struct ReportRequest: Equatable, Sendable {
    /// The canonical JSON body.
    public var body: Data
    /// The 8-byte proof-of-work nonce.
    public var nonce: Data
    /// The Ed25519 signature of SHA-256(body ‖ nonce) by the reporter's identity (64 bytes).
    public var signature: Data
    /// The reporter's identity public key: X25519 (32) then Ed25519 (32), as `Identity.publicKey`.
    public var publicKey: Data

    /// The request headers besides `Content-Type`.
    public var headers: [String: String] {
        [
            ReportRequestBuilder.keyHeader: publicKey.hex,
            ReportRequestBuilder.proofOfWorkHeader: nonce.hex,
            ReportRequestBuilder.signatureHeader: signature.hex,
        ]
    }
}

/// The pure parts of a report request (report API v1).
///
/// - The body is `AbuseReport.canonicalBody()`.
/// - The proof of work is an 8-byte nonce such that SHA-256(body ‖ nonce) starts with at least
///   `bits` zero bits; it goes in `X-MagHop-PoW` as 16 hexadecimal digits.
/// - The reporter's identity public key goes in `X-MagHop-Key` as 128 hexadecimal digits, and
///   the identity's Ed25519 signature of the 32-byte digest SHA-256(body ‖ nonce) in
///   `X-MagHop-Signature` as 128 hexadecimal digits. The key identifies the reporter's identity
///   (its MagHop address derives from it), so the review says the report includes the address.
public enum ReportRequestBuilder {
    /// The header with the reporter's identity public key (128 hexadecimal digits).
    public static let keyHeader = "X-MagHop-Key"
    /// The header with the proof-of-work nonce (16 hexadecimal digits).
    public static let proofOfWorkHeader = "X-MagHop-PoW"
    /// The header with the signature (128 hexadecimal digits).
    public static let signatureHeader = "X-MagHop-Signature"
    /// The proof-of-work difficulty the server asks by default: about a second on an iPhone.
    public static let defaultProofOfWorkBits = 20
    /// The hardest proof of work the app agrees to compute when the server asks for more.
    public static let maximumProofOfWorkBits = 28
    /// Length of the nonce.
    public static let nonceLength = 8

    /// SHA-256(body ‖ nonce).
    public static func digest(body: Data, nonce: Data) -> Data {
        var hasher = SHA256()
        hasher.update(data: body)
        hasher.update(data: nonce)
        return Data(hasher.finalize())
    }

    /// The number of leading zero bits of `digest`.
    public static func leadingZeroBits(_ digest: Data) -> Int {
        var count = 0
        for byte in digest {
            if byte == 0 {
                count += 8
                continue
            }
            count += byte.leadingZeroBitCount
            break
        }
        return count
    }

    /// Whether `nonce` is a valid proof of work of `bits` for `body`, as the server checks it.
    public static func isValidProof(body: Data, nonce: Data, bits: Int) -> Bool {
        nonce.count == nonceLength && leadingZeroBits(digest(body: body, nonce: nonce)) >= bits
    }

    /// Searches a proof-of-work nonce for `body`, counting up from `start` (big-endian). Checks
    /// for cancellation every 4096 tries and throws `CancellationError` when cancelled. Run it off
    /// the main actor.
    public static func searchProofOfWork(body: Data, bits: Int, start: UInt64 = UInt64.random(in: 0...UInt64.max)) throws -> Data {
        let target = max(0, min(bits, 256))
        var prefix = SHA256()
        prefix.update(data: body)
        var counter = start
        var tries = 0
        while true {
            let nonce = withUnsafeBytes(of: counter.bigEndian) { Data($0) }
            var hasher = prefix
            hasher.update(data: nonce)
            if leadingZeroBits(Data(hasher.finalize())) >= target {
                return nonce
            }
            counter &+= 1
            tries += 1
            if tries & 0xFFF == 0 {
                try Task.checkCancellation()
            }
        }
    }

    /// The identity's signature of `body` with `nonce`: Ed25519 over SHA-256(body ‖ nonce).
    public static func signature(body: Data, nonce: Data, identity: Identity) throws -> Data {
        try identity.sign(digest(body: body, nonce: nonce))
    }

    /// Whether `signature` is the signature of `body` with `nonce` by the identity whose 64-byte
    /// public key is `publicKey`, as the server checks it.
    public static func verify(body: Data, nonce: Data, signature: Data, publicKey: Data) -> Bool {
        guard publicKey.count == 64,
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKey.suffix(32)) else { return false }
        return key.isValidSignature(signature, for: digest(body: body, nonce: nonce))
    }

    /// Builds the signed request of `report`: the canonical body, a proof of work of `bits`
    /// searched off the calling actor (cancelling the caller cancels the search), and the
    /// signature by `identity`.
    public static func request(for report: AbuseReport, identity: Identity, bits: Int) async throws -> ReportRequest {
        let body = try report.canonicalBody()
        let search = Task.detached(priority: .userInitiated) {
            try searchProofOfWork(body: body, bits: bits)
        }
        let nonce = try await withTaskCancellationHandler {
            try await search.value
        } onCancel: {
            search.cancel()
        }
        return ReportRequest(
            body: body, nonce: nonce, signature: try signature(body: body, nonce: nonce, identity: identity),
            publicKey: identity.publicKey
        )
    }
}
