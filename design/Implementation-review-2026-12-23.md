# Implementation review · 23 December 2026

This updates the [22 December handoff](Implementation-review-2026-12-22.md). The numbers match the developer’s questions. See the accompanying iPhone Duo change for the measured layouts and the nine interactive views.

## 13 and 14 · Seated typing and reading

**Keep the composer above the fold while the software keyboard is open.** In the 669 × 951 pt example the thread and composer end at y 455.5. The fold ends at y 495.5 and the keyboard begins around y 506. Leave the 10.5 pt gap clear. Use the actual keyboard frame and safe areas.

When the keyboard closes, move the latest message and composer below the fold. Use the chat background for the remaining space. Keep the same message, draft and reading position through the change. See the Duo handoff for the layout with a long message or a hardware keyboard.

## 1 and 7 · Mac conversation

- In the [short message examples](macos/Boards.html#system), anchor **Reply** and **More** to the painted bubble. Put the nearest 28 pt target 5 pt outside its edge and 4 pt below its top. Use the leading side for outgoing messages and the trailing side for incoming. The reaction, timestamp and receipt may extend beyond the bubble. They do not move the controls. Keep the hover region continuous through the gap and support keyboard focus.
- Align [attachments](MagHop-macOS.html?screen=attachment) and the [reply quote](MagHop-macOS.html?screen=reply) with the actual leading edge of the text field. The current inset is **49 pt**. Use one layout guide for all three.

## 2 and 6 · Color roles

Use the following opaque foregrounds for the light iPhone surfaces in [Chats](MagHop-iOS.html?screen=mvp-chats#library), a conversation, a form and Settings.

| Role | Pop Light | Glass Light |
| --- | --- | --- |
| App text on the canvas, a neutral row or a white card | `#525562` | `#475970` |
| Muted design reference chrome | `#525562` | `#526174` |

Use the app text role for previews, timestamps, neutral delivery and retry notes, row subtitles, field labels, placeholder text and supporting copy. Avoid multiplying the color by another opacity. Keep dedicated colors for outgoing bubbles, actionable links, warnings, failures and status indicators. Preserve accessibility contrast overrides. The lighter system secondary measured on the device loses legibility at caption size.

For [Glass Dark filters](MagHop-iOS.html?screen=mvp-chats&theme=glass&scheme=dark#library), use white text on the deep selected fill **`#264D86`** on iPhone. The existing iPad and Mac selected fill is **`#22559C`** with white text. Reserve **`#80AEFF`** for links on dark surfaces. All and Unread share the same selection treatment and selected trait. Switches keep the track in the prior handoff.

## 3 · New chat

Show the elapsed time since the last announce or message in the discovery rows. A peer last heard 45 minutes ago belongs under **Heard earlier** with **45 min ago**. The first 30 minutes determine the active group. Keep the two-hour **Active** label in conversation headers and contact details. An open link keeps its separate dot. Avoid inventing a time when none is known.

[Phone](MagHop-iOS.html?screen=mvp-peerActiveCap#library) · [iPad](MagHop-iPadOS.html?screen=new) · [Mac](MagHop-macOS.html?screen=new)

## 4 · Retry an inbox check

Keep the existing [failure notice](MagHop-iOS.html?screen=mvp-offRelayWait#library) while the next check runs. Keep its reason, height and position. Replace **Try again** in place with disabled **Checking…** and update the usual one-line status. Ignore simultaneous retries. The [in-progress example](MagHop-iOS.html?screen=mvp-offRetry#library) uses the same rows.

On success remove the notice once, preserving the visible chat anchor. On failure update the reason and restore the action in place. Hide the notice during transport loss. Clear stale progress and ignore late completions from a previous connection. Announce the outcome once and preserve focus.

## 5 · Scheduled message retry

Keep the reason and next time. In **Alice couldn’t be reached directly. Next attempt at 21:50.** move the entire second sentence to the next line if needed. Let it wrap at accessibility sizes when it cannot fit on a line by itself. Keep the time with its preposition, honor local formatting and include the day across midnight. The [example](MagHop-iOS.html?screen=mvp-retryWait#library) uses its own clock. [Message info](MagHop-iOS.html?screen=mvp-retryInfo#library) keeps the precise schedule.

## 8 · Address editing

Keep the current monospaced size on a single, horizontally scrolling line. Follow the caret, allow Select All and paste, and announce validation separately. Never insert a hyphen, line break or ellipsis into a value. Read-only addresses may still wrap at character boundaries and copy as one uninterrupted string.

[Add contact](MagHop-iOS.html?screen=mvp-addAddress#library) · [Block by address](MagHop-iOS.html?screen=mvp-bcAdd#library) · [Relay address](MagHop-iOS.html?screen=mvp-rlAddress#library)

## 9–12 · Duo navigation

Upright and flat uses one column. Book mode splits at the measured fold margins, x 455.5 to 495.5 in the 951 × 669 example. Reserve 381 / 570 for the flat landscape layout. Seated with no selection shows Chats as a single column. Keep Mute or Unmute, Block, Report and Delete chat in the system overflow.

## 15 · Prefer MagHop inboxes

When Automatic has the preference on and is using a different eligible relay, name that relay and show this hint under the switch.

> MagHop is using another relay for now. It will switch to the MagHop inbox when it’s available.

The active choice is known. The state of the preferred inbox may be unknown. Show the default explanation again when the preferred inbox is selected. Preserve the existing empty and manual states.

[Phone](MagHop-iOS.html?screen=mvp-rlFallback#library) · [iPad](MagHop-iPadOS.html?screen=relay-fallback) · [Mac](MagHop-macOS.html?screen=relay-fallback)
