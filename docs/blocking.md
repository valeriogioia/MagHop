# Blocking and reporting (RM-064)

This document describes the core that the blocking and reporting screens build on: the model API in `MessengerCore`, where traffic from a blocked destination is dropped, the report submission, and the block list in the encrypted backup. The boards are in `design/MagHop-iOS.html`. Board names below are the ids used there.

## Principles

- A block is **local**. It is keyed by the full 16-byte LXMF delivery destination and stored on this device only. Nothing is sent on the network when a block is added or removed, and the blocked person is never told.
- The block is applied **before** incoming data is accepted. Messages, attachments, voice notes, delivery receipts, profile photos and statuses from a blocked destination are dropped. Nothing about them reaches the store, the unread counts, the notifications or the inbox.
- Nothing is sent **to** a blocked destination: no messages, delivery receipts, profile photos, statuses, invalidations or removals.
- **Unblock** resumes future exchanges only. Dropped content is not recovered, no receipt is backfilled, and no signal is sent.
- A saved contact stays saved and is shown as blocked. Its transcript stays and becomes read-only. Delete chat is a separate action, with its own confirmation.

## Model API

The API is on `MessengerModel` (`Sources/MessengerCore/Blocking/MessengerModel+Blocking.swift`) and `ContactsModel`.

| API | Purpose | Boards |
| --- | --- | --- |
| `isBlocked(_:)` | Whether a destination is blocked. | all |
| `block(_:) async -> BlockChangeResult` | Blocks after the user confirms. The list is written first; only a durable change applies. Returns `.changed`, `.unchanged`, `.invalid` (wrong length or our own address) or `.failed(message)`. | blConfirm, blChat, blStranger |
| `unblock(_:) async -> BlockChangeResult` | Unblocks after one confirmation. | bcList, blChat |
| `deleteChat(with:) async -> ChatDeletionResult` | Delete chat: removes the local messages and attachments. The saved contact and the block stay. | blChat |
| `conversationSafety(with:) -> ConversationSafety` | `.normal`, `.firstContact` (an unsaved sender wrote and we never replied: show the first-contact banner with Block and Report) or `.blocked` (`isReadOnly` hides the composer). | blChat, blStranger |
| `recipientAvailability(of:)` / `canSend(to:)` | `.available`, `.blocked` or `.ownAddress`. Pickers show blocked matches marked and not selectable. | bcContacts, bcNew |
| `validateBlockAddress(_:) -> Result<Data, BlockAddressError>` | Block by address. Surrounding whitespace is trimmed and either case is accepted, but the text must be exactly 32 hex digits. Our own address and an address already blocked are rejected, each with its own `message`. | bcAdd |
| `blockedEntries` | The blocked destinations with the time of each block. | bcList |
| `ContactsModel.blockedContacts() -> [BlockedContactRow]` | Rows for Settings, Privacy, Blocked contacts: alias or announced name, short address, whether the contact is saved, whether there is history. | bcList |
| `ContactCandidate.isBlocked`, `ContactDetail.isBlocked` | Blocked state in the contact pickers and on the contact card. | bcContacts, contact card |
| `chats()`, `unreadChatCount`, `totalUnreadCount` | Exclude blocked destinations. The inbox row is hidden. | blChats |
| `send(_:to:)`, `send(_:attachments:sendDirectly:to:)`, `retry(messageID:)` | Refuse a blocked destination (they return false). | blChat |

When `block(_:)` applies, it does all of the following locally, without sending anything:

- The engine's filter is updated.
- The chat leaves Chats, and its unread count goes.
- Pending outbound messages are marked stopped. They stay in the transcript.
- Queued delivery receipts are finished.
- Incoming transfer progress is cleared.
- Profile photos and statuses that are on their way are dropped, without an invalidation or a removal.
- An activity line `BLOCK <address>: applied on this device, nothing sent` is written.

`unblock(_:)` writes `UNBLOCK …`.

## Where traffic is dropped

The block list reaches the engine through `BlockFiltering.setBlockedDestinations(_:)` before the engine starts, and again after every change. It is applied at each layer, so nothing is accepted further in:

