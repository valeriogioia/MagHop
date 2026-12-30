# Animated GIFs · MH-011

[Open the prototype](index.html) · [iPhone](index.html?device=iphone) · [iPad](index.html?device=ipad) · [Mac](index.html?device=mac) · [iPhone Duo](index.html?device=duo) · [Save the original sample](airmail.gif)

**Proposal for after 1.0.0.** Open a local checkout, select **Before sending**, edit the caption and tap Send. Pause or replay the picture, expand it, then use Save or Share. Switch device, theme and appearance without leaving the example. Choose **Reduce Motion** or **Low Power Mode** to try one manual play. An actual system Reduce Motion preference always wins.

Use the [attachment rules](../README.md#attachments) and [full-photo layout](../README.md#full-photos-in-chat--rm-084). Compare the [iPad draft](../MagHop-iPadOS.html?screen=attachment), [iPad photo viewer](../MagHop-iPadOS.html?screen=photo) and [Mac photo viewer](../MagHop-macOS.html?screen=photo).

**Keyboard.** For a simulated paste, focus the editor and press ⌘V or Ctrl+V. The prototype stages the sample without inspecting the clipboard. Press Return on Mac or ⌘Return on iPad to send the sample draft. On Mac, use Shift+Return for a new line. With keyboard focus on a picture, press Space to toggle playback. Escape closes one presentation at a time.

## Playback

- **[In chat](index.html?scene=chat).** Start silently when the message is visible in the foreground and eligible for display. Stop when offscreen, covered or in the background. Count only visible playback. Complete three loops, then rest on the first frame with the **GIF** mark. Returning to a resting item leaves it still. Reusing a row for a different message resets the count. Keep the marked frame visible while paused.
- **[Replay](index.html?scene=manual).** Tap the picture to pause or resume. At rest, tap for three more loops. Keep the pause or play symbol on a dark backing, separate from the GIF mark. In Reduce Motion or Low Power Mode, always start still and play just once on request. Enabling either preference during playback stops it and restores frame one. Never steal audio focus.
- **[Full screen](index.html?scene=viewer).** The top corner control opens the same picture fitted inside the photo viewer. Stop inline playback while the viewer is open. Use the same motion rules there. Close or Escape returns to the message without moving the conversation. Save the animated file and share the GIF itself. Never export the poster in its place. On Mac use **Save…** and the system share sheet. On mobile offer **Save to Photos** and **Save to Files**, asking for system access only when required.
- **[Previews](index.html?scene=previews).** Use **GIF** for the media label in Chats and quotes. Keep thumbnails still. Under **Name and message** show **GIF** for an uncaptioned GIF. **Name only** uses the permitted sender name and **New message**. **No preview** uses **MagHop** and **New message**. Never display GIF, its filename or a thumbnail if preview rules hide the content. Respect App Lock, block, request and signature checks before revealing or animating anything.

## Draft and delivery

1. **[Before sending](index.html?scene=draft).** Choose an animated picture from Photo library or Files, or paste it. On Mac, the attachment button opens the file picker directly. Support paste in the editor. There is no GIF search, external catalog or outgoing search query. Keep the original animation and file type. A one-frame image follows the ordinary photo treatment.
2. Keep the photo-style thumbnail still with **GIF**, measured size and Remove. Retain the caption. Send stays beside the last line even across manual line breaks. Only the length ring or the exact removal instruction needs its own row. Never present quality, trimming or video conversion for a GIF. Remove affects only the selected attachment.
3. **[Privacy](index.html?scene=private).** Apply the [photo rule](../Video-0.3.0.md#photos-and-videos) to Photos, media pasted into the editor and an image attached on Mac. With Remove metadata off, keep the original bytes. With it on, remove date, location and camera details from the outgoing copy while preserving animation frames, duration, timing, transparency and disposal. Leave the source untouched. Mobile **Files** follows the existing original-file exception. Show **Added from Files. This GIF keeps its original metadata.** Preserve the named attachment and recognize the animation on receipt.
4. **[Removal failure](index.html?scene=failed).** If the app cannot remove the requested details safely, preserve the draft and disable Send. Offer removal or replacement. Never silently send the untouched original. Recalculate the measured total after processing.
5. **[Message too large](index.html?scene=limit).** Use the [existing size rules](../Video-0.3.0.md). Compare the full encoded message, including text, attachments and overhead, with **25,000,000 bytes**. At the limit, allow an otherwise eligible send. Above it, disable Send, keep the entire draft and show **Message too large** with **Remove a file to stay within 25 MB.** If the final size only becomes known after Send, offer **Edit draft**. Direct delivery cannot bypass this limit.
6. **[Send directly?](index.html?scene=relay).** At or below 25 MB but over the selected relay’s announced limit, show the measured total and that limit. The example uses 284 KB and 256 KB. Offer **Send directly** and **Keep editing**. If the limit becomes known later, offer **Send directly** and **Edit draft** on the message. Keep direct-only consent on subsequent attempts. Above 1,000,000 bytes, retain the existing compatibility warning for receivers limited to 1 MB. Combine warnings in one decision.
7. **[Delivered](index.html?scene=delivered).** Use the existing message transfer progress and receipts, including the relay distinction. Preserve the GIF, optional caption and receipt as one message. An incomplete download or inaccessible file cannot play.

## Accessibility and layout

VoiceOver reads **Animated picture**, then the caption once. Offer Play, Pause, Replay and Open full screen as appropriate. Restore focus to the originating control when dismissing a sheet or viewer. Announce playback changes on request only. Avoid announcements for individual frames or automatic repeats. Keep a distinct accessible **Remove GIF** action. Use Space to play or pause and Escape to leave the viewer on a keyboard.

At [large text sizes](index.html?scene=large) wrap captions and receipts outside the artwork. Keep control targets at least 44 pt on touch devices. The iPad and Mac keep the conversation beside Chats. The Duo cover reserves its 84 pt system column. In Book, keep the picture and controls inside one pane. In Seated, only the visible copy plays. Never run two players for one message during a layout change.

The prototype uses local sample data. **AirMail** is original artwork for this reference. The [animation](airmail.gif) contains 32 frames at 60 ms each, 600 × 396 pixels, 283,769 bytes. The browser plays a [strip of the same decoded frames](frames.png) to demonstrate exact loop counts, interruption and stopped states. The app should use the received GIF directly. File selection, paste, transfer, notification examples and sharing are simulations. The sample GIF can be downloaded locally.

## Boards

Open any scene below for the interactive version. The PNGs freeze the motion in progress or on the first frame at rest.

### iPhone

| Screen | Pop Light | Pop Dark | Glass Light | Glass Dark |
| --- | --- | --- | --- | --- |
| [In chat](index.html?device=iphone&scene=chat) | [Light](boards/pop-light/iphone-chat.png) | [Dark](boards/pop-dark/iphone-chat.png) | [Light](boards/glass-light/iphone-chat.png) | [Dark](boards/glass-dark/iphone-chat.png) |
| [Before sending](index.html?device=iphone&scene=draft) | [Light](boards/pop-light/iphone-draft.png) | [Dark](boards/pop-dark/iphone-draft.png) | [Light](boards/glass-light/iphone-draft.png) | [Dark](boards/glass-dark/iphone-draft.png) |
| [Delivered](index.html?device=iphone&scene=delivered) | [Light](boards/pop-light/iphone-delivered.png) | [Dark](boards/pop-dark/iphone-delivered.png) | [Light](boards/glass-light/iphone-delivered.png) | [Dark](boards/glass-dark/iphone-delivered.png) |
| [At rest](index.html?device=iphone&scene=manual) | [Light](boards/pop-light/iphone-manual.png) | [Dark](boards/pop-dark/iphone-manual.png) | [Light](boards/glass-light/iphone-manual.png) | [Dark](boards/glass-dark/iphone-manual.png) |
| [Full screen](index.html?device=iphone&scene=viewer) | [Light](boards/pop-light/iphone-viewer.png) | [Dark](boards/pop-dark/iphone-viewer.png) | [Light](boards/glass-light/iphone-viewer.png) | [Dark](boards/glass-dark/iphone-viewer.png) |
| [Over the relay limit](index.html?device=iphone&scene=relay) | [Light](boards/pop-light/iphone-relay.png) | [Dark](boards/pop-dark/iphone-relay.png) | [Light](boards/glass-light/iphone-relay.png) | [Dark](boards/glass-dark/iphone-relay.png) |
| [Over 25 MB](index.html?device=iphone&scene=limit) | [Light](boards/pop-light/iphone-limit.png) | [Dark](boards/pop-dark/iphone-limit.png) | [Light](boards/glass-light/iphone-limit.png) | [Dark](boards/glass-dark/iphone-limit.png) |
| [Previews](index.html?device=iphone&scene=previews) | [Light](boards/pop-light/iphone-previews.png) | [Dark](boards/pop-dark/iphone-previews.png) | [Light](boards/glass-light/iphone-previews.png) | [Dark](boards/glass-dark/iphone-previews.png) |

### iPad

| Screen | Pop Light | Pop Dark | Glass Light | Glass Dark |
| --- | --- | --- | --- | --- |
| [In chat](index.html?device=ipad&scene=chat) | [Light](boards/pop-light/ipad-chat.png) | [Dark](boards/pop-dark/ipad-chat.png) | [Light](boards/glass-light/ipad-chat.png) | [Dark](boards/glass-dark/ipad-chat.png) |
| [Before sending](index.html?device=ipad&scene=draft) | [Light](boards/pop-light/ipad-draft.png) | [Dark](boards/pop-dark/ipad-draft.png) | [Light](boards/glass-light/ipad-draft.png) | [Dark](boards/glass-dark/ipad-draft.png) |
| [Delivered](index.html?device=ipad&scene=delivered) | [Light](boards/pop-light/ipad-delivered.png) | [Dark](boards/pop-dark/ipad-delivered.png) | [Light](boards/glass-light/ipad-delivered.png) | [Dark](boards/glass-dark/ipad-delivered.png) |
| [At rest](index.html?device=ipad&scene=manual) | [Light](boards/pop-light/ipad-manual.png) | [Dark](boards/pop-dark/ipad-manual.png) | [Light](boards/glass-light/ipad-manual.png) | [Dark](boards/glass-dark/ipad-manual.png) |
| [Full screen](index.html?device=ipad&scene=viewer) | [Light](boards/pop-light/ipad-viewer.png) | [Dark](boards/pop-dark/ipad-viewer.png) | [Light](boards/glass-light/ipad-viewer.png) | [Dark](boards/glass-dark/ipad-viewer.png) |
| [Over the relay limit](index.html?device=ipad&scene=relay) | [Light](boards/pop-light/ipad-relay.png) | [Dark](boards/pop-dark/ipad-relay.png) | [Light](boards/glass-light/ipad-relay.png) | [Dark](boards/glass-dark/ipad-relay.png) |
| [Over 25 MB](index.html?device=ipad&scene=limit) | [Light](boards/pop-light/ipad-limit.png) | [Dark](boards/pop-dark/ipad-limit.png) | [Light](boards/glass-light/ipad-limit.png) | [Dark](boards/glass-dark/ipad-limit.png) |
| [Previews](index.html?device=ipad&scene=previews) | [Light](boards/pop-light/ipad-previews.png) | [Dark](boards/pop-dark/ipad-previews.png) | [Light](boards/glass-light/ipad-previews.png) | [Dark](boards/glass-dark/ipad-previews.png) |

### Mac

| Screen | Pop Light | Pop Dark | Glass Light | Glass Dark |
| --- | --- | --- | --- | --- |
| [In chat](index.html?device=mac&scene=chat) | [Light](boards/pop-light/mac-chat.png) | [Dark](boards/pop-dark/mac-chat.png) | [Light](boards/glass-light/mac-chat.png) | [Dark](boards/glass-dark/mac-chat.png) |
| [Before sending](index.html?device=mac&scene=draft) | [Light](boards/pop-light/mac-draft.png) | [Dark](boards/pop-dark/mac-draft.png) | [Light](boards/glass-light/mac-draft.png) | [Dark](boards/glass-dark/mac-draft.png) |
| [Delivered](index.html?device=mac&scene=delivered) | [Light](boards/pop-light/mac-delivered.png) | [Dark](boards/pop-dark/mac-delivered.png) | [Light](boards/glass-light/mac-delivered.png) | [Dark](boards/glass-dark/mac-delivered.png) |
| [At rest](index.html?device=mac&scene=manual) | [Light](boards/pop-light/mac-manual.png) | [Dark](boards/pop-dark/mac-manual.png) | [Light](boards/glass-light/mac-manual.png) | [Dark](boards/glass-dark/mac-manual.png) |
| [Full screen](index.html?device=mac&scene=viewer) | [Light](boards/pop-light/mac-viewer.png) | [Dark](boards/pop-dark/mac-viewer.png) | [Light](boards/glass-light/mac-viewer.png) | [Dark](boards/glass-dark/mac-viewer.png) |
| [Over the relay limit](index.html?device=mac&scene=relay) | [Light](boards/pop-light/mac-relay.png) | [Dark](boards/pop-dark/mac-relay.png) | [Light](boards/glass-light/mac-relay.png) | [Dark](boards/glass-dark/mac-relay.png) |
| [Over 25 MB](index.html?device=mac&scene=limit) | [Light](boards/pop-light/mac-limit.png) | [Dark](boards/pop-dark/mac-limit.png) | [Light](boards/glass-light/mac-limit.png) | [Dark](boards/glass-dark/mac-limit.png) |
| [Previews](index.html?device=mac&scene=previews) | [Light](boards/pop-light/mac-previews.png) | [Dark](boards/pop-dark/mac-previews.png) | [Light](boards/glass-light/mac-previews.png) | [Dark](boards/glass-dark/mac-previews.png) |

### iPhone Duo

| Screen | Pop Light | Pop Dark | Glass Light | Glass Dark |
| --- | --- | --- | --- | --- |
| [In chat](index.html?device=duo&scene=chat) | [Light](boards/pop-light/duo-chat.png) | [Dark](boards/pop-dark/duo-chat.png) | [Light](boards/glass-light/duo-chat.png) | [Dark](boards/glass-dark/duo-chat.png) |
| [Before sending](index.html?device=duo&scene=draft) | [Light](boards/pop-light/duo-draft.png) | [Dark](boards/pop-dark/duo-draft.png) | [Light](boards/glass-light/duo-draft.png) | [Dark](boards/glass-dark/duo-draft.png) |
| [Delivered](index.html?device=duo&scene=delivered) | [Light](boards/pop-light/duo-delivered.png) | [Dark](boards/pop-dark/duo-delivered.png) | [Light](boards/glass-light/duo-delivered.png) | [Dark](boards/glass-dark/duo-delivered.png) |
| [At rest](index.html?device=duo&scene=manual) | [Light](boards/pop-light/duo-manual.png) | [Dark](boards/pop-dark/duo-manual.png) | [Light](boards/glass-light/duo-manual.png) | [Dark](boards/glass-dark/duo-manual.png) |
| [Full screen](index.html?device=duo&scene=viewer) | [Light](boards/pop-light/duo-viewer.png) | [Dark](boards/pop-dark/duo-viewer.png) | [Light](boards/glass-light/duo-viewer.png) | [Dark](boards/glass-dark/duo-viewer.png) |
| [Over the relay limit](index.html?device=duo&scene=relay) | [Light](boards/pop-light/duo-relay.png) | [Dark](boards/pop-dark/duo-relay.png) | [Light](boards/glass-light/duo-relay.png) | [Dark](boards/glass-dark/duo-relay.png) |
| [Over 25 MB](index.html?device=duo&scene=limit) | [Light](boards/pop-light/duo-limit.png) | [Dark](boards/pop-dark/duo-limit.png) | [Light](boards/glass-light/duo-limit.png) | [Dark](boards/glass-dark/duo-limit.png) |
| [Previews](index.html?device=duo&scene=previews) | [Light](boards/pop-light/duo-previews.png) | [Dark](boards/pop-dark/duo-previews.png) | [Light](boards/glass-light/duo-previews.png) | [Dark](boards/glass-dark/duo-previews.png) |
