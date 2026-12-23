# MagHop for iPhone Duo

[Interactive prototype](../MagHop-iPhone-Duo.html?screen=open&theme=pop&scheme=light) · [Boards](Boards.html) · [Design system](Boards.html#system) · [Shared iOS behavior](../README.md#ios)

## Duo decisions for 0.3.0

- **16 · Cover navigation.** Put **Back to Chats** in the [system column](../MagHop-iPhone-Duo.html?screen=chat). Use native navigation and preserve the edge gesture where available. Leave the avatar, name and status together as a single **Contact details** target in the 382 pt header. Restore the list’s position, filter and search. Upright and Seated retain their leading Back control.
- **18 · Message actions.** Open the [seated menu](../MagHop-iPhone-Duo.html?screen=seated-menu). Touch and hold a message in either pane, use a secondary click or press Shift+F10 with a message focused. Anchor the reaction strip, nonplaying preview and action list together inside the upper safe area, y 82–455.5 in this example. This also applies to the latest message below the fold. Use a presentation scoped to that pane if the system menu would cross the hinge. Keep the lower pane stationary and inactive, including an open keyboard. Preserve the message ID, draft, selection and scroll offsets. Dismiss on an outside tap or Escape and return focus to the source. **Reply** focuses the composer with the selected quote.
- **Growing text and access.** Keep actions at least 44 pt high. Shorten only the preview, let labels wrap and scroll the action list within the available upper height. Expose the same actions directly on the source message to VoiceOver. Skip lift motion with Reduce Motion. Use an opaque backdrop with Reduce Transparency. The prototype demonstrates the layout with sample reactions and system picker placeholders.
- **19 · Glass.** Omit the page glow. Keep the list and the thread flat. Paint each resting row with the same opaque fill as the underlying list, using Canvas in a single column and the list surface in split view. Swipe controls appear only as the row moves. Keep selection opaque. Retain the Glass material on controls, search and the system column.
- **20 · Delivery.** Use the iOS delivery states for every position. Reserve the clock and **Queued** for idle work. While actively attempting a direct link use `antenna.radiowaves.left.and.right` with **Trying to reach Maya…** or **Trying to reach the recipient…** when unnamed. Expose the original time and status once to VoiceOver. Switch to [Sending to relay](#sending-to-relay) only when that transfer starts.
- **21 · Download.** The [cover example](../MagHop-iPhone-Duo.html?screen=relay-download) shows the first message in progress. See [Inbox activity](#inbox-activity) for placement and accessibility.

## Seated typing · December 23 revision

**Keep the composer above the fold whenever the software keyboard occupies the lower half.** The [typing board](../MagHop-iPhone-Duo.html?screen=seated) replaces the earlier lower composer. At 130° in the iOS 27.3 simulator the upper safe area ends at y 455.5. The keyboard starts near y 506, leaving just 10.5 pt after the fold margins. Keep the latest message in the upper scroll view, followed by the composer. Let a growing draft scroll internally so the insertion point and Send stay visible.

[Close the keyboard](../MagHop-iPhone-Duo.html?screen=seated-chat) to move the newest message and the composer together below y 495.5. Leave the rest of the lower half in the conversation background. Keep previous messages in the upper scroll view. A long newest message can scroll above the composer. On focus, move that same message back into the thread and raise the composer. Use the actual keyboard frame, including predictive text, dictation and hardware keyboard changes.

Try **Seated → Chat**, tap the draft, type and use **Hide keyboard** or Escape. Send twice and change positions. The latest item always appears once. Switch Pop or Glass independently of Light or Dark. **Reset** returns to the local sample data. The perspective in the seated conversation belongs to the prototype only.

## Board index

Seventeen views in four appearances give 68 flat boards. Choose a position above the device, then use the screen switch below it. The [gallery](Boards.html) links to the original PNGs and the matching interactive view. Append `&board` to a prototype URL to render the window without the device frame, then capture `#duo-screen` at 3×.

| Interactive view | Logical size | Export at 3× | Pop Light | Pop Dark | Glass Light | Glass Dark |
| --- | --- | --- | --- | --- | --- | --- |
| [Cover · Chats](../MagHop-iPhone-Duo.html?screen=chats) | 466 × 678 pt | 1398 × 2034 px | [PNG](boards/pop-light/chats.png) | [PNG](boards/pop-dark/chats.png) | [PNG](boards/glass-light/chats.png) | [PNG](boards/glass-dark/chats.png) |
| [Cover · Chat](../MagHop-iPhone-Duo.html?screen=chat) | 466 × 678 pt | 1398 × 2034 px | [PNG](boards/pop-light/chat.png) | [PNG](boards/pop-dark/chat.png) | [PNG](boards/glass-light/chat.png) | [PNG](boards/glass-dark/chat.png) |
| [Cover · Receiving](../MagHop-iPhone-Duo.html?screen=relay-download) | 466 × 678 pt | 1398 × 2034 px | [PNG](boards/pop-light/relay-download.png) | [PNG](boards/pop-dark/relay-download.png) | [PNG](boards/glass-light/relay-download.png) | [PNG](boards/glass-dark/relay-download.png) |
| [Open · Split view](../MagHop-iPhone-Duo.html?screen=open) | 951 × 669 pt | 2853 × 2007 px | [PNG](boards/pop-light/open.png) | [PNG](boards/pop-dark/open.png) | [PNG](boards/glass-light/open.png) | [PNG](boards/glass-dark/open.png) |
| [Book · Split view](../MagHop-iPhone-Duo.html?screen=book) | 951 × 669 pt | 2853 × 2007 px | [PNG](boards/pop-light/book.png) | [PNG](boards/pop-dark/book.png) | [PNG](boards/glass-light/book.png) | [PNG](boards/glass-dark/book.png) |
| [Upright · Chats](../MagHop-iPhone-Duo.html?screen=upright) | 669 × 951 pt | 2007 × 2853 px | [PNG](boards/pop-light/upright.png) | [PNG](boards/pop-dark/upright.png) | [PNG](boards/glass-light/upright.png) | [PNG](boards/glass-dark/upright.png) |
| [Upright · Chat](../MagHop-iPhone-Duo.html?screen=upright-chat) | 669 × 951 pt | 2007 × 2853 px | [PNG](boards/pop-light/upright-chat.png) | [PNG](boards/pop-dark/upright-chat.png) | [PNG](boards/glass-light/upright-chat.png) | [PNG](boards/glass-dark/upright-chat.png) |
| [Seated · Chats](../MagHop-iPhone-Duo.html?screen=seated-chats) | 669 × 951 pt | 2007 × 2853 px | [PNG](boards/pop-light/seated-chats.png) | [PNG](boards/pop-dark/seated-chats.png) | [PNG](boards/glass-light/seated-chats.png) | [PNG](boards/glass-dark/seated-chats.png) |
| [Seated · Chat](../MagHop-iPhone-Duo.html?screen=seated-chat) | 669 × 951 pt | 2007 × 2853 px | [PNG](boards/pop-light/seated-chat.png) | [PNG](boards/pop-dark/seated-chat.png) | [PNG](boards/glass-light/seated-chat.png) | [PNG](boards/glass-dark/seated-chat.png) |
| [Seated · Menu](../MagHop-iPhone-Duo.html?screen=seated-menu) | 669 × 951 pt | 2007 × 2853 px | [PNG](boards/pop-light/seated-menu.png) | [PNG](boards/pop-dark/seated-menu.png) | [PNG](boards/glass-light/seated-menu.png) | [PNG](boards/glass-dark/seated-menu.png) |
| [Seated · Typing](../MagHop-iPhone-Duo.html?screen=seated) | 669 × 951 pt | 2007 × 2853 px | [PNG](boards/pop-light/seated.png) | [PNG](boards/pop-dark/seated.png) | [PNG](boards/glass-light/seated.png) | [PNG](boards/glass-dark/seated.png) |
| [Cover · Sending to relay](../MagHop-iPhone-Duo.html?screen=relay-sending) | 466 × 678 pt | 1398 × 2034 px | [PNG](boards/pop-light/relay-sending.png) | [PNG](boards/pop-dark/relay-sending.png) | [PNG](boards/glass-light/relay-sending.png) | [PNG](boards/glass-dark/relay-sending.png) |
| [Cover · Video](../MagHop-iPhone-Duo.html?screen=video-cover) | 466 × 678 pt | 1398 × 2034 px | [PNG](boards/pop-light/video-cover.png) | [PNG](boards/pop-dark/video-cover.png) | [PNG](boards/glass-light/video-cover.png) | [PNG](boards/glass-dark/video-cover.png) |
| [Open · Video](../MagHop-iPhone-Duo.html?screen=video-open) | 951 × 669 pt | 2853 × 2007 px | [PNG](boards/pop-light/video-open.png) | [PNG](boards/pop-dark/video-open.png) | [PNG](boards/glass-light/video-open.png) | [PNG](boards/glass-dark/video-open.png) |
| [Seated · Video](../MagHop-iPhone-Duo.html?screen=video-seated) | 669 × 951 pt | 2007 × 2853 px | [PNG](boards/pop-light/video-seated.png) | [PNG](boards/pop-dark/video-seated.png) | [PNG](boards/glass-light/video-seated.png) | [PNG](boards/glass-dark/video-seated.png) |
| [Open · Draft](../MagHop-iPhone-Duo.html?screen=video-draft) | 951 × 669 pt | 2853 × 2007 px | [PNG](boards/pop-light/video-draft.png) | [PNG](boards/pop-dark/video-draft.png) | [PNG](boards/glass-light/video-draft.png) | [PNG](boards/glass-dark/video-draft.png) |
| [Cover · Download](../MagHop-iPhone-Duo.html?screen=video-download) | 466 × 678 pt | 1398 × 2034 px | [PNG](boards/pop-light/video-download.png) | [PNG](boards/pop-dark/video-download.png) | [PNG](boards/glass-light/video-download.png) | [PNG](boards/glass-dark/video-download.png) |

## Sending to relay

Open the [cover example](../MagHop-iPhone-Duo.html?screen=relay-sending) and change position to follow the same outgoing file. The 16 MB sample fits a relay advertising a 20 MB limit. Under the bubble, keep the original time and a neutral 12 pt outline `paperplane` beside **Sending to relay…**. Keep this active receipt visible even when seated. Let VoiceOver speak “09:41, Sending to relay” once, with the symbol hidden from accessibility. Use the same receipt for all payloads. Switch to `tray` and **Stored for delivery** on relay acceptance. Keep the Share action separate.

## Video attachments · 0.3.0

These five views extend the iOS attachment composer, transfer row, media bubble and player. They follow the [iOS reference](../MagHop-iOS.html) for errors and recovery. The prototype simulates playback with a local still, a clock and controls. It does not record, transcode, emit sound, access Photos or write files.

- **Pick and prepare.** Photo library and Camera each offer photos and videos. Pick one video, with optional text and files. Offer to replace an existing inline photo before attaching a video. Include all files and text in the 25 MB message limit. Start at Small. In the [draft](../MagHop-iPhone-Duo.html?screen=video-draft), choose Original to exceed the limit, use Shorten to preview the system trim interaction and switch to Medium to see preparation progress. Use the native trim editor in production. Preserve the recording’s metadata, including date and location, through every edit. Keep the text field available. [Preview a preparation failure](../MagHop-iPhone-Duo.html?screen=video-draft&stage=failed). Disable Send during preparation and after cancellation or failure until a successful retry. Check the actual final byte count before enabling Send.
- **Send.** Remove a file, lower quality or shorten the video to fit. When the draft exceeds the relay’s announced limit, ask **Send directly?** Mention that older versions of MagHop may refuse messages over 1 MB. Keep the draft on cancellation.
- **Receive.** During [download](../MagHop-iPhone-Duo.html?screen=video-download), announce “Downloading attachment, 1.4 MB of 3.8 MB.” The device creates the poster after receipt and verification. Until then, keep media details and Play unavailable, including in Shared in chat. For an interruption, show **Transfer interrupted** and **Try again**. An unsupported file keeps **Save to Files** and **Share**. A removed local copy keeps its message and caption.
- **Watch.** The cover and flat display support inline playback. Play starts with sound after an explicit tap and pauses a playing voice note. Pause on leaving the viewport or backgrounding. Expand for controls, captions where present, Save to Photos, Save to Files and Share. Apply the photo framing rules to bubbles and fit the entire frame in the expanded player. When seated, hide the keyboard. Fit the frame within y 82–455.5 and place the seek bar, play, sound, captions and export actions within y 495.5–917. Preserve time and mute state when moving the same video between layouts. Require an explicit Play after a pause.
- **Find.** Prefer the caption in Chats, quotes and permitted notification previews. Otherwise use **Video · 0:18** once the duration is known. Contact info → Shared in chat → Media includes Photos and Videos. Search by caption or filename. Message info lists the video, size, accompanying files and route.
- **Access.** Expose “Play video with sound, 18 seconds”, elapsed and remaining time on seek, Mute or Unmute and the current caption state. Keep target sizes at least 44 pt. Let the controls wrap or scroll on the lower panel at large text sizes. Keep high-contrast backplates on poster controls. Use a stationary poster and discrete progress updates with Reduce Motion. Announce interruption and completion once.

## Layout and continuity

These simulator measurements are examples in window points. Read system safe areas and fold margins at runtime. Reserve 34 pt at the bottom in every position. Let the system supply status, keyboard, home indicator and toolbar placement.

| Position | Content and navigation | Reserved space |
| --- | --- | --- |
| Cover | One 382 pt column. Push a chat and use Back in the system column to restore the list. | Right 84 pt for vertical system controls |
| Open, landscape and flat | A 381 pt list and a 570 pt conversation surface. | Reserve the rightmost 84 pt within the conversation surface. |
| Book | End the list at x 455.5 and begin the thread at x 495.5. Keep controls, selections and bubbles on their side. | Fold band x 455.5–495.5 and right 84 pt |
| Upright, flat | One full-width column. Push the selected conversation over Chats. | Top 82 pt, no active fold |
| Seated | With no selection, use a single Chats list. Keep whole rows clear of the fold at rest. Selecting a chat opens the reading layout above. | Top 82 pt and fold band y 455.5–495.5 |

Use one conversation model per destination. Restore the visible message ID and offset, bottom anchor, draft, insertion point, reply target, attachments and audio position. Retain list position, search, unread filter and accessibility focus. A position change alone must never send a draft, start another check or mark hidden messages read.

Keep **More** in the native system overflow, with **Mute** or **Unmute**, **Block**, **Report** and **Delete chat**. Reuse the iOS confirmations and reporting flow. In the prototype, the right rail or the trailing toolbar button opens an example menu. Block and Report link to the iOS examples.

See Apple’s [Duo layout guidance](https://developer.apple.com/design/human-interface-guidelines/designing-for-iphone-duo), [adaptive layout guidance](https://developer.apple.com/iphone-duo/prepare/) and [screenshot dimensions](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/).

## Components and states

Open the [component examples](Boards.html#system) and switch appearances. They use the actual board images. Start from the [iOS visual roles](../README.md#visual-roles) with the following Duo decisions.

- **Outgoing bubbles.** In both Pop appearances, use cobalt `#0A32E5` with white text. Keep lime for unread counts and the new-chat action. Scope the Pop Light change to Duo. Glass retains `#145BBC` in Light and `#204D8E` in Dark with white text.
- **Selection and identity.** The selected row uses solid cobalt in Pop and `#145BBC` / `#22559C` in Glass Light / Dark. Use a neutral conversation header. The green avatar dot and **Connected** under a contact’s name indicate a live direct link. The status under **Chats** describes the app’s network connection.
- **Accessibility.** Give controls at least 44 × 44 pt hit areas. Expose each chat as a single element with contact name, link state, preview, time, unread count and selection as applicable. At large Dynamic Type sizes let labels wrap, use one column if needed and preserve the full status on focus. Respect Reduce Motion and Reduce Transparency. Keep all actions available without a drag.

## Inbox activity

Keep one stable line directly beneath **Chats**. The status opens Connection. Show **Connected** when idle, **Connected, checking for messages...** while checking and **Connected, receiving 0 of 1** while downloading the first of one expected message. Only whole messages advance the count.

On the cover reserve a 17 pt slot 7 pt after the count. Draw a 2 pt ring from 12 o’clock clockwise using the current transfer’s received fraction. In this example the first transfer is 42% complete and zero messages have finished. The ring shares the Connection target. Hide it when the fraction is unknown and keep its space. In larger layouts use that same ring in place of the refresh glyph. Show a single indicator in every layout. At accessibility sizes keep the count and ring together, allocating any extra line height consistently across states.

Restore **Connected** on completion. Keep search, filters and chat rows in place throughout. Show failure details and retry in Connection.

- Pull down from the top of Chats, cross 64 pt and release to check. Releasing early cancels. Offer the same check in Connection and a refresh button on the inner display. Coalesce simultaneous requests and honor **Off**.
- A manual check gives immediate feedback. Suppress automatic checks shorter than 400 ms. In the prototype, the initial checking state stays visible for review. A manual check demonstrates 900 ms of checking and 1,500 ms of receiving. Production follows engine events.
- Give VoiceOver the full current status on focus, for example “Connected, receiving 0 of 1, current transfer 42 percent”. Announce a manual check’s result once, including a failure. Keep automatic activity and individual count updates quiet.