| Path | Layer | What happens |
| --- | --- | --- |
| Opportunistic message (single packet) | `EngineCore.receiveOpportunistic` | The source is read from the decrypted plaintext. The packet is dropped **before** the delivery proof is sent and before parsing. |
| Data packet on an incoming link | `LinkResponder` (RNSKit), via `LXMFSourceFilter` | Dropped before the proof, as `.dropped(reason: "data from a refused source")`. |
| Resource on an incoming link (large messages, attachments, voice notes) | `LinkTransfers` (RNSKit) | When the assembled resource's source is refused, its proof is discarded, the resource is removed, and `.resourceFailed(.rejected)` is emitted. For a split resource, the first segment is checked and the remaining segments are dropped. |
| Propagation node download | `EngineCore.report()` | Every route ends here. A message from a blocked source is dropped after the duplicate check and before receipts, profiles, statuses and the event. Our own propagation sync therefore still downloads the message and purges it from the node, but it is never accepted. |
| Delivery receipts, profile photo and status messages | `EngineCore.report()` and `MessengerModel.dropsBlockedEvent` | Dropped in the engine. The model drops them again in case an event raced with the change. |
| Incoming transfer progress | `MessengerModel.dropsBlockedEvent` | Progress events are dropped once the sender is known. On a link that has not identified its sender, progress can show until the resource completes and is refused. |

Each drop writes a log line without content: `DROP <  <kind> from blocked <address>`. Link and resource drops log `… from a blocked source`. The activity log classifies them as "Dropped traffic from blocked {peer}".

Outbound, `send`, `retry`, delivery receipts (`resumeReceipts`, `flushReceipts`), profile photos and statuses (`plan()`, `stillWanted`, eligibility) all skip blocked destinations.

## Persistence

`BlockListStore` writes `blocked.json` to the store directory. The file holds `{version: 1, owner, entries: [{destination, blockedAt}]}`.

- Writes are atomic. On iOS the file has `completeFileProtectionUntilFirstUserAuthentication`.
- A file owned by another identity is ignored, so the list is per identity.
- A damaged file is moved aside to `blocked.json.corrupt`, and `recoveredFromDamage` is set.
- Blocked destinations are protected from stranger pruning, just like saved contacts.

## Backup (format version 2)

The encrypted identity backup is now at format version 2. The payload appends the block list: a big-endian UInt16 count, then the 16-byte destinations in strictly ascending byte order. At most 2048 entries are allowed, and our own address may not be among them.

- Version 1 files are still read, and bring no blocks.
- A payload whose version differs from the header's is malformed. So is a list that is unsorted, has duplicates, is miscounted or too long, or contains our own address.
- On restore, `IdentityRestore.install()` writes `blocked.json`, owned by the restored address, **before** the key is installed. The list is therefore in place before the model and the engine start. If the key install fails, the file is removed.
- The name step can say "Identity restored with N blocked contacts." (`IdentityRestoreText.restoredAnnouncement(blockedCount:)`). A bare key brings no blocks.

The layout is in `TECHNICAL.md`. The test vector comes from `tools/gen_backup_vector.py`.

## Reporting

Report submission goes directly to the MagHop report service. There is no Mail handoff. The full wire contract is in [`docs/report-api.md`](report-api.md), and the report relay implements it (`server/report-relay/` in the separate, private website repository). This section maps the client to it.

### Flow and boards

| API | Purpose | Boards |
| --- | --- | --- |
| `startReport(about:message:) -> ReportDraft` | Opens or resumes the draft. Drafts are preserved. Report message highlights the held message without selecting it. | rpReason, rpMessage |
| `updateReportDraft(_:)` | Keeps the reason, note, selected messages and `alsoBlock`. Ignored while submitting. | rpReason, rpSelect |
| `reportableMessages(about:)` | The received messages, oldest first. | rpSelect |
| `reviewReport(about:)` / `reportPreviewText(about:)` | The exact report and its review text. | rpReview |
| `submitReport(about:) async -> ReportSubmissionState` | One submission. Disable the CTA while the state is `.submitting`. | rpSubmitting, rpSent, rpFailed, rpOffline |
| `blockNowAfterFailedReport(about:)` | Block now after a failure. The block is applied at once, and the draft is kept. | rpFailed, rpOffline |
| `retryBlockAfterReport(about:)` | Retries only a local block that failed after acceptance. The report is not sent again. | rpSent |
| `finishReport(about:)`, `discardReportDraft(about:)` | Done and Cancel. The block state is unchanged. | rpSent, rpReason |
| `reportStates[destination]` | `.idle`, `.submitting`, `.submitted(receipt, block:)` or `.failed(error)`. | all |
| `ReportSubmissionError.title` / `.message` / `.isOffline` | The copy for the recovery screens. | rpFailed, rpOffline |

