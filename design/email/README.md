# MagHop in-app report email

The [website contact email and previews](https://github.com/valeriogioia/maghop-website/blob/main/design/email/README.md#website-contact-email) live in the separate website repository.

## Moderator email · RM-072

This is the design hand-off for the moderator email generated after [an in-app report](../README.md#report-an-address-or-selected-messages). The sender submits once in MagHop. The relay prepares the email for moderators. This directory contains static examples only.

[HTML reference](report.html) · [Plain text](report.txt) · [Local email preview](report.eml) · [Light board](boards/moderator-light.png) · [Dark board](boards/moderator-dark.png) · [Edge cases](boards/examples.png)

Open the HTML directly or open the EML locally to inspect both MIME parts. The EML uses a reserved, undeliverable example recipient. Do not send it. The boards include a simulated mail header above the body. Only the body belongs in the email template.

[![Desktop and phone views of a MagHop harassment report with received and sent messages, evidence and moderator reply details.](boards/moderator-light.png)](boards/moderator-light.png)

## Inbox and reading order

| Field | Example |
| --- | --- |
| From | MagHop Reports &lt;reports@maghop.app&gt; |
| Subject | Harassment · 7ef6…8d41 · MagHop report |
| Preview text | Received 16 Dec 2026, 13:28:28 UTC. 3 selected messages. |

Lead the subject with the reason and the short reported destination so both remain visible in a narrow inbox. Keep user text, reporter identifiers and filenames out of headers and preview text. Derive the subject from the approved reason label and validated reported address. Use ordinary mail header encoding. Keep the report ID in the body for cross-reference and deduplication.

1. The cobalt header identifies MagHop. The lime badge gives the reason. Show the hourly count only for merged reports.
2. **Reported LXMF address** identifies the subject. Show the short address above its complete selectable value and the relay’s UTC timestamp.
3. **Selected messages** uses the reporter’s perspective. Left bubbles are incoming from the reported contact. Right bubbles are outgoing from the reporter. Explicit labels preserve direction if a client simplifies the styling. Keep each timestamp attached to its own bubble.
4. **Reporter’s note** follows the selected messages in a separate tinted panel. Keep it visually distinct from the conversation.
5. **Reporter** shows the reply destination. Copy this full address into MagHop to contact the reporter over LXMF. There is no email reply action for this person.
6. **Report details** holds the full report ID, identity hash and identity public key, followed by the required relay footer. Keep these details visible and selectable without relying on collapsible controls.

## Variables for the relay

The names below are proposed view-model labels. The HTML has comments at the substitution points. Both MIME alternatives use the same validated values. The IDs, addresses, UTC receipt time and count follow the supplied examples. The message exchange, note, file details, hash and public key are illustrative. The example key and hash do not establish an identity.

| Value | How to render it |
| --- | --- |
| `ReasonLabel` | Map the supported enum to **Spam**, **Harassment**, **Illegal content** or **Other**. Use it in the subject, HTML title, badge and plain-text heading. |
| `ReportedAddress`, `ReportedShort` | Full 32-hex LXMF destination and its first four and last four digits separated by an ellipsis. Use this pair at the top. Only the short form goes in the subject. |
| `RepeatCount` | If the relay merged reports and supplies a count greater than one, show “Reported 3 times in the last hour” with the actual count. Otherwise remove the row, including its padding. |
| `ReceivedUTC` | Format the server timestamp as “16 Dec 2026, 13:28:28 UTC”. Keep seconds. Do not substitute a device message time. |
| `Messages`, `MessageCount` | Zero to 20 items. Preserve their order. Derive the count and singular or plural label. Use a UTC day heading for each date and repeat it when the day changes. With zero items, show the empty sentence and omit timestamps. |
| `Messages[i].Direction`, `TimeUTC` | Map incoming to “Reported contact · Incoming” on the left and outgoing to “Reporter · Outgoing” on the right. Use a 24-hour time under its date. Never derive the role from the content. |
| `Messages[i].Text` | Up to 4,000 characters each. Preserve line breaks and emoji. Give each text block its own direction. Keep addresses, times and role labels left-to-right. |
| `Messages[i].Attachments` | List each name, type and size as escaped text under “Attachment details only”. Omit the separator on a file-only bubble. Omit the whole block if empty. Never embed file bytes, a thumbnail or a download action. |
| `Note` | Optional, up to 1,000 characters. Omit the heading, tint and spacing if absent or blank. |
| `ReporterAddress`, `ReporterShort` | Use the same full and abbreviated formats for the reporter’s LXMF reply address. Keep it distinct from the reported destination and the identity hash. |
| `ReportID` | The complete relay reference, kept unchanged for retries and related parts. |
| `ReporterIdentityHash`, `ReporterPublicKey` | 32 and 128 hexadecimal digits respectively. Display as continuous, wrapping monospaced text. No private key, report signature, local block preference, logs or additional chat history. |

Keep this footer verbatim.

> Sent by the MagHop report relay. The relay keeps no copy of this report.

## Safe rendering and fallback

- Assemble a UTF-8 [multipart/alternative message](https://www.rfc-editor.org/rfc/rfc2046#section-5.1.4) with `text/plain` first and `text/html` second. Use quoted-printable or another suitable MIME transfer encoding to preserve long lines. The sample EML contains both parts and no attachments.
- Use [Go html/template](https://pkg.go.dev/html/template) for HTML and a separate plain-text formatter for the fallback. Pass untrusted values only as strings in text nodes. Never interpolate them into tags, addresses in mail headers, CSS, attributes, HTML comments or template source. Only trusted enums choose a side, color or direction. Pass each normalized line through the template and emit literal `<br>` markup between lines. Keep evidence line breaks in plain text and prefix each submitted line with `| `, including continuations.
- Never create links or load remote resources. Show link-like content as inert text in both parts. The mixed example visibly separates scheme, host and email punctuation using `[:]`, `[.]` and `[@]` as applicable. Apply this display treatment before escaping to notes, messages and attachment metadata. Preserve the original signed input for verification. Keep the two LXMF addresses and technical values contiguous. Client data detectors can still interpret ordinary text independently. Inspect delivered samples with automatic detection enabled.
- Keep untrusted text in its own block. Use a trusted direction choice or `dir="auto"` for message, note and name fields. Isolate right-to-left passages from times, labels and adjacent fields. Never treat submitted markup or Markdown as formatting. Leave the Latin address in one text node so copying introduces no spaces, hyphens or zero-width characters.
- Use a 600 px maximum body width, 32 px desktop padding and 20 px on narrow screens. Inline styles and presentation tables provide the light layout. The text wordmark needs no asset request. Inter falls back to installed system fonts. The dark stylesheet is an enhancement. Keep contrast, ordering and direction labels intact when media queries, rounding or background colors are ignored.
- For desktop readers that use the legacy rendering engine, preserve the fixed-width wrapper through the final template pass. [Go’s template documentation](https://pkg.go.dev/html/template) describes how HTML comments are stripped. If needed, add only the fixed, developer-owned conditional wrapper during final assembly. Never mark user input as trusted HTML. Test the final serialized mail, including the version with head styles removed.

## Examples and size limits

| Example | What to check |
| --- | --- |
| [Harassment](report.html) | Three messages, two directions, a file, an optional note and three merged reports. |
| [Other](examples/empty.html) | No messages, note or repeat count. Keep both addresses and all technical fields. |
| [Spam](examples/mixed.html) | Arabic and emoji, long unbroken text, an inert URL, literal markup and an attachment-only message. |
| [Illegal content](examples/long.html) | Twenty synthetic ASCII messages of 4,000 characters each and a 1,000-character note. Compact markup preserves every message. The board shows the beginning only. |

The reference is 13,611 bytes. The long example is 98,455 bytes. These figures measure the HTML source in UTF-8 before MIME transfer encoding. Keep the generated HTML below 100,000 bytes to leave room below the [common clipping threshold](https://mailchimp.com/help/gmail-is-clipping-my-email/). Check size after escaping and all template additions. A character limit cannot guarantee a byte limit. Emoji, markup escapes and metadata can exceed it.

If compact HTML still exceeds the budget, the proposed fallback is a numbered series of emails. Split at message boundaries and keep the same report ID. Prefix each subject with its part number, label the message range in the body, repeat both addresses and keep matching plain text for each part. Show the reporter’s note once, in the final part. Treat the set as one report for moderation and deduplication. Never silently discard evidence. Confirm this exceptional delivery policy with the relay team before enabling it.

## Review checklist

- Compare [Light](boards/moderator-light.png) and [Dark](boards/moderator-dark.png) at desktop and phone widths. Check [edge cases](boards/examples.png) at 320 px and with larger text.
- Confirm the note, repeat count, role labels, addresses and times match both alternatives. Paste the copied addresses and public key into a text editor to confirm their exact lengths.
- Validate the final generated MIME in the target web, mobile and desktop readers. Check dark mode, forced colors, detection of link-like strings, wrapping, missing optional fields and the clipping boundary. Browser renders are visual references. The live relay and native inboxes are outside this design review.
