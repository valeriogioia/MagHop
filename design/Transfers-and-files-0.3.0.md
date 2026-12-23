# MagHop 0.3.0 · Transfers, files and iPhone Duo

These decisions close points 20–22, 16, 18 and 19 from 23 December. They apply to Pop and Glass, light and dark. They leave 0.2.0 and the [video player](Video-0.3.0.md) unchanged.

## 20 · What the sender sees

Use the existing receipt slot, original time and secondary label color. One outgoing message keeps one ID and one retry deadline. The engine tells us when a real attempt starts and ends. A saved path, a link indicator, a recent announce or a timer alone cannot supply that event.

| Event | Visible text | SF Symbol | VoiceOver status |
| --- | --- | --- | --- |
| [Saved locally, no work in progress](MagHop-iOS.html?screen=mvp-offQueued#library), for example with no connection | Queued | `clock` | “Queued.” |
| [Actively looking for a path or establishing a direct link](MagHop-iOS.html?screen=mvp-offDirect#library) | Trying to reach Maya… | `antenna.radiowaves.left.and.right` | “Trying to reach Maya.” |
| Same attempt, no safe display name | Trying to reach the recipient… | Same antenna | “Trying to reach the recipient.” |
| A prior attempt ended and the engine is waiting for a route or link before retrying | Waiting for path or Waiting for link | Existing waiting symbol | Read the reason once |
| [Relay preparation](MagHop-iOS.html?screen=mvp-offPrepare#library) still running after one second | Preparing for offline delivery… | `clock` | “Preparing for offline delivery.” |
| [Uploading to the relay](MagHop-iOS.html?screen=mvp-offStore#library) | Sending to relay… | `paperplane` | “Sending to relay.” |

Use the same short display name as the conversation. Preserve emoji, writing direction and the complete accessible label. Keep the 12 pt outline aligned with the time and scale it with the receipt. Skip a separate frame for fast preparation. Direct transfer keeps its own progress, relay acceptance uses **Stored for delivery**, and only positive delivery evidence earns **Delivered**. Keep **Stop sending** available during attempts. Continue to honor the 24-hour window.

Group sender, content, time and status on the message. An independently actionable receipt reads “09:42, Trying to reach Maya, Message info.” Hide the glyph from speech. Avoid repeating the attempt on each retry. Compare [iPad](MagHop-iPadOS.html?screen=direct-attempt) and [Mac](MagHop-macOS.html?screen=direct-attempt).

## 21 · Receiving a large message

**Connected, receiving 0 of 1** tells the user how many messages have been saved. The ring answers a different question. At 6,720,000 unique bytes received out of 16,000,000 it shows **42%** of this transfer while the saved count is still zero.

- [iPhone](MagHop-iOS.html?screen=mvp-offDownload#library) and [Duo cover](MagHop-iPhone-Duo.html?screen=relay-download) use a 17 pt ring after the count, with the existing 5 pt and 7 pt spacing respectively. Use a 2 pt track, fill clockwise from 12 o’clock and keep it inside the same Connection target. Preserve the 44 pt hit area, list position and header height.
- [iPad](MagHop-iPadOS.html?screen=offline) and [Mac](MagHop-macOS.html?screen=offline) keep the ring in the refresh button at 19 pt and 16 pt respectively. Show only one ring. The reference Swift kits take a separate optional `byteFraction` in `receiving`.
- Advance the ring from validated current bytes divided by expected bytes. Count retransmitted parts once. Reset the ring at the next message and advance the count after saving. Hide the arc if that fraction is unknown. If the batch total is also unknown, use **Connected, checking for messages…**. Clear stale values on completion, interruption or disconnect.
- Use [Receiving 8 of 12](MagHop-iOS.html?screen=mvp-largeSync#library) when space is tight. Keep count and ring together. VoiceOver on focus reads “Connected, receiving 0 of 1, current transfer 42 percent.” Keep the hint “Opens Connection.” Announce the final batch result once. Leave incremental updates silent. With Reduce Motion, replace values in place.

## 22 · File details

Select the filename in chat or [Shared in chat](MagHop-iOS.html?screen=mvp-shDetails#library) to open **File details** first. Keep filename and extension, verified type, size and sender visible. Only render checked TXT, PDF and playable audio inline. Play requires a separate action. Keep voice notes, photo messages and video in their own viewers. Hidden content and incomplete transfers remain gated.

| Platform | Footer and behavior |
| --- | --- |
| [iPhone](MagHop-iOS.html?screen=mvp-maFileDetails#library) | Primary **Open** above **Save to Files** and **Share…**. Stack actions at [large sizes](MagHop-iOS.html?screen=mvp-maLargeFile#library). Scroll the body separately. |
| [iPad](MagHop-iPadOS.html?screen=file-details) | **Save to Files**, **Share…**, then primary **Open** at the trailing edge. Wrap when needed. |
| [Mac](MagHop-macOS.html?screen=file-details) | **Save…**, **Share…**, then primary **Open** in the footer. Save uses the standard save panel. Preserve keyboard focus when dismissing a panel. |

On iPhone and iPad use **No inline preview. Choose Open to try Quick Look.** Use [Quick Look](https://developer.apple.com/documentation/quicklook/qlpreviewcontroller) after the deliberate action, checking [support for the item](https://developer.apple.com/documentation/quicklook/qlpreviewcontroller/canpreview%28_%3A%29) and handling presentation failure. On Mac show **No inline preview.** and **Press Space for Quick Look.** Open requests the default handler through [NSWorkspace](https://developer.apple.com/documentation/appkit/nsworkspace). [Space](https://support.apple.com/en-gb/guide/mac-help/mh14119/27/mac/27) on the selected file requests Quick Look. Leave Space available to focused controls. Dismissal restores the selected file. The HTML simulates these handoffs and uses sample content.

### First open

Ask once per unchanged local attachment when its sender is outside Contacts **or** the content can perform actions. Apply this to Open and Space from every entry point. For an unknown sender, withhold inline content until approval. Keep the original file available for explicit save or share. Never execute, install, auto-open or grant an exception on the user's behalf. Respect platform restrictions, including [Gatekeeper](https://support.apple.com/en-us/102445).

Use **Open this file?** followed by the full name including extension, actual type and sender. Render the name as plain text and isolate its direction. Include every applicable reason in one prompt.

| Condition | Explanation |
| --- | --- |
| [Outside Contacts](MagHop-iOS.html?screen=mvp-maFileSender#library) | This sender isn’t in your contacts. |
| [Script](MagHop-iOS.html?screen=mvp-maFileRisk#library) | Scripts can run commands on your device. |
| Application | Apps can run code on your device. |
| Installer | Installers can add software to your device. |
| [Configuration profile and unknown sender](MagHop-iOS.html?screen=mvp-maFileBoth#library) | Profiles can change your device settings. Include the sender warning first. |

End with **Only open it if you trust the sender and expected this file.** Default to **Cancel**. The second button is **Open**. Read the question, filename, type, sender and reasons before the choices. Cancel or Escape returns to details and keeps the warning armed. Only explicit confirmation acknowledges that attachment copy. A second attachment, replacement or changed bytes require a fresh decision, even with the same name. When the OS cannot open it, follow the failure path below.

### States and accessibility

| State | Visible result and actions | VoiceOver |
| --- | --- | --- |
| [Opening](MagHop-iOS.html?screen=mvp-maFileOpening#library) | **Opening…** in place. Suppress duplicate requests. Back or Cancel ends the pending presentation. | “Opening Lake weekend.docx.” once |
| [Viewer](MagHop-iOS.html?screen=mvp-maFileQuick#library) | System viewer or default app. Return to the same attachment and position. | Let the system name the viewer and file. |
| [No handler or failed handoff](MagHop-iOS.html?screen=mvp-maFileFailed#library) | **Couldn’t open this file** and **Share it to try another app.** Promote **Share…** and retain Save. | “Couldn’t open this file. Share it to try another app.” once, then focus Share |
| [Missing local copy](MagHop-iOS.html?screen=mvp-maFileMissing#library) | **File no longer on this device** and **Ask the sender to share it again.** Keep metadata and navigation, including Show in chat where available. Remove preview, Open, Save, Share and their shortcuts. | Filename, then “File no longer on this device. Ask the sender to share it again.” |

Keep [Save to Files and Share…](MagHop-iOS.html?screen=mvp-maFileSingle#library) for one file. For two or more, replace the repeated pairs in the message menu with one [Files…](MagHop-iOS.html?screen=mvp-maFileMany#library) action. Show the [list](MagHop-iOS.html?screen=mvp-maFileList#library) in attachment order, then [details](MagHop-iOS.html?screen=mvp-maFilePicked#library) for the selected item. Direct taps still select the exact file. Preserve the original bytes. Give VoiceOver the same actions without a long press. Read each row as name, type, size and availability. Back restores selection and scroll position.

## 16, 18 and 19 · iPhone Duo

- **16.** Keep [Back to Chats](MagHop-iPhone-Duo.html?screen=chat) in the native cover toolbar column. The header avatar, name and status form one contact target.
- **18.** In [seated mode](MagHop-iPhone-Duo.html?screen=seated-menu), constrain reactions, paused preview and actions to the safe upper pane even for a message below the fold. Shorten the preview first, then scroll the menu. Preserve the lower pane, keyboard, draft and selection. Dismiss back to the source message.
- **19.** Omit the Glass page glow. Match the opaque resting row to the [list surface](MagHop-iPhone-Duo.html?screen=chats&theme=glass&scheme=dark) so swipe controls stay hidden. Keep Glass on controls. See the [Duo specifications and boards](duo/README.md).
