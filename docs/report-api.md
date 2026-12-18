# Abuse report API (v1)

The app sends abuse reports to `POST https://maghop.app/api/report`. The report relay (`server/report-relay/` in the separate, private website repository) checks each report and emails it as plain text to the moderator inbox. This document is the contract the iOS client implements.

A report carries only what the reporter reviewed: the reported destination, the reason, the optional note and the selected messages with their times. The reporter's Reticulum identity public key goes in a header, so the moderator can identify and contact the reporter over LXMF. The app never sends logs, other history or attachment contents.

## Request

```
POST /api/report HTTP/1.1
Host: maghop.app
Content-Type: application/json
X-MagHop-Key: <128 hex digits>
X-MagHop-PoW: <16 hex digits>
X-MagHop-Signature: <128 hex digits>

<body>
```

- Send no `Origin` header. Requests with an `Origin` header are refused, because browsers are not clients of this API. URLSession does not add one.
- `Content-Type` must be `application/json`. A `charset=utf-8` parameter is allowed; any other charset is refused.

### Body

The body is a UTF-8 JSON object of at most **64 KiB** (65,536 bytes). Key names are case-sensitive. Unknown keys and duplicate keys are rejected, and so is anything after the closing brace.

| Field | Type | Required | Rules |
| --- | --- | --- | --- |
| `version` | integer | yes | Always `1`. |
| `id` | string | yes | A random UUID, such as `UUID().uuidString`. Reuse it on explicit retries of the same report. |
| `createdAt` | string | yes | ISO 8601 / RFC 3339 with a time zone, for example `2026-12-16T12:00:00Z`. Fractional seconds are allowed. It must be within ±10 minutes of the server clock. |
| `reportedDestination` | string | yes | The reported LXMF destination hash: 32 hex digits. Either case is accepted. |
| `reason` | string | yes | One of `spam`, `harassment`, `illegal`, `other`. |
| `note` | string | no | At most 1000 characters (Unicode code points). |
| `messages` | array | yes | 0 to 20 message objects. An empty array is allowed; `null` is not. |

Each message object:

| Field | Type | Required | Rules |
| --- | --- | --- | --- |
| `id` | string | yes | 1 to 128 characters; the hex LXMF message hash is a good choice. |
| `sentAt` | string | yes | ISO 8601 / RFC 3339 with a time zone. |
| `direction` | string | yes | `incoming` or `outgoing`. |
| `text` | string | yes | At most 4000 characters. It may be empty. |
| `attachments` | array | no | At most 10 objects of metadata only: `name` (string, at most 255 characters), `type` (string, at most 127 characters, such as a MIME type) and `size` (integer, bytes, at least 0). All three keys are required. Never send file contents. |

Example:

```json
{
  "version": 1,
  "id": "6f1c2a4e-8d3b-4f5a-9c7e-2b1d0e3f4a5b",
  "createdAt": "2026-12-16T12:00:00Z",
  "reportedDestination": "7ca63de6aa79fe5037c0241e2e9edda9",
  "reason": "spam",
  "note": "Keeps sending links.",
  "messages": [
    {
      "id": "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
      "sentAt": "2026-12-16T11:02:13Z",
      "direction": "incoming",
      "text": "Buy now at example.com",
      "attachments": [{ "name": "promo.jpg", "type": "image/jpeg", "size": 48213 }]
    }
  ]
}
```

### Headers

| Header | Value |
| --- | --- |
| `X-MagHop-Key` | The reporter's Reticulum identity public key: 64 bytes as 128 hex digits, the X25519 public key followed by the Ed25519 public key (the layout of `RNS.Identity.get_public_key()` and of `Identity.publicKey` in RNSKit). |
| `X-MagHop-PoW` | The proof-of-work nonce: 8 bytes as 16 hex digits. |
| `X-MagHop-Signature` | An Ed25519 signature, 64 bytes as 128 hex digits, made with the Ed25519 half of the identity over the 32-byte digest `SHA-256(body ‖ nonce)`. |

`body` means the exact bytes sent in the HTTP body, and `nonce` means the 8 raw nonce bytes, not their hex text.

### Proof of work

Find a nonce such that `SHA-256(body ‖ nonce)` starts with at least **N** zero bits. N is 20 by default, which takes about a second on an iPhone. The server may change N, and then says so in its `pow_required` answer (`{"error":"pow_required","bits":22}`). The client should solve again with the announced `bits` and resend once.

Leading zero bits are counted from the most significant bit of the first byte: 20 bits means the first two bytes are `0x00` and the third byte is below `0x10`.

