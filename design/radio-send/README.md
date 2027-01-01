# Sending by radio · MH-012

[Try the draft on iPhone](index.html?device=iphone&screen=draft) · [iPad](index.html?device=ipad&screen=draft) · [Mac](index.html?device=mac&screen=draft) · [iPhone Duo](index.html?device=duo&screen=draft)

[Text with no saved server](#text-with-no-saved-server) · [Saved server unavailable](index.html?screen=text-server) · [After 24 hours](#when-the-text-window-ends)

The [file too large for radio](#file-too-large-for-radio) decision is for the update after 1.1.0. The gallery simulates local routes. The sizes, durations and outcomes illustrate the interface. No hardware measurements, server lookups or transmissions take place.

[Start with a radio](../radio/README.md#first-setup-with-a-radio) in the first radio version after 1.1.0. The [no saved server](../radio/index.html?screen=no-servers) examples apply both after setup and after removing the last server. A saved but unreachable TCP server still qualifies for **Wait for server**. An RNode on Wi-Fi does not count.

## Before transmission

**Check whether the radio can send.** When the engine marks a channel [Listen only](../radio/index.html?screen=listen-only), exclude that radio from all outgoing traffic, including announcements and receipts. Skip size and duration warnings for that channel and never wait for its airtime. Other routes work independently. A [power warning](../radio/index.html?screen=power-warning) alone does not block transmission.

**Check the first hop.** Apply this decision to photos, videos and files leaving this device over an RNode, whether connected by Bluetooth LE or [Wi-Fi](../radio/README.md). A TCP server route skips the radio estimate and warning, even if a remote node later uses radio. Plain text skips the attachment warning but still observes the [radio send limit](#radio-send-limit). If the route is unknown, queue normally and check again when it becomes known.

**Check feasibility before duration.** When the engine confirms a required pause would outlast the receiver’s timeout, use [File too large for radio](#file-too-large-for-radio) before applying the 30-second rule. An uncertain duration or a temporary [radio send limit](#radio-send-limit) alone cannot establish that the transfer will fail.

**Preview the time.** For other local radio transfers, show the estimate beside the prepared size, for example **480 KB · 20–30 min by radio**. Keep the video’s playback duration on its thumbnail. Recalculate after a change to quality, attachments, profile or route. Remove the radio hint if a server will carry the message. Keep [silent preparation](../Video-0.3.0.md#send-without-waiting) and allow Send while processing. Omit an unknown size and avoid showing a stale duration.

**Estimate local transmission only.** Use the prepared message size after compression and privacy processing, including text and overhead. Use the actual outgoing RNode’s confirmed bandwidth, spreading factor and coding rate, including [manual settings](../radio/README.md#adding-and-removing-a-radio). A preset name or SF alone is insufficient. Calibrate with recent measured outgoing transfers under comparable conditions, allowing for setup, retries and airtime restrictions. The nominal bitrate gives an optimistic lower bound on time. Validate the range on hardware before using it to skip a warning. Until measurements support a reliable range, use [Radio time unavailable](index.html?screen=unknown) for the draft, the initial decision and **Review** after Send. The illustrated 30–45 minute range is a fixture. Never infer that a transfer is short from missing measurements.

| Local radio estimate at Send | Result |
| --- | --- |
| [Upper bound at most 30 seconds](index.html?screen=quick) | Send immediately on the user’s tap, including exactly 30 seconds. No confirmation. |
| [Upper bound over 30 seconds](index.html?screen=warning) | Ask **Send by radio?** once. Repeat the size and rounded range, for example **Sending this file (680 KB) could take 30–45 minutes.** |
| [No reliable duration](index.html?screen=unknown) | Show **Radio time unavailable** in the draft. Ask **Send by radio?** with **MagHop can’t estimate how long it will take to send this file (680 KB).** Omit the size if unknown. |

Use the unrounded upper bound for the decision. Round the range outwards for display. A range of 25–31 seconds crosses the threshold, so it requires confirmation. The estimate describes sending over the local radio only. Never promise an arrival time or use a fixed attachment size threshold.

## File too large for radio

Apply the engine’s result to this prepared message and this outgoing radio only. The same file can work with another setup. The boundary needs real radio measurements. Never hard-code a size, infer it from the gallery examples or treat all large files as impossible.

Show **Too large for radio** beside the draft size in place of a duration. Keep Send available. On Send, explain **File too large for radio** and **The transfer would time out while the radio is paused.** Omit **Send by radio** and never queue a radio attempt. A usable TCP route follows normal sending without a radio prompt.

- **[Saved TCP server, currently unavailable](index.html?screen=too-large).** Show **MagHop can wait up to 24 hours for a server.** Only **Wait for server** creates a server-only queue entry. Use the existing [Waiting for server](index.html?screen=waiting) receipt and deadline. **Cancel** or Escape keeps the whole draft. Never turn a blocked radio send into a server wait silently.
- **[No saved TCP server](index.html?screen=too-large-radio-only).** Show **Choose a smaller file or add a server in Connection. Your draft is saved.** The single action **Back to draft** returns to the composer with all attachments and the caption intact. Nothing was sent or queued. Recalculate after replacing a file, lowering quality or changing the route. Wait for a new tap on Send.
- **After Send.** Show [Too large for radio](index.html?screen=review-too-large) under the original message. Follow [Review after Send](#review-after-send).
- **Manual retry.** Check feasibility again. A new window starts only on confirmation or on a usable route that needs no prompt. Dismissing a retry leaves the prior failure intact. Without a saved server, use **Choose a smaller file in a new message or add a server in Connection.** and **Back to chat**. A retry never overwrites the composer.
- **Accessibility.** Read the file size and **Too large for radio** with Send. Announce the explanation and available actions once. Focus **Wait for server** when offered, otherwise the single return action. Return focus to the draft or original receipt after dismissal.

## Available actions

These choices apply only when the file can go by radio or feasibility is uncertain.

- **[At least one TCP server configured](index.html?screen=warning).** A saved but disconnected server counts. Show **You can wait up to 24 hours for a server instead.** Offer **Wait for server** as the primary action and keyboard default, then **Send by radio** and **Cancel**. Use the remaining window if the message is already pending.
- **[No TCP servers configured](index.html?screen=radio-only).** Show **Your radio may be busy during the transfer.** Offer only **Send by radio** and **Cancel**. Keep initial keyboard focus on Cancel. Omit the wait action and its explanation completely, including for uncertain transfers. A local Wi-Fi bridge to an RNode does not count as a TCP server.
- **Wait for server** queues one copy restricted to an eligible server path. Show [Waiting for server](index.html?screen=waiting) with a clock beside the receipt. Preserve this choice if the radio becomes faster, the app restarts or a server becomes unavailable. Never switch to radio automatically. The server may reach the recipient or an eligible relay. This choice leaves inbox settings alone.
- **Send by radio** allows the radio for this message only. Keep the existing 25 MB app limit, privacy protections, relay limits and direct-only choices. Show [byte progress](index.html?screen=sending) for confirmed parts only. Keep the estimate out of the receipt. Require delivery evidence before showing Delivered.
- **Cancel** or Escape before queueing preserves the draft, caption and attachments. A dismissed retry leaves the original failure in place.

**A server becomes usable while the draft question is open.** Dismiss **Send by radio?** automatically. Keep the entire draft, remove the radio estimate and return focus to Send. Announce **Server available. Your draft is ready to send.** once. Nothing leaves the device, enters the queue or starts a deadline. Wait for a fresh tap on Send and check the route again. A saved but unreachable server does not trigger dismissal. An already queued message follows [Review after Send](#review-after-send).

## Review after Send

Use a neutral radio glyph beside the time, the reason and a **Review** button on the same baseline immediately under the outgoing bubble. Keep the same message ID, file, caption, timestamp, position, transfer history and deadline. Leave a newer draft alone. Never open a sheet over another conversation. Red and **Try again** belong to terminal failures.

| What changed | Receipt | Review opens |
| --- | --- | --- |
| The server dropped and the remaining radio option needs consent. | [Send by radio? · Review](index.html?screen=review) | [Send by radio?](index.html?screen=review-options) with the current range or the [no-estimate wording](index.html?screen=unknown). Offer **Wait for server**, **Send by radio** and **Decide later**. |
| Preparation or a changed route revealed that the transfer would time out on radio. | [Too large for radio · Review](index.html?screen=review-too-large) | [File too large for radio](index.html?screen=review-too-large-options) with **Wait for server** and **Decide later**. Never offer a radio override. |

- Recheck the route and feasibility on **Review**, after relaunch and before acting. Show the remaining window with an absolute deadline, for example **MagHop will use a server if one connects before 09:36 tomorrow.** Use the actual day and time. Never start another 24 hours for an existing send.
- **Decide later**, Escape or sheet dismissal returns focus to **Review**. Keep the decision pending. No radio transfer or server-only preference follows from dismissal. **Stop sending** in Message info explicitly ends attempts.
- The initial Send already allows TCP. If a usable server returns within the window, dismiss a stale decision sheet, remove **Review** and continue the original send exactly once. **Wait for server** explicitly rules out radio for the rest of the window, even if the server drops again. **Send by radio** authorizes only this message.
- When the deadline passes without a choice or usable route, remove **Review** and show **Not delivered: No delivery option chosen within 24 hours.** A deliberate server-only wait uses the [server expiry reason](index.html?screen=expired). Use the actual failure when known.
- VoiceOver reads the time and reason together. Expose **Review delivery options for Trail map.pdf** on the adjacent button and as a message action. Keep the icon decorative. Use a minimum 44 pt hit area on touch devices. Wrap controls below the reason if space is tight.

## When the last server is removed

- A [pending decision](index.html?screen=review&servers=none) still belongs to the original message. Offer **Send by radio** only when feasible and **Decide later**. With [a file too large for radio](index.html?screen=review-too-large&servers=none), show **Add a server in Connection to send this file.** and **Decide later** alone. Never offer **Wait for server** or **Back to draft** here.
- An [explicit server-only wait](index.html?screen=waiting&servers=none) stays restricted. Show **Waiting for server · Add a server in Connection**. Explain in Message info that MagHop won’t send it by radio. Resume only if a usable server is added before the original deadline. Keep **Stop sending** and normal expiry available.
- Try **No TCP servers** in the reference during a decision or wait. Select **TCP available** to simulate adding a working server. No choice duplicates the item or resets its deadline.

## Text with no saved server

For a pending plain text, explain what is preventing the next transmission. Keep the message, its original send time and its 24-hour deadline through route changes and restarts. A temporary [radio send limit](#radio-send-limit) and an explicit [Wait for server](index.html?screen=waiting) have their own receipts.

Use the first matching row when no TCP server is saved. A known receive-only frequency still matters if the radio disconnects. Use a neutral clock and wrap a second sentence onto its own line when needed.

| Radio | Chat receipt and Message info status | Route | Message info explanation |
| --- | --- | --- | --- |
| [No radio saved](index.html?screen=text-removed) | Waiting to send. Add a radio or server. | Pending | Add a radio or a server in Connection before the deadline to send this message. |
| [Listen only](index.html?screen=text-listening) | Waiting to send. This radio can only receive. | Pending | Your radio can’t send on this frequency. Change it in Connection, or add a server there, before the deadline. |
| [Off or out of reach](index.html?screen=text-away) | Waiting for the radio to reconnect. | Radio · RNode Alba | Reconnect your radio or add a server in Connection before the deadline. |
| [Ready, all attempts unanswered](index.html?screen=text-waiting) | No answer by radio. Waiting for a signal from your contact. | Radio · RNode Alba | MagHop can try again if it hears your contact on the radio before the deadline. They don’t need to reply. |

Use the actual radio name in place of RNode Alba. After unanswered attempts a radio announcement from the contact can allow another attempt. Reconnecting the radio alone does not reset those attempts.

**[Saved server unavailable](index.html?screen=text-server)**. After all radio attempts go unanswered and no saved server is connected, use **Waiting for a connection.** The route is **Pending**. If the radio can still send and hear the contact, explain **MagHop can retry before the deadline if a server connects or your radio hears from your contact.** Otherwise use **MagHop can try again if a server connects before the deadline.** When a server carries the text, follow the server delivery state.

**Message info** opens from the bubble or receipt. Keep **Original send time** under **Timing**. Under **Delivery**, show **Status**, **Route**, **Trying until** and **Last attempt**. Use **No attempts yet** only if no attempt occurred. The disconnected radio example keeps its earlier attempt at 09:39. Keep **Copy** and **Stop sending** available. Omit **Try again** while pending.

The iPhone Message info comparisons show Listen only, radio disconnected, no radio or server, saved server unavailable and never sent from left to right. Open [Pop Light](../mockups/radio-text-info-light.png), [Pop Dark](../mockups/radio-text-info-dark.png), [Glass Light](../mockups/glass/radio-text-info-light.png) or [Glass Dark](../mockups/glass/radio-text-info-dark.png).

### When the text window ends

Choose the reason from the transmission history even when the radio has since disconnected or been removed.

- [No transmission](index.html?screen=text-unsent) with no saved TCP server and no way to send shows **Not delivered: No radio or server could send it within 24 hours.** The route is **Not recorded**.
- [Radio sent without confirmation](index.html?screen=text-expired) with no saved TCP server shows **Not delivered by radio within 24 hours.** Use the complete sentence once. Keep the recorded radio route.
- With a saved TCP server, retain the engine’s failure reason. Use **Not delivered: No server route within 24 hours.** when the server route stayed unavailable.

Replace the pending timing rows with **Retry window ended** and the exact date and time. Keep **Try again** and **Delete message** beside the receipt and below **Copy** in Message info. Stopping manually keeps the existing stopped wording. Only **Try again** opens a fresh 24-hour window for this same item. If the device still has no route, return to the applicable waiting receipt.

VoiceOver reads each change of status once. Expose **Message info** and the usual message actions, keeping the clock decorative. After a retry, ignore stale failure announcements from the previous window. A [late acknowledgment](#retry-window) updates the original message and announces **Delivered** once, even if another attempt reports the same result.

## Radio send limit

When the outgoing radio reports that it has used its available airtime, keep the message in its original place with a static clock and a secondary receipt. Apply this to [attachments](index.html?screen=limit) and [plain text](index.html?screen=limit&message=text) on this radio only. The radio remains connected. Leave TCP and **Waiting for server** messages alone.

- **Time unknown.** With only the driver's limit flag, use [Radio limit reached · Will retry automatically](index.html?screen=limit&resume=unknown). In **Message info**, explain “Radio limit reached. MagHop will try again automatically when airtime is available and the app is open.” Omit the next-try row. Never calculate the time from the attachment estimate or assume the limit resets on the hour.
- **Known next attempt.** Use [Radio limit reached · Next try at 10:15](index.html?screen=limit) only with a reliable next opportunity for this message. The gallery uses a sample local time. Repeat it as **Next try** in **Message info**. Include the day if it changes. Update or omit a stale time. Keep it consistent with [Connection](../radio/index.html?screen=limit) when this message is next. A next try does not promise delivery.
- **Automatic recovery.** Keep the original deadline, the route choice and any confirmed transfer progress. Avoid red, progress animations, retry prompts and a second warning. When the radio can send again, resume eligible messages while the app is open. If the window has elapsed, follow the normal expiry rule. Keep **Stop sending** available. A manual retry after stopping still respects the limit.
- **Accessibility.** Let the receipt wrap. Announce the pause and resumption once with VoiceOver. Read the next try only when known, with no ticking countdown. Keep the clock decorative and the receipt accessible as **Message info**.

Use the gallery controls to switch between the four file and text variants. Open the receipt to inspect the details. Choose **Airtime available** to simulate automatic resumption. The control is outside the app.

## Retry window

- Recheck the selected route immediately before transfer. If it changes after Send or during preparation, apply the same decision before transmitting attachment bytes. Preserve the message’s position. If confirmation is needed, keep the prompt with that message until the user returns to the conversation. Never interrupt another chat. An explicit server-only choice always takes precedence. If the engine cannot enforce it, keep waiting.
- Persist the route permission with the outgoing identity, selected message, transfer state and original 24-hour deadline. Reuse an explicit choice on automatic retries. Retry only while the app is open. Reopening or reviewing a pending decision leaves the deadline unchanged. [Message info](index.html?screen=info) shows the route, send time, exact deadline and actual last attempt or **No attempts yet**. After one elapsed hour show the deadline under the receipt too.
- **Stop sending** in Message info, the menu or VoiceOver actions cancels future attempts without deleting the message. Keep the existing stopped wording. If the full window elapsed waiting only for a server, show [Not delivered: No server route within 24 hours.](index.html?screen=expired) If a transfer failed, use the actual terminal reason. Keep **Try again** and **Delete message** beside the receipt.
- **Try again** rechecks the route, feasibility, estimate and saved servers. For an eligible radio transfer apply the same 30-second rule before opening a fresh 24-hour window for the same outgoing item. A cancelled retry leaves its prior failure in place. Follow the [existing retry rules](../README.md#failed-message-actions) for acknowledgments, cancellation and confirmed local deletion.

## Devices and access

Use a MagHop decision sheet for both radio questions, including **Review**. Present a bottom sheet on iPhone and in the active Duo conversation. Use a form sheet over the conversation on iPad. On Mac use a native window sheet with the default action at the trailing edge. Keep sidebar selection. Keep the system tint and all other alerts unchanged.

Pair the filled action with its own foreground. The measured contrast of the rendered button colors is 16.55:1 in Pop Dark (`#101114` on `#DDFF29`) and 8.27:1 in Glass Dark (`#10141C` on `#80AEFF`). In light appearance white on Pop `#0A32E5` gives 8.08:1 and white on Glass `#164FB2` gives 7.51:1. Keep the fill opaque.

The open Duo board uses a 466 pt pane. Keep the sheet inside the conversation, clear of the 84 pt rail. In Book or Seated stay on the originating side of the fold. A fold never accepts the warning. Preserve the draft, pending decision and focus.

With VoiceOver, describe Send with the size and estimated range in full units, or read **Radio time unavailable**. Read the dialog title, explanation and available actions once. Announce state changes once. Keep byte progress available on focus and avoid announcing each part. Return focus to the draft after cancellation and the receipt after a choice. At larger text sizes wrap the estimate and action labels, stack actions and scroll the confirmation as one unit. Reduce Motion uses static state transitions.

## Boards

The gallery contains 368 PNGs across 23 scenes, four devices, two themes and two appearances. The four iPhone Message info comparisons are separate. Select a screen below to open its interactive example. **View PNG** opens the corresponding board. **Sample PNG** shows a representative board when the interactive state differs.

Open [Send by radio?](index.html?screen=warning) and choose **Server available**. Verify that the sheet closes, the file and caption remain in the composer and only a new Send creates a message.

Open [Text · No answer by radio](index.html?screen=text-waiting). Inspect the receipt, then choose **Contact heard** to see a new eligible attempt. Reopen the example and choose **Deadline reached** to check the terminal receipt and retry.

Compare **Deadline reached** on [Radio disconnected](index.html?screen=text-away) and [No radio or server](index.html?screen=text-removed). Only the first has an earlier attempt. On the second, **Try again** keeps the message waiting until a route exists. Choose **Server added** to simulate a working connection.

Test **Review** in both states. Close the sheet with **Decide later**, reopen it and simulate **Server available** or **Deadline reached** while it is open. Verify the decision disappears and exactly one message remains. Choose **Wait for server**, then **Server available** and **Server unavailable**. The message should resume waiting without a radio question.

To exercise an unmeasured route after Send, choose **File · No estimate** on the draft with **TCP available**. Press Send, then **Server unavailable** and **Review**. Verify that the sheet omits the duration, offers the same choices and keeps the original deadline. Close and reopen it to check the estimate is still unavailable.

Select **File · Too large for radio** on the draft. Try **TCP configured**, **No TCP servers** and **TCP available**. Press Send after each change. To test a retry, choose **Wait for server**, open the receipt, choose **Stop sending** and press **Try again**.

To check the boundary, select **File · Up to 15 sec**, **File · Up to 30 sec** and **File · Up to 31 sec** on a draft and press Send. Only the third should ask. Compare **TCP configured** and **No TCP servers** with **File · No estimate**. After **Wait for server**, select **Server available** to simulate a usable server path. These controls belong to the reference only.

### iPhone

| Screen | Pop Light | Pop Dark | Glass Light | Glass Dark |
| --- | --- | --- | --- | --- |
| [Attachment draft](index.html?device=iphone&screen=draft) | [Light](boards/pop-light/iphone-draft.png) | [Dark](boards/pop-dark/iphone-draft.png) | [Light](boards/glass-light/iphone-draft.png) | [Dark](boards/glass-dark/iphone-draft.png) |
| [Short transfer](index.html?device=iphone&screen=quick) | [Light](boards/pop-light/iphone-quick.png) | [Dark](boards/pop-dark/iphone-quick.png) | [Light](boards/glass-light/iphone-quick.png) | [Dark](boards/glass-dark/iphone-quick.png) |
| [Send by radio?](index.html?device=iphone&screen=warning) | [Light](boards/pop-light/iphone-warning.png) | [Dark](boards/pop-dark/iphone-warning.png) | [Light](boards/glass-light/iphone-warning.png) | [Dark](boards/glass-dark/iphone-warning.png) |
| [No TCP servers](index.html?device=iphone&screen=radio-only) | [Light](boards/pop-light/iphone-radio-only.png) | [Dark](boards/pop-dark/iphone-radio-only.png) | [Light](boards/glass-light/iphone-radio-only.png) | [Dark](boards/glass-dark/iphone-radio-only.png) |
| [Time unavailable](index.html?device=iphone&screen=unknown) | [Light](boards/pop-light/iphone-unknown.png) | [Dark](boards/pop-dark/iphone-unknown.png) | [Light](boards/glass-light/iphone-unknown.png) | [Dark](boards/glass-dark/iphone-unknown.png) |
| [Too large · Server saved](index.html?device=iphone&screen=too-large) | [Light](boards/pop-light/iphone-too-large.png) | [Dark](boards/pop-dark/iphone-too-large.png) | [Light](boards/glass-light/iphone-too-large.png) | [Dark](boards/glass-dark/iphone-too-large.png) |
| [Too large · No server](index.html?device=iphone&screen=too-large-radio-only) | [Light](boards/pop-light/iphone-too-large-radio-only.png) | [Dark](boards/pop-dark/iphone-too-large-radio-only.png) | [Light](boards/glass-light/iphone-too-large-radio-only.png) | [Dark](boards/glass-dark/iphone-too-large-radio-only.png) |
| [Review · Server lost](index.html?device=iphone&screen=review) | [Light](boards/pop-light/iphone-review.png) | [Dark](boards/pop-dark/iphone-review.png) | [Light](boards/glass-light/iphone-review.png) | [Dark](boards/glass-dark/iphone-review.png) |
| [Review · Send by radio?](index.html?device=iphone&screen=review-options) | [Light](boards/pop-light/iphone-review-options.png) | [Dark](boards/pop-dark/iphone-review-options.png) | [Light](boards/glass-light/iphone-review-options.png) | [Dark](boards/glass-dark/iphone-review-options.png) |
| [Review · Too large](index.html?device=iphone&screen=review-too-large) | [Light](boards/pop-light/iphone-review-too-large.png) | [Dark](boards/pop-dark/iphone-review-too-large.png) | [Light](boards/glass-light/iphone-review-too-large.png) | [Dark](boards/glass-dark/iphone-review-too-large.png) |
| [Review · File too large](index.html?device=iphone&screen=review-too-large-options) | [Light](boards/pop-light/iphone-review-too-large-options.png) | [Dark](boards/pop-dark/iphone-review-too-large-options.png) | [Light](boards/glass-light/iphone-review-too-large-options.png) | [Dark](boards/glass-dark/iphone-review-too-large-options.png) |
| [Waiting for server](index.html?device=iphone&screen=waiting) | [Light](boards/pop-light/iphone-waiting.png) | [Dark](boards/pop-dark/iphone-waiting.png) | [Light](boards/glass-light/iphone-waiting.png) | [Dark](boards/glass-dark/iphone-waiting.png) |
| [Radio limit reached](index.html?device=iphone&screen=limit) | [Light](boards/pop-light/iphone-limit.png) | [Dark](boards/pop-dark/iphone-limit.png) | [Light](boards/glass-light/iphone-limit.png) | [Dark](boards/glass-dark/iphone-limit.png) |
| [Message info](index.html?device=iphone&screen=info) | [Light](boards/pop-light/iphone-info.png) | [Dark](boards/pop-dark/iphone-info.png) | [Light](boards/glass-light/iphone-info.png) | [Dark](boards/glass-dark/iphone-info.png) |
| [Sending by radio](index.html?device=iphone&screen=sending) | [Light](boards/pop-light/iphone-sending.png) | [Dark](boards/pop-dark/iphone-sending.png) | [Light](boards/glass-light/iphone-sending.png) | [Dark](boards/glass-dark/iphone-sending.png) |
| [Window expired](index.html?device=iphone&screen=expired) | [Light](boards/pop-light/iphone-expired.png) | [Dark](boards/pop-dark/iphone-expired.png) | [Light](boards/glass-light/iphone-expired.png) | [Dark](boards/glass-dark/iphone-expired.png) |
| [Text · No answer by radio](index.html?device=iphone&screen=text-waiting) | [Light](boards/pop-light/iphone-text-waiting.png) | [Dark](boards/pop-dark/iphone-text-waiting.png) | [Light](boards/glass-light/iphone-text-waiting.png) | [Dark](boards/glass-dark/iphone-text-waiting.png) |
| [Text · Listen only](index.html?device=iphone&screen=text-listening) | [Light](boards/pop-light/iphone-text-listening.png) | [Dark](boards/pop-dark/iphone-text-listening.png) | [Light](boards/glass-light/iphone-text-listening.png) | [Dark](boards/glass-dark/iphone-text-listening.png) |
| [Text · Radio disconnected](index.html?device=iphone&screen=text-away) | [Light](boards/pop-light/iphone-text-away.png) | [Dark](boards/pop-dark/iphone-text-away.png) | [Light](boards/glass-light/iphone-text-away.png) | [Dark](boards/glass-dark/iphone-text-away.png) |
| [Text · No radio or server](index.html?device=iphone&screen=text-removed) | [Light](boards/pop-light/iphone-text-removed.png) | [Dark](boards/pop-dark/iphone-text-removed.png) | [Light](boards/glass-light/iphone-text-removed.png) | [Dark](boards/glass-dark/iphone-text-removed.png) |
| [Text · Server unavailable](index.html?device=iphone&screen=text-server) | [Light](boards/pop-light/iphone-text-server.png) | [Dark](boards/pop-dark/iphone-text-server.png) | [Light](boards/glass-light/iphone-text-server.png) | [Dark](boards/glass-dark/iphone-text-server.png) |
| [Text · Radio window ended](index.html?device=iphone&screen=text-expired) | [Light](boards/pop-light/iphone-text-expired.png) | [Dark](boards/pop-dark/iphone-text-expired.png) | [Light](boards/glass-light/iphone-text-expired.png) | [Dark](boards/glass-dark/iphone-text-expired.png) |
| [Text · Never sent](index.html?device=iphone&screen=text-unsent) | [Light](boards/pop-light/iphone-text-unsent.png) | [Dark](boards/pop-dark/iphone-text-unsent.png) | [Light](boards/glass-light/iphone-text-unsent.png) | [Dark](boards/glass-dark/iphone-text-unsent.png) |

### iPad

| Screen | Pop Light | Pop Dark | Glass Light | Glass Dark |
| --- | --- | --- | --- | --- |
| [Attachment draft](index.html?device=ipad&screen=draft) | [Light](boards/pop-light/ipad-draft.png) | [Dark](boards/pop-dark/ipad-draft.png) | [Light](boards/glass-light/ipad-draft.png) | [Dark](boards/glass-dark/ipad-draft.png) |
| [Short transfer](index.html?device=ipad&screen=quick) | [Light](boards/pop-light/ipad-quick.png) | [Dark](boards/pop-dark/ipad-quick.png) | [Light](boards/glass-light/ipad-quick.png) | [Dark](boards/glass-dark/ipad-quick.png) |
| [Send by radio?](index.html?device=ipad&screen=warning) | [Light](boards/pop-light/ipad-warning.png) | [Dark](boards/pop-dark/ipad-warning.png) | [Light](boards/glass-light/ipad-warning.png) | [Dark](boards/glass-dark/ipad-warning.png) |
| [No TCP servers](index.html?device=ipad&screen=radio-only) | [Light](boards/pop-light/ipad-radio-only.png) | [Dark](boards/pop-dark/ipad-radio-only.png) | [Light](boards/glass-light/ipad-radio-only.png) | [Dark](boards/glass-dark/ipad-radio-only.png) |
| [Time unavailable](index.html?device=ipad&screen=unknown) | [Light](boards/pop-light/ipad-unknown.png) | [Dark](boards/pop-dark/ipad-unknown.png) | [Light](boards/glass-light/ipad-unknown.png) | [Dark](boards/glass-dark/ipad-unknown.png) |
| [Too large · Server saved](index.html?device=ipad&screen=too-large) | [Light](boards/pop-light/ipad-too-large.png) | [Dark](boards/pop-dark/ipad-too-large.png) | [Light](boards/glass-light/ipad-too-large.png) | [Dark](boards/glass-dark/ipad-too-large.png) |
| [Too large · No server](index.html?device=ipad&screen=too-large-radio-only) | [Light](boards/pop-light/ipad-too-large-radio-only.png) | [Dark](boards/pop-dark/ipad-too-large-radio-only.png) | [Light](boards/glass-light/ipad-too-large-radio-only.png) | [Dark](boards/glass-dark/ipad-too-large-radio-only.png) |
| [Review · Server lost](index.html?device=ipad&screen=review) | [Light](boards/pop-light/ipad-review.png) | [Dark](boards/pop-dark/ipad-review.png) | [Light](boards/glass-light/ipad-review.png) | [Dark](boards/glass-dark/ipad-review.png) |
| [Review · Send by radio?](index.html?device=ipad&screen=review-options) | [Light](boards/pop-light/ipad-review-options.png) | [Dark](boards/pop-dark/ipad-review-options.png) | [Light](boards/glass-light/ipad-review-options.png) | [Dark](boards/glass-dark/ipad-review-options.png) |
| [Review · Too large](index.html?device=ipad&screen=review-too-large) | [Light](boards/pop-light/ipad-review-too-large.png) | [Dark](boards/pop-dark/ipad-review-too-large.png) | [Light](boards/glass-light/ipad-review-too-large.png) | [Dark](boards/glass-dark/ipad-review-too-large.png) |
| [Review · File too large](index.html?device=ipad&screen=review-too-large-options) | [Light](boards/pop-light/ipad-review-too-large-options.png) | [Dark](boards/pop-dark/ipad-review-too-large-options.png) | [Light](boards/glass-light/ipad-review-too-large-options.png) | [Dark](boards/glass-dark/ipad-review-too-large-options.png) |
| [Waiting for server](index.html?device=ipad&screen=waiting) | [Light](boards/pop-light/ipad-waiting.png) | [Dark](boards/pop-dark/ipad-waiting.png) | [Light](boards/glass-light/ipad-waiting.png) | [Dark](boards/glass-dark/ipad-waiting.png) |
| [Radio limit reached](index.html?device=ipad&screen=limit) | [Light](boards/pop-light/ipad-limit.png) | [Dark](boards/pop-dark/ipad-limit.png) | [Light](boards/glass-light/ipad-limit.png) | [Dark](boards/glass-dark/ipad-limit.png) |
| [Message info](index.html?device=ipad&screen=info) | [Light](boards/pop-light/ipad-info.png) | [Dark](boards/pop-dark/ipad-info.png) | [Light](boards/glass-light/ipad-info.png) | [Dark](boards/glass-dark/ipad-info.png) |
| [Sending by radio](index.html?device=ipad&screen=sending) | [Light](boards/pop-light/ipad-sending.png) | [Dark](boards/pop-dark/ipad-sending.png) | [Light](boards/glass-light/ipad-sending.png) | [Dark](boards/glass-dark/ipad-sending.png) |
| [Window expired](index.html?device=ipad&screen=expired) | [Light](boards/pop-light/ipad-expired.png) | [Dark](boards/pop-dark/ipad-expired.png) | [Light](boards/glass-light/ipad-expired.png) | [Dark](boards/glass-dark/ipad-expired.png) |
| [Text · No answer by radio](index.html?device=ipad&screen=text-waiting) | [Light](boards/pop-light/ipad-text-waiting.png) | [Dark](boards/pop-dark/ipad-text-waiting.png) | [Light](boards/glass-light/ipad-text-waiting.png) | [Dark](boards/glass-dark/ipad-text-waiting.png) |
| [Text · Listen only](index.html?device=ipad&screen=text-listening) | [Light](boards/pop-light/ipad-text-listening.png) | [Dark](boards/pop-dark/ipad-text-listening.png) | [Light](boards/glass-light/ipad-text-listening.png) | [Dark](boards/glass-dark/ipad-text-listening.png) |
| [Text · Radio disconnected](index.html?device=ipad&screen=text-away) | [Light](boards/pop-light/ipad-text-away.png) | [Dark](boards/pop-dark/ipad-text-away.png) | [Light](boards/glass-light/ipad-text-away.png) | [Dark](boards/glass-dark/ipad-text-away.png) |
| [Text · No radio or server](index.html?device=ipad&screen=text-removed) | [Light](boards/pop-light/ipad-text-removed.png) | [Dark](boards/pop-dark/ipad-text-removed.png) | [Light](boards/glass-light/ipad-text-removed.png) | [Dark](boards/glass-dark/ipad-text-removed.png) |
| [Text · Server unavailable](index.html?device=ipad&screen=text-server) | [Light](boards/pop-light/ipad-text-server.png) | [Dark](boards/pop-dark/ipad-text-server.png) | [Light](boards/glass-light/ipad-text-server.png) | [Dark](boards/glass-dark/ipad-text-server.png) |
| [Text · Radio window ended](index.html?device=ipad&screen=text-expired) | [Light](boards/pop-light/ipad-text-expired.png) | [Dark](boards/pop-dark/ipad-text-expired.png) | [Light](boards/glass-light/ipad-text-expired.png) | [Dark](boards/glass-dark/ipad-text-expired.png) |
| [Text · Never sent](index.html?device=ipad&screen=text-unsent) | [Light](boards/pop-light/ipad-text-unsent.png) | [Dark](boards/pop-dark/ipad-text-unsent.png) | [Light](boards/glass-light/ipad-text-unsent.png) | [Dark](boards/glass-dark/ipad-text-unsent.png) |

### Mac

| Screen | Pop Light | Pop Dark | Glass Light | Glass Dark |
| --- | --- | --- | --- | --- |
| [Attachment draft](index.html?device=mac&screen=draft) | [Light](boards/pop-light/mac-draft.png) | [Dark](boards/pop-dark/mac-draft.png) | [Light](boards/glass-light/mac-draft.png) | [Dark](boards/glass-dark/mac-draft.png) |
| [Short transfer](index.html?device=mac&screen=quick) | [Light](boards/pop-light/mac-quick.png) | [Dark](boards/pop-dark/mac-quick.png) | [Light](boards/glass-light/mac-quick.png) | [Dark](boards/glass-dark/mac-quick.png) |
| [Send by radio?](index.html?device=mac&screen=warning) | [Light](boards/pop-light/mac-warning.png) | [Dark](boards/pop-dark/mac-warning.png) | [Light](boards/glass-light/mac-warning.png) | [Dark](boards/glass-dark/mac-warning.png) |
| [No TCP servers](index.html?device=mac&screen=radio-only) | [Light](boards/pop-light/mac-radio-only.png) | [Dark](boards/pop-dark/mac-radio-only.png) | [Light](boards/glass-light/mac-radio-only.png) | [Dark](boards/glass-dark/mac-radio-only.png) |
| [Time unavailable](index.html?device=mac&screen=unknown) | [Light](boards/pop-light/mac-unknown.png) | [Dark](boards/pop-dark/mac-unknown.png) | [Light](boards/glass-light/mac-unknown.png) | [Dark](boards/glass-dark/mac-unknown.png) |
| [Too large · Server saved](index.html?device=mac&screen=too-large) | [Light](boards/pop-light/mac-too-large.png) | [Dark](boards/pop-dark/mac-too-large.png) | [Light](boards/glass-light/mac-too-large.png) | [Dark](boards/glass-dark/mac-too-large.png) |
| [Too large · No server](index.html?device=mac&screen=too-large-radio-only) | [Light](boards/pop-light/mac-too-large-radio-only.png) | [Dark](boards/pop-dark/mac-too-large-radio-only.png) | [Light](boards/glass-light/mac-too-large-radio-only.png) | [Dark](boards/glass-dark/mac-too-large-radio-only.png) |
| [Review · Server lost](index.html?device=mac&screen=review) | [Light](boards/pop-light/mac-review.png) | [Dark](boards/pop-dark/mac-review.png) | [Light](boards/glass-light/mac-review.png) | [Dark](boards/glass-dark/mac-review.png) |
| [Review · Send by radio?](index.html?device=mac&screen=review-options) | [Light](boards/pop-light/mac-review-options.png) | [Dark](boards/pop-dark/mac-review-options.png) | [Light](boards/glass-light/mac-review-options.png) | [Dark](boards/glass-dark/mac-review-options.png) |
| [Review · Too large](index.html?device=mac&screen=review-too-large) | [Light](boards/pop-light/mac-review-too-large.png) | [Dark](boards/pop-dark/mac-review-too-large.png) | [Light](boards/glass-light/mac-review-too-large.png) | [Dark](boards/glass-dark/mac-review-too-large.png) |
| [Review · File too large](index.html?device=mac&screen=review-too-large-options) | [Light](boards/pop-light/mac-review-too-large-options.png) | [Dark](boards/pop-dark/mac-review-too-large-options.png) | [Light](boards/glass-light/mac-review-too-large-options.png) | [Dark](boards/glass-dark/mac-review-too-large-options.png) |
| [Waiting for server](index.html?device=mac&screen=waiting) | [Light](boards/pop-light/mac-waiting.png) | [Dark](boards/pop-dark/mac-waiting.png) | [Light](boards/glass-light/mac-waiting.png) | [Dark](boards/glass-dark/mac-waiting.png) |
| [Radio limit reached](index.html?device=mac&screen=limit) | [Light](boards/pop-light/mac-limit.png) | [Dark](boards/pop-dark/mac-limit.png) | [Light](boards/glass-light/mac-limit.png) | [Dark](boards/glass-dark/mac-limit.png) |
| [Message info](index.html?device=mac&screen=info) | [Light](boards/pop-light/mac-info.png) | [Dark](boards/pop-dark/mac-info.png) | [Light](boards/glass-light/mac-info.png) | [Dark](boards/glass-dark/mac-info.png) |
| [Sending by radio](index.html?device=mac&screen=sending) | [Light](boards/pop-light/mac-sending.png) | [Dark](boards/pop-dark/mac-sending.png) | [Light](boards/glass-light/mac-sending.png) | [Dark](boards/glass-dark/mac-sending.png) |
| [Window expired](index.html?device=mac&screen=expired) | [Light](boards/pop-light/mac-expired.png) | [Dark](boards/pop-dark/mac-expired.png) | [Light](boards/glass-light/mac-expired.png) | [Dark](boards/glass-dark/mac-expired.png) |
| [Text · No answer by radio](index.html?device=mac&screen=text-waiting) | [Light](boards/pop-light/mac-text-waiting.png) | [Dark](boards/pop-dark/mac-text-waiting.png) | [Light](boards/glass-light/mac-text-waiting.png) | [Dark](boards/glass-dark/mac-text-waiting.png) |
| [Text · Listen only](index.html?device=mac&screen=text-listening) | [Light](boards/pop-light/mac-text-listening.png) | [Dark](boards/pop-dark/mac-text-listening.png) | [Light](boards/glass-light/mac-text-listening.png) | [Dark](boards/glass-dark/mac-text-listening.png) |
| [Text · Radio disconnected](index.html?device=mac&screen=text-away) | [Light](boards/pop-light/mac-text-away.png) | [Dark](boards/pop-dark/mac-text-away.png) | [Light](boards/glass-light/mac-text-away.png) | [Dark](boards/glass-dark/mac-text-away.png) |
| [Text · No radio or server](index.html?device=mac&screen=text-removed) | [Light](boards/pop-light/mac-text-removed.png) | [Dark](boards/pop-dark/mac-text-removed.png) | [Light](boards/glass-light/mac-text-removed.png) | [Dark](boards/glass-dark/mac-text-removed.png) |
| [Text · Server unavailable](index.html?device=mac&screen=text-server) | [Light](boards/pop-light/mac-text-server.png) | [Dark](boards/pop-dark/mac-text-server.png) | [Light](boards/glass-light/mac-text-server.png) | [Dark](boards/glass-dark/mac-text-server.png) |
| [Text · Radio window ended](index.html?device=mac&screen=text-expired) | [Light](boards/pop-light/mac-text-expired.png) | [Dark](boards/pop-dark/mac-text-expired.png) | [Light](boards/glass-light/mac-text-expired.png) | [Dark](boards/glass-dark/mac-text-expired.png) |
| [Text · Never sent](index.html?device=mac&screen=text-unsent) | [Light](boards/pop-light/mac-text-unsent.png) | [Dark](boards/pop-dark/mac-text-unsent.png) | [Light](boards/glass-light/mac-text-unsent.png) | [Dark](boards/glass-dark/mac-text-unsent.png) |

### iPhone Duo

| Screen | Pop Light | Pop Dark | Glass Light | Glass Dark |
| --- | --- | --- | --- | --- |
| [Attachment draft](index.html?device=duo&screen=draft) | [Light](boards/pop-light/duo-draft.png) | [Dark](boards/pop-dark/duo-draft.png) | [Light](boards/glass-light/duo-draft.png) | [Dark](boards/glass-dark/duo-draft.png) |
| [Short transfer](index.html?device=duo&screen=quick) | [Light](boards/pop-light/duo-quick.png) | [Dark](boards/pop-dark/duo-quick.png) | [Light](boards/glass-light/duo-quick.png) | [Dark](boards/glass-dark/duo-quick.png) |
| [Send by radio?](index.html?device=duo&screen=warning) | [Light](boards/pop-light/duo-warning.png) | [Dark](boards/pop-dark/duo-warning.png) | [Light](boards/glass-light/duo-warning.png) | [Dark](boards/glass-dark/duo-warning.png) |
| [No TCP servers](index.html?device=duo&screen=radio-only) | [Light](boards/pop-light/duo-radio-only.png) | [Dark](boards/pop-dark/duo-radio-only.png) | [Light](boards/glass-light/duo-radio-only.png) | [Dark](boards/glass-dark/duo-radio-only.png) |
| [Time unavailable](index.html?device=duo&screen=unknown) | [Light](boards/pop-light/duo-unknown.png) | [Dark](boards/pop-dark/duo-unknown.png) | [Light](boards/glass-light/duo-unknown.png) | [Dark](boards/glass-dark/duo-unknown.png) |
| [Too large · Server saved](index.html?device=duo&screen=too-large) | [Light](boards/pop-light/duo-too-large.png) | [Dark](boards/pop-dark/duo-too-large.png) | [Light](boards/glass-light/duo-too-large.png) | [Dark](boards/glass-dark/duo-too-large.png) |
| [Too large · No server](index.html?device=duo&screen=too-large-radio-only) | [Light](boards/pop-light/duo-too-large-radio-only.png) | [Dark](boards/pop-dark/duo-too-large-radio-only.png) | [Light](boards/glass-light/duo-too-large-radio-only.png) | [Dark](boards/glass-dark/duo-too-large-radio-only.png) |
| [Review · Server lost](index.html?device=duo&screen=review) | [Light](boards/pop-light/duo-review.png) | [Dark](boards/pop-dark/duo-review.png) | [Light](boards/glass-light/duo-review.png) | [Dark](boards/glass-dark/duo-review.png) |
| [Review · Send by radio?](index.html?device=duo&screen=review-options) | [Light](boards/pop-light/duo-review-options.png) | [Dark](boards/pop-dark/duo-review-options.png) | [Light](boards/glass-light/duo-review-options.png) | [Dark](boards/glass-dark/duo-review-options.png) |
| [Review · Too large](index.html?device=duo&screen=review-too-large) | [Light](boards/pop-light/duo-review-too-large.png) | [Dark](boards/pop-dark/duo-review-too-large.png) | [Light](boards/glass-light/duo-review-too-large.png) | [Dark](boards/glass-dark/duo-review-too-large.png) |
| [Review · File too large](index.html?device=duo&screen=review-too-large-options) | [Light](boards/pop-light/duo-review-too-large-options.png) | [Dark](boards/pop-dark/duo-review-too-large-options.png) | [Light](boards/glass-light/duo-review-too-large-options.png) | [Dark](boards/glass-dark/duo-review-too-large-options.png) |
| [Waiting for server](index.html?device=duo&screen=waiting) | [Light](boards/pop-light/duo-waiting.png) | [Dark](boards/pop-dark/duo-waiting.png) | [Light](boards/glass-light/duo-waiting.png) | [Dark](boards/glass-dark/duo-waiting.png) |
| [Radio limit reached](index.html?device=duo&screen=limit) | [Light](boards/pop-light/duo-limit.png) | [Dark](boards/pop-dark/duo-limit.png) | [Light](boards/glass-light/duo-limit.png) | [Dark](boards/glass-dark/duo-limit.png) |
| [Message info](index.html?device=duo&screen=info) | [Light](boards/pop-light/duo-info.png) | [Dark](boards/pop-dark/duo-info.png) | [Light](boards/glass-light/duo-info.png) | [Dark](boards/glass-dark/duo-info.png) |
| [Sending by radio](index.html?device=duo&screen=sending) | [Light](boards/pop-light/duo-sending.png) | [Dark](boards/pop-dark/duo-sending.png) | [Light](boards/glass-light/duo-sending.png) | [Dark](boards/glass-dark/duo-sending.png) |
| [Window expired](index.html?device=duo&screen=expired) | [Light](boards/pop-light/duo-expired.png) | [Dark](boards/pop-dark/duo-expired.png) | [Light](boards/glass-light/duo-expired.png) | [Dark](boards/glass-dark/duo-expired.png) |
| [Text · No answer by radio](index.html?device=duo&screen=text-waiting) | [Light](boards/pop-light/duo-text-waiting.png) | [Dark](boards/pop-dark/duo-text-waiting.png) | [Light](boards/glass-light/duo-text-waiting.png) | [Dark](boards/glass-dark/duo-text-waiting.png) |
| [Text · Listen only](index.html?device=duo&screen=text-listening) | [Light](boards/pop-light/duo-text-listening.png) | [Dark](boards/pop-dark/duo-text-listening.png) | [Light](boards/glass-light/duo-text-listening.png) | [Dark](boards/glass-dark/duo-text-listening.png) |
| [Text · Radio disconnected](index.html?device=duo&screen=text-away) | [Light](boards/pop-light/duo-text-away.png) | [Dark](boards/pop-dark/duo-text-away.png) | [Light](boards/glass-light/duo-text-away.png) | [Dark](boards/glass-dark/duo-text-away.png) |
| [Text · No radio or server](index.html?device=duo&screen=text-removed) | [Light](boards/pop-light/duo-text-removed.png) | [Dark](boards/pop-dark/duo-text-removed.png) | [Light](boards/glass-light/duo-text-removed.png) | [Dark](boards/glass-dark/duo-text-removed.png) |
| [Text · Server unavailable](index.html?device=duo&screen=text-server) | [Light](boards/pop-light/duo-text-server.png) | [Dark](boards/pop-dark/duo-text-server.png) | [Light](boards/glass-light/duo-text-server.png) | [Dark](boards/glass-dark/duo-text-server.png) |
| [Text · Radio window ended](index.html?device=duo&screen=text-expired) | [Light](boards/pop-light/duo-text-expired.png) | [Dark](boards/pop-dark/duo-text-expired.png) | [Light](boards/glass-light/duo-text-expired.png) | [Dark](boards/glass-dark/duo-text-expired.png) |
| [Text · Never sent](index.html?device=duo&screen=text-unsent) | [Light](boards/pop-light/duo-text-unsent.png) | [Dark](boards/pop-dark/duo-text-unsent.png) | [Light](boards/glass-light/duo-text-unsent.png) | [Dark](boards/glass-dark/duo-text-unsent.png) |
