# Implementation review · 27 December 2026

Decisions for the implementation at `cc606298`. The current examples cover Pop and Glass in Light and Dark. These decisions supersede older examples for the same states.

## Media privacy

Use [Photos and videos → Remove metadata](Video-0.3.0.md#photos-and-videos). That section has the exact copy, platform exceptions and blocking error. Preserve the existing photo preference. On iPhone, Duo and iPad, Files keeps original bytes. Mac applies the preference to every supported photo and video. Original quality respects the switch.

## Activity log

Follow [Reading the log](README.md#reading-the-log). The current implementation is approved. A busy server can add hundreds of events while someone reads the first row. Keep that row and its displayed name still until the reader chooses **New events**. Try the [phone](MagHop-iOS.html?screen=mvp-alReading#library), [tablet](MagHop-iPadOS.html?screen=activity) and [Mac](MagHop-macOS.html?screen=activity) examples.

## Eight decisions

| # | Surface | Decision |
| --- | --- | --- |
| 1 | [Mac Connection](MagHop-macOS.html?screen=connection-retry) | Reserve a 32 pt line below the status for the connected count, **Connect**, or **Retry now** with the next attempt time. Keep the search field still while typing. A single paused server goes in its row while another server is connected. |
| 2 | [Mac offline](MagHop-macOS.html?screen=peer-search-offline) | Keep **Connect** under **Disconnected**. Leave **Done** at the bottom. Keep the field if disconnection occurs during a search. |
| 3 | [Search in New chat](MagHop-macOS.html?screen=new-from-peers) | Use the same sheet. **Back** or Escape returns to the originating Connection or server view, with the original query, focus and scroll position. Edits in New chat are independent. Opening New chat from Chats keeps its regular dismissal. |
| 4 | [Duo active peers](MagHop-iPhone-Duo.html?screen=peer-open) | Use the adaptive primary label for titles in every posture, including seated. Reserve the accent for actions. |
| 5 | [Duo Settings](MagHop-iPhone-Duo.html?screen=seated-settings) | Split full-display content at the fold. Put the profile and navigation above, appearance controls below. For **Enter LXMF address**, keep the entire form and action above the keyboard. See the [Duo handoff](duo/README.md). |
| 6 | [Duo playback](MagHop-iPhone-Duo.html?screen=video-seated) | Use the system captions symbol, filled when on. Give it the accessible label **Captions** and its current value. Omit it when the file has no captions. |
| 7 | [Incoming video](MagHop-iOS.html?screen=mvp-viChecking#library) | Keep the current first check. A notification can appear immediately using **Attachment** only where preview settings allow it. Hold the text with the attachment until the first verification succeeds. Respect existing block and signature rules. Generate a poster only after media verification. |
| 8 | [Saved contacts](MagHop-iOS.html?screen=mvp-contacts#library) | Keep **#** last, including filtered results. Use the device locale for letters across writing systems. Group digits, emoji, symbols, punctuation and empty names under **#**. |

## Copy approved for shipping

| Situation | English copy | Behavior |
| --- | --- | --- |
| Second movie | Only one video per message. | Keep the selected video. |
| Photo and movie selected together | Send photos separately from a video. | Keep the prior draft. |
| Unreadable movie | This video could not be read. | Allow removal or replacement. |
| Camera permission denied | Allow camera access in Settings to take a photo or a video. Your draft stays here. | Offer system settings and dismissal. |
| A repeat attempt would fail in the same way | Use Original | Recheck the size and privacy choice. Use **Try again** only for a transient preparation error. If Original cannot work, offer shortening, removal or replacement. |

## Licenses and delivery

- **Licenses** is approved in Settings on iPhone and iPad and in Help on Mac. Open with “MagHop is free software under the GNU General Public License, version 3 or later.” Show **Source code** with [github.com/valeriogioia/MagHop](https://github.com/valeriogioia/MagHop) as the readable address. Keep the text readable offline.
- **Couldn’t verify attachment** is [reserved for a future integrity failure](MagHop-iOS.html?screen=mvp-viInvalid#library). No new engine state is required. An interrupted download and an unsupported codec already have distinct treatments.
- **Transfer interrupted** keeps the pending message and its deadline. No adjacent **Try again**. Keep **Stop sending** available to the sender. [After a stop](MagHop-iOS.html?screen=mvp-viStopped#library) or expiry, **Try again** starts a fresh 24 hours. An interrupted incoming transfer cannot be restarted by the recipient. Keep any existing **Ask to resend** action separate.
- **Chats** keeps the last message preview while a video is in the composer. Omit **Draft: Video**.
- **Routing** is approved. Request paths for up to five recent contacts after connecting and for the selected contact on opening a conversation. Rows continue to read cached state. No additional copy.
