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

A pending interruption keeps its deadline. Keep **Stop sending** available and wait for the next automatic attempt. Reserve **Try again** for a stopped or expired send.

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
| [iPhone](MagHop-iOS.html?screen=mvp-maFileDetails#library) | Keep **Back** at the top left of the sheet. Use primary **Open** above **Save to Files** and **Share…**. Stack actions at [large sizes](MagHop-iOS.html?screen=mvp-maLargeFile#library). Scroll the body separately. |
| [iPad](MagHop-iPadOS.html?screen=file-details) | **Save to Files**, **Share…**, then primary **Open** at the trailing edge. Wrap when needed. |
| [Mac](MagHop-macOS.html?screen=file-details) | **Save…**, **Share…**, then primary **Open** in the footer. Save uses the standard save panel. Preserve keyboard focus when dismissing a panel. |

On iPhone and iPad use **No inline preview. Choose Open to try Quick Look.** Use [Quick Look](https://developer.apple.com/documentation/quicklook/qlpreviewcontroller) after the deliberate action, checking [support for the item](https://developer.apple.com/documentation/quicklook/qlpreviewcontroller/canpreview%28_%3A%29) and handling presentation failure. On Mac show **No inline preview.** and **Press Space for Quick Look.** Open requests the default handler through [NSWorkspace](https://developer.apple.com/documentation/appkit/nsworkspace). [Space](https://support.apple.com/en-gb/guide/mac-help/mh14119/27/mac/27) on the selected file requests Quick Look. Leave Space available to focused controls. Dismissal restores the selected file. The HTML simulates these handoffs and uses sample content.

### First open

Ask once per unchanged local attachment when its sender is outside Contacts **or** the file has one of the risks below. Apply this to Open and Space from every entry point. Withhold inline content until approval for a sender outside Contacts. Only preview verified, supported files. Keep the original file available for explicit save or share. Never execute, install, auto-open or grant an exception on the user's behalf. Respect platform restrictions, including [Gatekeeper](https://support.apple.com/en-us/102445).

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

### File details review · 23 December

The seven implementation choices are approved for 0.3.0. Use the same state and file selection across the conversation, **Files** and **Shared in chat**. The address, message, attachment index and current copy identify the item. A matching filename alone is insufficient.

| Decision | Behavior |
| --- | --- |
| 1. Warning text | Use the separate application and installer sentences in [First open](#first-open). Include each applicable reason once, starting with the sender. |
| 2. File type | Use **GPX track** and **Audio file** in details, the picker and accessibility labels. |
| 3. Other types | The remaining labels are **Word document**, **PDF document**, **Plain text**, **Video file**, **ZIP archive**, **Shell script**, **Script**, **Application**, **Installer** and **Configuration profile**. Fall back to **File**. Use **Script** for a non-shell script. |
| 4. First open | A disk image gets the installer warning. Macros in Office documents and shortcut files get the script warning. Keep the actual type if known. For an HTML or SVG file from a saved contact, an explicit Open can go straight to the system viewer unless there is another risk. For a sender outside Contacts, ask first. Never render either format inside MagHop. |
| 5. Lost or damaged copy | Treat a size mismatch like a missing file. Show the original filename, stored size, sender and time. Omit the type even if an earlier read identified it. Clear the preview and all file actions. |
| 6. Signature | Use the existing signature notice for an unverified attachment in Shared in chat. Withhold the contents, Open, Save, Share, Quick Look and all equivalent shortcuts. Keep **Show in chat**. |
| 7. iPhone presentation | Keep the large sheet and **Back** at top left. The iPhone system alert uses a left-aligned message with a plain filename. On iPad place the confirmation card inside the current sheet. |

On iPhone, the file name below the audio player is a separate button at least 44 pt high. The bubble can grow to fit. Its VoiceOver hint is **Opens the file details**. Give icon-only dismissal and navigation buttons the labels **Close** and **Back** respectively. Keep the playback, speed and position controls independent.

### File state examples

| State | iPhone | iPad | Mac |
| --- | --- | --- | --- |
| Shared in chat · confirm | [System alert](MagHop-iOS.html?screen=mvp-shWarning#library) | [In-sheet card](MagHop-iPadOS.html?screen=shared-warning) | [Confirmation](MagHop-macOS.html?screen=shared-warning) |
| Shared in chat · pending | [Opening…](MagHop-iOS.html?screen=mvp-shOpening#library) | [Opening…](MagHop-iPadOS.html?screen=shared-opening) | [Opening…](MagHop-macOS.html?screen=shared-opening) |
| Shared in chat · failed | [Recovery](MagHop-iOS.html?screen=mvp-shFailed#library) | [Recovery](MagHop-iPadOS.html?screen=shared-failed) | [Recovery](MagHop-macOS.html?screen=shared-failed) |
| Shared in chat · unverified | [Signature note](MagHop-iOS.html?screen=mvp-shUnverified#library) | [Signature note](MagHop-iPadOS.html?screen=shared-unverified) | [Signature note](MagHop-macOS.html?screen=shared-unverified) |
| Shared in chat · missing | [Unavailable](MagHop-iOS.html?screen=mvp-shMissing#library) | [Unavailable](MagHop-iPadOS.html?screen=shared-missing) | [Unavailable](MagHop-macOS.html?screen=shared-missing) |
| Files · one missing | [List](MagHop-iOS.html?screen=mvp-maFileListMissing#library) | [List](MagHop-iPadOS.html?screen=file-list-missing) | [List](MagHop-macOS.html?screen=file-list-missing) |
| Script from a contact | [Script](MagHop-iOS.html?screen=mvp-maFileRisk#library) | [Script](MagHop-iPadOS.html?screen=file-script) | [Script](MagHop-macOS.html?screen=file-script) |
| Profile from outside Contacts | [Both reasons](MagHop-iOS.html?screen=mvp-maFileBoth#library) | [Both reasons](MagHop-iPadOS.html?screen=file-combined) | [Both reasons](MagHop-macOS.html?screen=file-combined) |
| Long name | [Wrap extension](MagHop-iOS.html?screen=mvp-maLargeFile#library) | [Full name](MagHop-iPadOS.html?screen=file-long) | [Full name](MagHop-macOS.html?screen=file-long) |
| Larger type | [Action menu at AX5](MagHop-iOS.html?screen=mvp-maLargeFileMenu#library) | [Details at AX5](MagHop-iPadOS.html?screen=file-large) | [Enlarged text](MagHop-macOS.html?screen=file-large) |

**Inline preview.** In the iPhone sheet, compare [plain text](MagHop-iOS.html?screen=mvp-maFileText#library), [PDF](MagHop-iOS.html?screen=mvp-maFilePDF#library) and [paused audio](MagHop-iOS.html?screen=mvp-maFileAudio#library). The iPad and Mac boards use a separate scrolling body and action footer. The enlarged Mac example tests layout with larger fonts. It does not imply a new macOS setting.

**Shared in chat.** Keep the filename and sender visible during **Opening…**. **Cancel** stops the pending presentation. On failure focus **Share…** and retain the platform Save command. While verification is pending, show **Not verified yet** with **Waiting for sender identity**. For other signature states, reuse their existing text. An item already listed can become unavailable while selected. Do not index hidden content.

**Files.** Keep a missing entry in its original position. Replace the row subtitle with **File no longer on this device**. Its [details](MagHop-iOS.html?screen=mvp-maFileListGone#library) show only size below the name. **Back** returns to the selected row. [Other items](MagHop-iOS.html?screen=mvp-maFileListReady#library) keep their own preview and actions. Test a file disappearing after inspection, just before Open, as well as a copy missing on arrival. Clear any previously displayed type on that transition.

### Message menu at maximum text

Use intrinsic row heights first. Scroll only the action group if needed. The [first actions](MagHop-iOS.html?screen=mvp-maLargeFileMenu#library) and [last actions](MagHop-iOS.html?screen=mvp-maLargeFileMenuEnd#library) show the same incoming PDF at the two scroll positions.

1. Measure the label using the actual menu width after reserving the symbol, gap and insets. Let it wrap without scaling. Give the whole button its natural height with 8 pt of vertical padding above and below the label and a 46 pt minimum. Keep the divider outside the hit area.
2. At accessibility sizes, keep the 4 + 3 reaction layout. Shorten the lifted preview to at most two lines before reducing space for commands. Keep the preview inert. Allow the menu to use the available width inside safe margins.
3. In the touch implementation, measure the entire action stack at its final width without a vertical constraint. Include dividers and section gaps. If it exceeds the remaining safe height, cap only the scroll viewport. Keep the reaction bar and preview stationary.
4. **Message info** and **Report message** must each have an independent, fully readable target. Bring the entire focused action into view when possible. Keep VoiceOver custom actions in the same order. Dismiss back to the original message. Leave Mac’s native menu in place.

## 16, 18 and 19 · iPhone Duo

- **16.** Keep [Back to Chats](MagHop-iPhone-Duo.html?screen=chat) in the native cover toolbar column. The header avatar, name and status form one contact target.
- **18.** In [seated mode](MagHop-iPhone-Duo.html?screen=seated-menu), constrain reactions, paused preview and actions to the safe upper pane even for a message below the fold. Shorten the preview first, then scroll the menu. Preserve the lower pane, keyboard, draft and selection. Dismiss back to the source message.
- **19.** Omit the Glass page glow. Match the opaque resting row to the [list surface](MagHop-iPhone-Duo.html?screen=chats&theme=glass&scheme=dark) so swipe controls stay hidden. Keep Glass on controls. See the [Duo specifications and boards](duo/README.md).
