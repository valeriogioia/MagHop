# Chat videos · MagHop 0.3.0

[Choose and prepare](MagHop-iOS.html?screen=mvp-viAttach#library) · [Watch](MagHop-iOS.html?screen=mvp-viChat#library) · [Shared in chat](MagHop-iOS.html?screen=mvp-viMedia#library) · [iPad](MagHop-iPadOS.html?screen=video-keyboard) · [Mac](MagHop-macOS.html?screen=video-player) · [Duo](MagHop-iPhone-Duo.html?screen=video-seated)

## One attachment flow

Use the existing attachment menu, preview tray, photo frame, transfer row, receipts, Message info and **Shared in chat**. The gallery contains local examples for Pop and Glass, Light and Dark. The browser simulates playback with a still frame and a working timeline. Preparation, transfers, permissions and exports are demonstrations. The native app plays the actual movie with sound after Play.

| Extend | New behavior |
| --- | --- |
| [Attach](MagHop-iOS.html?screen=mvp-viAttach#library) | **Photo library** and **Camera** accept photos and videos. **Files** accepts movies as well. Keep the four existing actions. Request camera and microphone access only for capture when needed. After recording offer **Retake** and **Use video**. Cancel returns to the intact draft. |
| [Preview tray](MagHop-iOS.html?screen=mvp-viMixed#library) | One video plus optional text and named files. Include a poster, duration, final size, **Shorten** and **Remove video**. Show the total separately. With an existing photo, voice note or video, ask **Replace photo?**, **Replace voice note?** or **Replace video?** before replacing it. **Cancel** retains the original. **Replace** retains the caption and files. Send another inline photo separately. |
| [Quality](MagHop-iOS.html?screen=mvp-viDraft#library) | Reuse **Small** by default, **Medium** for more detail and **Original** for the selected source quality. The 18-second sample uses 3.8 MB, 9.6 MB and 28.4 MB respectively. Measure each result. These sizes are examples. |
| [Shorten video](MagHop-iOS.html?screen=mvp-viTrim#library) | Use the system trim interaction on a private working copy. Offer accessible start and end handles and the selected duration. **Done** prepares the selected range. **Cancel** restores the last accepted range. The source remains untouched. |
| [Preparing video](MagHop-iOS.html?screen=mvp-viPreparing#library) | Start preparation after selection or an edit. Show progress when known and keep the caption editable. Disable Send until the result is ready. Cancel or supersede stale work. Apply a completion only to its own draft and revision. |
| [Recovery](MagHop-iOS.html?screen=mvp-viFailed#library) | **Preparation cancelled.** → **Prepare video**. **Couldn’t prepare video. Your draft is safe.** → **Try again** for a transient failure. For a repeatable conversion failure offer **Use Original** only if it can succeed within the size limit and respect Remove metadata. Keep the selected range and quality. Shortening, changing quality or removing the video stays available. |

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

**Before Send.** Work on the outgoing copy. [When enabled](MagHop-iOS.html?screen=mvp-viPrivacyOn#library), strip date, location and camera details at every quality, including **Original**, and after trimming. When off, preserve existing metadata through edits. Never invent missing fields or replace capture dates with export dates. Keep captions and their timing for the selected interval. Leave the source, received files and already exported copies untouched. If the setting changes, invalidate prepared media and update the draft note. Check the choice again before sending and recalculate the final size after preparation.

**Failure.** Insert the selected filename in the error. Keep the existing photo variant ending in “choose another photo.” Announce the error once, disable Send, keep the caption and other items and offer **Remove video** or replacement. Never silently send the unprocessed copy. **Use Original** cannot bypass removal.

## One size decision per message

Package the prepared movie once as a standard named file in `FIELD_FILE_ATTACHMENTS`. Other clients can save it normally. Do not send a poster, a separate chat event or a proprietary playback payload. Include the body, every attachment and the complete encoded envelope in the byte comparison. Recompute on each edit and before sending or depositing. Keep the existing independent composer text limit. Round only for display.

| Evidence | Decision |
| --- | --- |
| Preparation incomplete | Keep the prior result out of Send. The item may show duration without a final size. |
| [Above 25,000,000 bytes](MagHop-iOS.html?screen=mvp-viLimit#library) | **Message too large**. Disable Send and preserve all edits. Offer **Small** if it could help. At Small show **Shorten the video or remove a file to stay within 25 MB.** A direct route cannot bypass this limit. |
| At most 25 MB, above the selected relay’s announced limit | [Send directly?](MagHop-iOS.html?screen=mvp-viDirect#library) uses the current total and actual relay limit. **Send directly** waits for a direct link within the retry window. **Keep editing** preserves the draft. Never split the message to bypass a relay limit. |
| Above 1,000,000 bytes and within the route limit | Show **MagHop 0.1.0 accepts messages up to 1 MB. This message may not arrive.** The receiver’s limit may be unknown. This is a compatibility warning. Keep an eligible relay available. Combine warnings into a single decision when direct delivery is required. |
| At or below all applicable limits | Send through the usual delivery flow. The [stored example](MagHop-iOS.html?screen=mvp-viStored#library) uses a relay advertising 5 MB. The 256 KB relay in the direct example cannot accept the same video. |

**Transfer.** Start the 24-hour window on Send. Keep the local poster visible. Use **Waiting for link**, **Sending 1.4 MB of 3.8 MB**, **Transfer interrupted** and **Stop sending**. Keep the last conversation preview in Chats while editing. Count newly confirmed bytes across segments only once. Resume at the confirmed offset when possible. Otherwise restart the progress indicator. Do not predict a completion time. An interrupted attempt stays pending. Retry automatically while open. Offer **Try again** only after stop or expiry. Stopping shows **Not delivered: Sending stopped.** Retry after a stop or expiry starts a fresh window. Keep **Stored for delivery** and **Delivered** distinct.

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

The [eight iPhone sheets](README.md#chat-videos--030) include the state-specific wording. Replace example values with the actual duration, name and size. Give the primary item a concise summary and expose related actions individually. Keep the text and visual state consistent.

| State | Spoken example |
| --- | --- |
| Pick or review | “Video, 18 seconds.” “Preview video, Lake trail.mov, 18 seconds, 3.8 MB.” “Small, selected.” “Remove video.” |
| Trim | “Start, 2 seconds, adjustable.” “End, 14 seconds, adjustable.” “12 seconds selected.” |
| Prepare | “Preparing video, 42 percent.” “Cancel preparation.” “Video ready. 3.8 MB total.” |
| Cancel or fail | “Preparation cancelled. Draft kept.” “Couldn’t prepare video. Your draft is safe.” |
| Limits | “Message too large. 26.6 MB total. Shorten the video or remove a file to stay within 25 MB.” “Over the 256 KB relay limit. Send directly?” |
| Send | “Waiting for link.” “Sending video, 1.4 of 3.8 MB.” “Transfer interrupted.” “Sending stopped.” “Stored for delivery.” “Delivered.” |
| Receive | “Downloading attachment, 1.4 of 3.8 MB.” “Download interrupted.” “Checking attachment.” Future integrity failure only, “Couldn’t verify attachment.” |
| Ready and playing | “Play video with sound, 18 seconds.” “Pause.” “Video position, 7 of 18 seconds, adjustable.” “Captions, on.” |
| Unsupported or missing | “Lake trail.mov, 3.8 MB. Can’t play this format. Save to Files.” “Video no longer on this device.” |
| Library and storage | “Video, 18 seconds. The bridge is open again. Maya Chen.” “Save video.” “Remove video from this device?” “Video removed from this device.” |

Group semantic updates. Announce start, quarter milestones on long transfers, an interruption and the final result once. Avoid speaking every part or every playback second. Expose exact progress on focus. On iPhone and iPad provide 44 × 44 pt hit areas, stack quality choices with [large text](MagHop-iOS.html?screen=mvp-viLarge#library) and let the tray scroll independently of Send. Keep controls legible over bright and dark frames with an opaque or backed control strip. Reduce Motion removes zoom and decorative animation while retaining actual progress and user-started playback.
