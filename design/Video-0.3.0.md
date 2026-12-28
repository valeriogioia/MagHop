# Chat videos · MagHop

**First update after 1.0.0 · 28 December.** This handoff changes sending on iPhone, iPad, Mac and iPhone Duo, in Pop and Glass, light and dark. Keep 1.0.0 unchanged. This document retains its original filename for existing links. The [new send flow](#send-without-waiting) supersedes the earlier draft preparation instructions.

[Choose and prepare](MagHop-iOS.html?screen=mvp-viAttach#library) · [Watch](MagHop-iOS.html?screen=mvp-viChat#library) · [Shared in chat](MagHop-iOS.html?screen=mvp-viMedia#library) · [iPad](MagHop-iPadOS.html?screen=video-keyboard) · [Mac](MagHop-macOS.html?screen=video-player) · [Duo](MagHop-iPhone-Duo.html?screen=video-seated)

## One attachment flow

Use the existing attachment menu, preview tray, photo frame, transfer row, receipts, Message info and **Shared in chat**. The gallery contains local examples for Pop and Glass, Light and Dark. The browser simulates playback with a still frame and a working timeline. Preparation, transfers, permissions and exports are demonstrations. The native app plays the actual movie with sound after Play.

| Extend | New behavior |
| --- | --- |
| [Attach](MagHop-iOS.html?screen=mvp-viAttach#library) | **Photo library** and **Camera** accept photos and videos. **Files** accepts movies as well. Keep the four existing actions. Request camera and microphone access only for capture when needed. After recording offer **Retake** and **Use video**. Cancel returns to the intact draft. |
| [Preview tray](MagHop-iOS.html?screen=mvp-viMixed#library) | One video plus optional text and named files. Show the poster, duration, **Shorten** and **Remove video**. Add the prepared size and message total only when known. With an existing photo, voice note or video, ask **Replace photo?**, **Replace voice note?** or **Replace video?** before replacing it. **Cancel** retains the original. **Replace** retains the caption and files. Send another inline photo separately. |
| [Quality](MagHop-iOS.html?screen=mvp-viDraft#library) | Reuse **Small** by default, **Medium** for more detail and **Original** for the selected source quality. The 18-second sample uses 3.8 MB, 9.6 MB and 28.4 MB respectively. Measure each result. These sizes are examples. |
| [Shorten video](MagHop-iOS.html?screen=mvp-viTrim#library) | Use the system trim interaction on a private working copy. Offer accessible start and end handles and the selected duration. **Done** prepares the selected range. **Cancel** restores the last accepted range. The source remains untouched. |
| [Preparing video](MagHop-iOS.html?screen=mvp-viPreparing#library) | Start work on selection or edit, silently. In the [draft](MagHop-iOS.html?screen=mvp-viPending#library) keep **Send** available. If still working after Send, show an outline clock and **Preparing video…** on the outgoing receipt. No preparation meter, spinner, percentage or inline Cancel. If already ready, skip this receipt. |
| [Recovery](MagHop-iOS.html?screen=mvp-viFailed#library) | Before Send show **Couldn’t prepare video. Your draft is safe.** below the item with **Try again**. For a repeatable conversion failure offer **Use Original** only if it can meet the size and privacy rules. Keep the range, quality, caption and other files. Leave shortening, quality changes, removal and replacement available. After Send keep the [failure on the message](MagHop-iOS.html?screen=mvp-viPrepareFailed#library). |

## Send without waiting

[Silent draft](MagHop-iOS.html?screen=mvp-viPending#library) → [Preparing video…](MagHop-iOS.html?screen=mvp-viPreparing#library) → [Next message](MagHop-iOS.html?screen=mvp-viLater#library) · [iPad](MagHop-iPadOS.html?screen=video-preparing) · [Mac](MagHop-macOS.html?screen=video-preparing) · [Duo](MagHop-iPhone-Duo.html?screen=video-open-preparing)

1. **Select or edit.** Start or replace the local job without changing focus. Show duration only until output bytes are known. Keep the quality control, privacy note and caption. Hide the previous size, total and size-dependent warnings as soon as the edit invalidates them. Never show a preparation label, progress control or preparation announcement in the draft. Removing or replacing an item stops its work. A late result belongs only to its own revision.
2. **Send once.** If the result is already available, apply the known-size rules below and skip the preparation state entirely. Otherwise accept Send immediately. Persist a local outgoing message with the tap time, order, original, edit range, selected quality, caption, files, reply and privacy choice. Clear the composer once the handoff succeeds. Reuse matching work already in progress. Never transmit the source while the prepared copy is pending.
3. **Keep the conversation usable.** Show the poster, duration and caption in one outgoing bubble. Put a small outline clock (SF Symbol `clock`) and **Preparing video…** beside the time in the usual receipt style. Use secondary text with sufficient contrast on both themes. Do not mark the item sent or delivered yet. A later text can leave immediately. Keep both in tap order even if the second message finishes first. Update the original bubble in place without moving the reader, changing its time or consuming a newer draft.
4. **Finish automatically.** Verify privacy and final encoded size. If eligible, continue immediately with the existing receipts such as **Queued**, **Trying to reach Maya…** and **Sending 1.4 MB of 3.8 MB**. Show only states that actually occur. Byte progress describes a real network transfer. Keep [offline delivery preparation](Transfers-and-files-0.3.0.md) distinct.
5. **Stop or resume.** Use the existing message menu and VoiceOver **Stop sending** action, without another confirmation. No inline stop control. Stop cancels work and prevents a late completion from sending. Show **Not delivered: Sending stopped.** in the neutral style. Keep retry and deletion available under the [usual rules](README.md#message-context-menu). On reopening, restart unfinished preparation from the saved source only if still pending. Keep the original deadline, never duplicate the bubble or send twice, and never silently approve a pending route choice.
6. **Photos.** Apply the same silent preparation and immediate Send rule to photos. Show the preview with no temporary label or unknown size. If still working after Send, use the same receipt with **Preparing photo…**. Apply the same privacy, retry and route checks. Keep the existing photo-specific error copy.

**Try the prototype.** Start in the [iPhone draft](MagHop-iOS.html?screen=mvp-viPending#library), [iPad draft](MagHop-iPadOS.html?screen=video-pending), [Mac draft](MagHop-macOS.html?screen=video-pending) or [Duo draft](MagHop-iPhone-Duo.html?screen=video-draft). Send **Small** immediately and type another message. Select **Medium** and send before the size appears to see a late route decision with the example 5 MB relay. The standalone relay example uses 256 KB. Gallery examples hold individual states for inspection. The iPhone reference also has simulation controls outside the phone. These controls are for review only.

### If the result arrives after Send

Show **Not sent** with the reason and the relevant action immediately below the same bubble for local failures. Keep the poster, caption and tap time. Do not interrupt a newer conversation with an alert. Treat the first three cases as local failures before transmission. The relay decision is a pending choice, with no error or delivery mark.

| Outcome | What the person sees | What happens next |
| --- | --- | --- |
| [Over 25 MB](MagHop-iOS.html?screen=mvp-viTooLarge#library) | **Video too large. Shorten it or choose Small.** · **Edit draft** | One action restores the video, caption and other items with the original settings. If already at Small, offer shortening or removal only. Do not retry unchanged bytes. |
| [Preparation failed](MagHop-iOS.html?screen=mvp-viPrepareFailed#library) | **Couldn’t prepare video.** · **Try again** | Retry the same local job with the same caption and current protections. Reuse the same bubble. No manual resubmission once it succeeds. |
| [Remove metadata failed](MagHop-iOS.html?screen=mvp-viDetailsFailed#library) | **The details could not be removed from “Lake.mp4”. Remove it or choose another video.** · **Edit draft** | Keep the message unsent. Reopen the protected draft for removal or replacement. Never send the untouched file as a fallback. |
| [Over the selected relay limit](MagHop-iOS.html?screen=mvp-viRelayDecision#library) | **Send directly?** · Show the measured total and the live relay limit, for example 3.8 MB and 256 KB. Offer **Send directly** and **Edit draft**. | Wait on the message for explicit consent. Direct delivery may have to wait for a link. Persist direct-only intent for retries. Do not attempt that relay, silently switch routes or send another copy. **Stop sending** remains available. |

**Edit draft.** End the pending attempt before handing its contents back. Keep the failed item in place until the draft is restored. Only a new explicit Send starts delivery after an edit. Never create two live attempts or restore the same draft twice. If a newer draft occupies the composer, leave both intact and say **Send or clear your current draft first.** Do not discard either if restoration fails. A local failure is distinct from a network retry. Rechecking the same media after a stop or expiry requires an explicit retry.

**Resume.** Save the source privately before it can disappear from a picker or temporary URL. Restart with the saved edits and privacy protection. If the source is missing, keep the caption and provide recovery instead of an endless clock. Do not restart stopped, expired or failed work. The original 24 hours start at Send, including preparation and time away from the app. Delivery still requires all checks and, when needed, the user’s direct-only decision.

## Photos and videos

[Settings → Privacy](MagHop-iOS.html?screen=mvp-viPrivacyOff#library) has one **Remove metadata** switch under **Photos and videos**. Default to off for a new install. Keep the existing photo preference on upgrade. The same choice now applies to both media types. VoiceOver reads the label, value and platform-specific note together.

| Surface | English copy |
| --- | --- |
| Setting, all platforms | Removes the date, location and camera details from photos and videos you send. When off, recipients can see these details. |
| Append on iPhone, Duo and iPad | Photos and videos added from Files keep their original details. |
| [Draft, off](MagHop-iOS.html?screen=mvp-viDraft#library) | This video keeps its metadata, including date and location. |
| [Draft, on](MagHop-iOS.html?screen=mvp-viPrivateDraft#library) | Date, location and camera details will be removed. |
| [Shorten, off](MagHop-iOS.html?screen=mvp-viTrim#library) | The trimmed copy keeps its metadata. Your original stays unchanged. |
| [Shorten, on](MagHop-iOS.html?screen=mvp-viPrivateTrim#library) | The trimmed copy won’t include the date, location or camera details. Your original stays unchanged. |
| [Files, either setting](MagHop-iOS.html?screen=mvp-viFileDraft#library) | Added from Files. This video keeps its original metadata. |
| [Removal failed](MagHop-iOS.html?screen=mvp-viMetadataFailed#library) | The details could not be removed from “Lake.mp4”. Remove it or choose another video. |

**Which items change.** On iPhone, Duo and iPad apply the switch to Photo library and Camera. Files sends the selected bytes unchanged, including photos and videos. Show the Files note instead of the usual draft note. Omit quality and Shorten controls for those items. If the file is too large, offer removal or another selection. On Mac apply the switch to every supported photo and video from Attach File…, drop or paste.

**Outgoing copy.** [When enabled](MagHop-iOS.html?screen=mvp-viPrivacyOn#library), strip date, location and camera details at every quality, including **Original**, and after trimming. When off, preserve existing metadata through edits. Never invent missing fields or replace capture dates with export dates. Keep captions and their timing for the selected interval. Leave the source, received files and already exported copies untouched. If the setting changes, invalidate prepared drafts and update the draft note. Validate the choice again before transmission and recalculate the final size. A later change must never weaken protection already requested for a pending item.

**Failure.** Insert the selected filename in the error. Keep the photo variant ending in “choose another photo.” If known before Send, show the error under the item, announce once, disable Send, keep the caption and other items, and offer removal or replacement. After Send attach the same error to the outgoing bubble with **Edit draft**. **Use Original** cannot bypass removal.

## One size decision per message

Package the prepared movie once as a standard named file in `FIELD_FILE_ATTACHMENTS`. Other clients can save it normally. Do not send a poster, a separate chat event or a proprietary playback payload. Include the body, every attachment and the complete encoded envelope in the byte comparison. Recompute on each edit and before sending or depositing. Keep the existing independent composer text limit. Round only for display.

| Evidence | Decision |
| --- | --- |
| Preparation incomplete | Show only the current duration for the video and omit the unknown total. Keep Send available. A tap creates a pending local bubble. Final eligibility is checked before any transmission. Discard stale sizes. |
| [Above 25,000,000 bytes](MagHop-iOS.html?screen=mvp-viLimit#library) | If known before Send, show **Message too large**, disable Send and preserve all edits. Offer **Small** when it could help. At Small show **Shorten the video or remove a file to stay within 25 MB.** If discovered later, offer **Edit draft** on the message. Direct delivery cannot bypass this limit. |
| At most 25 MB, above the selected relay’s announced limit | If known on Send, keep the [existing decision](MagHop-iOS.html?screen=mvp-viDirect#library) with **Send directly** and **Keep editing**. If discovered later, ask [on the message](MagHop-iOS.html?screen=mvp-viRelayDecision#library). Use the actual encoded size and relay limit. Never split the message to bypass a relay limit. |
| Above 1,000,000 bytes and within the route limit | Show **MagHop 0.1.0 accepts messages up to 1 MB. This message may not arrive.** The receiver’s limit may be unknown. This is a compatibility warning. Keep an eligible relay available. Combine warnings into a single decision when direct delivery is required. |
| At or below all applicable limits | Send through the usual delivery flow. The [stored example](MagHop-iOS.html?screen=mvp-viStored#library) uses a relay advertising 5 MB. The 256 KB relay in the direct example cannot accept the same video. |

**Transfer.** Start the 24-hour window on Send. Keep the local poster visible. Use **Waiting for link**, **Sending 1.4 MB of 3.8 MB**, **Transfer interrupted** and **Stop sending**. Keep the last conversation preview in Chats while editing. Count newly confirmed bytes across segments only once. Resume at the confirmed offset when possible. Otherwise restart the progress indicator. Do not predict a completion time. An interrupted attempt stays pending. Retry automatically while open. For a network interruption, offer **Try again** only after stop or expiry. A local preparation failure allows immediate retry. Stopping shows **Not delivered: Sending stopped.** Retry after a stop or expiry starts a fresh window. Keep **Stored for delivery** and **Delivered** distinct.

## Receive and watch

1. While receiving, show a generic [attachment](MagHop-iOS.html?screen=mvp-viReceive#library) with byte progress. Before verification, keep the filename, poster, duration, shape, caption and media type out of the conversation, notification, search, shared collection and accessibility labels. Show **Download interrupted** with confirmed progress. Wait for automatic recovery or a new transfer. Do not add a retry button.
2. On completion show **Checking attachment…**. A notification can appear immediately using **Attachment** within the user’s preview policy. Keep message text hidden until the first verification succeeds. Existing signature and block rules still apply. **Couldn’t verify attachment** is a proposed state for a future explicit integrity failure. Discard unsafe bytes and allow a fresh download only if available. Never play, save or share a failed check.
3. After successful verification, determine the actual type and generate the poster on this device. A checked file with an unsupported codec has a [file row](MagHop-iOS.html?screen=mvp-viUnsupported#library) with **Can’t play this format**, **Save to Files** or **Save…**, and **Share**. Never suggest the file is lost.
4. Fit the full oriented frame inside the existing [photo rules](README.md#attachments) for landscape, portrait, square and extreme aspect ratios. Keep the in-chat poster, duration, Play, caption, quoted message, reaction and receipt distinct. Use a dark backing behind white controls. A cropped tile is appropriate in the gallery. The viewer shows the complete frame.
5. Play starts inline with sound and pauses any other video or voice note. Starting another recording or player pauses this one. Keep one playback position when expanding. Opening a poster in a viewer or revisiting a screen always starts paused unless continuing a user-started session. Pause when the bubble leaves view, on interruption, or on entering the background. Returning to the app never resumes playback automatically.
6. Include **Play**, **Pause**, adjustable **Video position**, **Mute** or **Unmute**, **Captions** for embedded tracks, **Save**, **Share** and **Close player**. Keep the selected track, mute state and position when changing surfaces. Use the existing system volume. Never generate captions or fetch them over the network.

## Find, save and remove

- **Media** replaces Photos inside [Shared in chat](MagHop-iOS.html?screen=mvp-shPhotos#library). Choose **All**, **Photos** or **Videos**. Keep the month sections and the conversation’s arrival order. Only verified clips get a duration badge. Search the local caption, filename, date, sender and duration. An item opens paused. Closing returns to the current filter and scroll position. Exclude the same movie from Files to avoid duplicates.
- Use the caption when appropriate in Chats and quotes. Otherwise use **Video · 0:18**, or **Video** if verified with no duration. A quoted label cannot play media. Notifications follow the existing preview choice. With name only omit the summary. With no preview show **New message**. Never show a poster on the lock screen.
- [Message info](MagHop-iOS.html?screen=mvp-viInfo#library) lists the video name, duration if known, size, other attachments, recorded route and receipts. Keep originals within MagHop until explicit export. **Save to Photos** asks for add access only as needed. If denied offer **Save to Files** or **Open Settings**. **Share** exports the selected checked file, with its metadata.
- **Remove video from this device?** gives the space recovered and explains that the message, other attachments and exported copies will stay. **Cancel** keeps everything. **Remove** clears the local video, poster and playback cache. Keep the caption, quote and receipt. Show **Video removed from this device** after removal, or **Video no longer on this device** if the local copy was already missing. Suppress Play and export in both cases. Deleting the message remains a separate action.

## Platform details

| Platform | Interaction |
| --- | --- |
| [iPad](MagHop-iPadOS.html?screen=video-keyboard) | Keep the Chats column beside the thread when space allows. Keep the tray and Send above the keyboard. Use Return for a new line and ⌘ Return for Send. In a narrow window reuse the iPhone flow. |
| [Mac](MagHop-macOS.html?screen=video-attach) | **Attach File…**, drop and paste all lead to one draft. Open the player in a window. Space toggles playback, Left and Right move five seconds, and Escape closes the active sheet or player. Keep typing shortcuts in the text editor. **Save…** opens the standard save panel with the original name. |
| [Duo](MagHop-iPhone-Duo.html?screen=video-seated) | Use the compact conversation on the cover and keep Chats visible when open flat. When seated, use the upper display for the video and the lower display for playback, seek, sound, captions and export. Keep the fold band clear and preserve position when changing posture. |

## VoiceOver and larger text

The [iPhone sheets](README.md#chat-videos--030) include the state-specific wording. Replace example values with the actual duration, name and size. Give the primary item a concise summary and expose related actions individually. Keep the text and visual state consistent.

| State | Spoken example |
| --- | --- |
| Pick or review | “Video, 18 seconds.” “Preview video, Lake trail.mov, 18 seconds, 3.8 MB.” “Small, selected.” “Remove video.” |
| Trim | “Start, 2 seconds, adjustable.” “End, 14 seconds, adjustable.” “12 seconds selected.” |
| Silent draft | “Video, 18 seconds.” Read the size on focus once available. No announcement of preparation, progress or readiness. |
| Still preparing after Send | “Preparing video.” or “Preparing photo.” Announce once on entry, only if needed. No repeated announcement after a redraw, reopening or a change of posture. Expose **Stop sending** as a custom action. |
| Failure before Send | “Couldn’t prepare video. Your draft is safe.” Expose **Try again** or **Use Original** where allowed. |
| Failure after Send | “Couldn’t prepare video. Try again.” For size and metadata errors, read the specific reason and **Edit draft** once. Leave the newer composer focused. |
| Limits | “Message too large. 26.6 MB total. Shorten the video or remove a file to stay within 25 MB.” “Over the 256 KB relay limit. Send directly?” |
| Send | “Waiting for link.” “Sending video, 1.4 of 3.8 MB.” “Transfer interrupted.” “Sending stopped.” “Stored for delivery.” “Delivered.” |
| Receive | “Downloading attachment, 1.4 of 3.8 MB.” “Download interrupted.” “Checking attachment.” Future integrity failure only, “Couldn’t verify attachment.” |
| Ready and playing | “Play video with sound, 18 seconds.” “Pause.” “Video position, 7 of 18 seconds, adjustable.” “Captions, on.” |
| Unsupported or missing | “Lake trail.mov, 3.8 MB. Can’t play this format. Save to Files.” “Video no longer on this device.” |
| Library and storage | “Video, 18 seconds. The bridge is open again. Maya Chen.” “Save video.” “Remove video from this device?” “Video removed from this device.” |

On the outgoing relay decision, read “Send directly? 3.8 MB is over the 256 KB relay limit.” Expose both actions separately. Keep focus in the current task. For actual network transfers announce start, quarter milestones on long transfers, an interruption and the final result once. Avoid speaking every part or every playback second. Expose exact progress on focus. On iPhone and iPad provide 44 × 44 pt hit areas, stack quality choices with [large text](MagHop-iOS.html?screen=mvp-viLarge#library) and let the tray scroll independently of Send. Keep controls legible over bright and dark frames with an opaque or backed control strip. Reduce Motion removes zoom and decorative animation while retaining actual progress and user-started playback.