The digest that meets the target is also the message the client signs.

### Building a request in Swift

```swift
import CryptoKit
import Foundation

/// Returns a nonce and the digest SHA-256(body ‖ nonce) with at least `bits` leading zero bits.
func solveProofOfWork(body: Data, bits: Int) -> (nonce: Data, digest: Data) {
    var counter: UInt64 = 0
    while true {
        var bigEndian = counter.bigEndian
        let nonce = Data(bytes: &bigEndian, count: 8)
        var hasher = SHA256()
        hasher.update(data: body)
        hasher.update(data: nonce)
        let digest = Data(hasher.finalize())
        if leadingZeroBits(digest) >= bits { return (nonce, digest) }
        counter &+= 1
    }
}

/// Counts the leading zero bits of a digest.
func leadingZeroBits(_ digest: Data) -> Int {
    var count = 0
    for byte in digest {
        if byte == 0 { count += 8; continue }
        return count + byte.leadingZeroBitCount
    }
    return count
}

// let body = try JSONEncoder().encode(report)   // keep these exact bytes
// let (nonce, digest) = solveProofOfWork(body: body, bits: 20)
// let signature = try identity.sign(digest)     // RNSKit Identity: Ed25519 half
// request.httpBody = body
// request.setValue(identity.publicKey.hex, forHTTPHeaderField: "X-MagHop-Key")
// request.setValue(nonce.hex, forHTTPHeaderField: "X-MagHop-PoW")
// request.setValue(signature.hex, forHTTPHeaderField: "X-MagHop-Signature")
```

Run the proof of work off the main thread, and encode the body once: the server hashes the bytes it receives, so the body must not be re-encoded after signing.

## Responses

Every response body is JSON. Errors are deliberately generic: `{"error": "<code>"}`.

| Status | Body | Meaning | What the app does |
| --- | --- | --- | --- |
| 202 | `{"status":"accepted"}` | The report was emailed, counted with an earlier report about the same destination, or already received with this id and body. | Show "Report sent". |
| 400 | `{"error":"invalid"}` | The body, key or schema is malformed. | Do not retry; this is a client bug. |
| 401 | `{"error":"invalid"}` | The signature does not verify. | Do not retry; this is a client bug. |
| 401 | `{"error":"pow_required","bits":N}` | The PoW header is missing, or the work is below N bits. | Solve again with `bits` and resend once. |
| 400 | `{"error":"stale"}` | `createdAt` is more than 10 minutes away from the server clock. | Rebuild with the current time (keep the `id`) and resend once; if it fails again, the device clock is wrong. |
| 403 | `{"error":"invalid"}` | The request carried an `Origin` header. | Client bug. |
| 405 / 415 | `{"error":"invalid"}` | Not POST, or not `application/json`. | Client bug. |
| 409 | `{"error":"conflict"}` | A report with this `id` and a different body was received in the last 24 hours. | Treat the report as already delivered. |
| 413 | `{"error":"too_large"}` | The body is over 64 KiB. | Select fewer messages or shorten them. |
| 429 | `{"error":"rate_limited"}` | A rate limit was hit. | Show "Try again later". Wait at least `Retry-After` seconds before an automatic retry. |
| 503 | `{"error":"unavailable"}` | The email provider failed or asked the relay to back off. | Show "Try again later". Retry later with the same `id` and body, after `Retry-After` when present. |

### Retries and idempotency

- Reuse the same `id` and the same body bytes for explicit retries (after a timeout, a 429 or a 503). A repeated `id` with an identical body within 24 hours returns 202 without a second email, and counts against the rate limits only once.
- The proof of work and the signature may be recomputed on each retry: only the body is compared.
- After more than 10 minutes, `createdAt` must be refreshed, which changes the body. Keep the `id`. If the first attempt did go through, the server answers 409 `conflict`; treat that as delivered.

## Limits

| Limit | Default |
| --- | --- |
| Reports per identity key | 5 per hour and 20 per day |
| Reports per client IP | 10 per hour |
| Reports emailed per day, in total | 200 |
| Reports about one destination | One email per hour. Further reports in that hour are counted, and the count goes into the next email. |

The server operator can change every limit. Clients must rely on the status codes and `Retry-After`, not on these numbers.

## What the moderator receives

A plain-text email with the report id, the reason, the reported destination, the reporter's LXMF address (the `lxmf.delivery` destination hash of the key), the reporter's identity hash and full identity key, the server receive time, the note, and the messages with their times, direction and attachment metadata. Control characters are removed. The client IP is never included, and the relay keeps no copy of the report.