Rules:

- **Confirmation.** The app confirms only after the service accepts the report (202, or 409 for an id that already arrived). It never retries in the background.
- **Failures.** A failure keeps the draft and the block state.
- **Also block.** It is on by default and applied only after acceptance. An existing block survives every outcome.
- **The `id`.** It is `ReportDraft.submissionID`: stable across explicit retries of the same evidence, and renewed whenever the reason, note or selection changes.

### What is sent

`ReportBuilder.build` makes an `AbuseReport` from the draft and the conversation.

| Field | Content |
| --- | --- |
| `version` | `1` |
| `id` | Lowercase UUID |
| `createdAt` | ISO 8601 UTC, whole seconds |
| `reportedDestination` | 32 hex digits |
| `reason` | `spam`, `harassment`, `illegal` or `other` |
| `note` | Trimmed, at most 1000 code points. Left out when empty. |
| `messages` | At most 20, selected messages of that conversation only. Each has `id`, `sentAt`, `direction`, `text` (at most 4000 code points) and `attachments` (at most 10, with name, type and size only; never file contents). |

The body is encoded once, with sorted keys, and is at most 64 KiB. There is no app version and no install token.

`ReportRequestBuilder` adds three headers:

| Header | Value |
| --- | --- |
| `X-MagHop-Key` | The reporter's identity public key, 128 hex digits (X25519, then Ed25519). |
| `X-MagHop-PoW` | An 8-byte nonce in hex. `SHA-256(body ‖ nonce)` must have at least 20 leading zero bits by default; the search runs off the main actor. |
| `X-MagHop-Signature` | Ed25519 over that digest. |

`HTTPSReportSubmitter` posts to `SupportContact.reportEndpoint` (`https://maghop.app/api/report`; confirm it before release) with a 20-second timeout. It maps the answers as follows:

| Answer | Result |
| --- | --- |
| 202 | Accepted |
| 409 `conflict` | Accepted: the report was already delivered |
| 401 `pow_required` with `bits` | Resent once with the announced difficulty (at most 28) |
| 400 `stale` | Resent once with a fresh `createdAt` and the same id. A second `stale` is `.clockOff`. |
| 400/401/403/405/415 `invalid` | `.invalid` |
| 413 | `.tooLarge` |
| 429 | `.rateLimited(retryAfter:)` |
| 503 and others | `.unavailable` |
| Connection failures | `.offline` |
| Timeouts after sending | `.unconfirmed` (safe to retry with the same id) |

`MockReportSubmitter` scripts outcomes for previews and tests. `UnconfiguredReportSubmitter` is the model's default.

### The review text and privacy

The review (`ReportPreview.text`) shows:

- the recipient (MagHop support, `abuse@maghop.app`);
- "your MagHop address", the reporter's address;
- every body field in full;
- the line: "The report includes your MagHop address and is signed with your identity, so support can tell reports apart. Your contacts, files, logs and other messages are not sent."

**Privacy policy:** the policy at https://maghop.app/privacy must say that a report sends the reporter's identity public key, and therefore their MagHop address, together with the reported address, the reason, the optional note and the selected messages.

### Help

`HelpAction` covers four actions:

- Contact support opens the website contact form in the browser on Help with the app: `SupportContact.contactURL(topic: .help)`, https://maghop.app/contact/?topic=help. There is no public support mailbox and no mail app is needed.
- Report a problem shows a short checklist (what you did, what happened, the app version) and then opens the same form. MagHop attaches no logs, chats or addresses. This is separate from abuse reports.
- The support page: https://maghop.app/support/.
- The privacy policy: https://maghop.app/privacy/.

Only the topic slug goes into the URL, never a draft, device data, an address or logs. The boards for these are mvp-safety-help (brHelp, brProblem) and mvp-safety-support (brContact, brSupport, brPolicy).
