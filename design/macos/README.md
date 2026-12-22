# MagHop for Mac

[Interactive prototype](../MagHop-macOS.html) · [Screen gallery](Boards.html) · [Desktop design system](Boards.html#system) · [SwiftUI reference](MagHopMacKit.swift) · [iOS specifications](../README.md)

This is the proposed desktop experience for macOS 26. Keep the product’s one-to-one messaging model, network behavior and privacy choices. Keep one primary window, a collapsible conversation list, one selected thread and an optional trailing inspector. Settings has its own window. The Mac app uses a local identity. There is no paired-device sign-in or synchronized chat history in this proposal.

[Mac interaction review](Mac-interaction-review-2026-12-21.md) · [Compare the installed build with the Mac design](UI-review.html) · [Read the findings and acceptance checks](UI-review-2026-12-21.md)

## Try it

1. Open `design/MagHop-macOS.html` in a browser. Use the center title to search the screen library. The arrows step through states. The header above the wallpaper belongs to the design reference. The expansion button hides it and Esc brings it back.
2. Start in [Chats](../MagHop-macOS.html?screen=chat). Drag the divider, open Maya’s details, play the voice note and click **Transcribe**. Type a draft, switch chats and return. Secondary-click the photo to reply or react. Use the paperclip or paste an image to review example attachments.
3. Try [first run](../MagHop-macOS.html?screen=onboarding). Enter a public name, then [choose a server](../MagHop-macOS.html?screen=server-choice). Try **Connect** with Prometheus One or choose **Custom server** and **Continue**. For a [local network example](../MagHop-macOS.html?screen=lan), type `node.local` and name it **Home**. Back keeps the choice and draft.
4. Open [Appearance](../MagHop-macOS.html?screen=appearance) and switch themes and schemes independently. Try [the narrow window](../MagHop-macOS.html?screen=compact) and [Glass with details](../MagHop-macOS.html?screen=contact&theme=glass&scheme=dark).
5. Choose [Connection](../MagHop-macOS.html?screen=connection), inspect a paused server and try a different relay. Filter [Activity log](../MagHop-macOS.html?screen=activity) by **Contacts only**, search for Maya and review a sample export.

## Personal status

In the [inspector](../MagHop-macOS.html?screen=contact) or narrow overlay, center the full note directly below the name. Leave 6 pt before the secondary line. A lock with **Shared privately** or a globe with **Public** identifies the source. Keep the contact’s network activity separate. Let both labels wrap. VoiceOver reads the name, note, source and reachability in that order. Omit the receipt and announcement time from the note and speech.

Compare [Maya’s private status](boards/pop-light/contact.png) with [Sofia’s public status](boards/glass-dark/contact-public.png). Use the full destination to match an accepted note. Drop its text, source, divider and spacing on expiry, revocation or block. Only public notes expire after 24 hours. An absent status leaves the original network line. Retain the conversation header and Chats preview.

In [New chat](../MagHop-macOS.html?screen=new) and [Add contact](../MagHop-macOS.html?screen=add), show the note under the name, followed by the compact address and activity. Search names and addresses only. See [Personal status](../README.md#personal-status-rm-063) for validation and privacy. The HTML references share [one profile component](../shared/contact-status.js) and its [styles](../shared/contact-status.css). Include [ContactStatusHeader.swift](../shared/ContactStatusHeader.swift) with the SwiftUI example.

## Shared in chat

In [Files](../MagHop-macOS.html?screen=shared-files), play supported audio directly under its row. Open details with the filename. A single player owns playback and preserves its position across both views. Keep audio files separate from recorded voice notes.

See [incoming signatures](../README.md#incoming-signatures) for the [verification examples](../MagHop-macOS.html?screen=invalid). Use **Couldn’t verify message** when the verification data is gone. Keep the text readable. The clock applies only to a pending check.

[Photos](../MagHop-macOS.html?screen=shared-photos) · [Files](../MagHop-macOS.html?screen=shared-files) · [Voice notes](../MagHop-macOS.html?screen=shared-voice) · [Links](../MagHop-macOS.html?screen=shared-links)

Open **Shared in chat** from the contact inspector. The sheet keeps the conversation selected. At 660 pt of available sheet width the four categories move to a sidebar. Narrower sheets use the top selector. Search with Command-F, move between photos with the arrow keys and press Escape to step back. Closing the collection restores focus to its entry. See the [common interaction and privacy rules](../README.md#shared-in-chat).

## Gallery

The gallery has 56 named states and 224 PNGs. Select a thumbnail for the corresponding interactive state. **PNG** opens its static asset. Standalone sheets are exported at a closer crop. All anchors use `?screen=<id>&theme=pop|glass&scheme=system|light|dark`. Add `&full` for the focused window. Files in `boards/{pop,glass}-{light,dark}/` use the IDs in [catalog.js](catalog.js). Each board is a fresh fixture. Reload to restore demo data.

| Review | Interactive states |
| --- | --- |
| Window and navigation | [Chats](../MagHop-macOS.html?screen=chat), [narrow](../MagHop-macOS.html?screen=compact), [contact](../MagHop-macOS.html?screen=contact), [search](../MagHop-macOS.html?screen=search), [unread](../MagHop-macOS.html?screen=unread), [empty](../MagHop-macOS.html?screen=empty) |
| Write and receive | [New chat](../MagHop-macOS.html?screen=new), [add contact](../MagHop-macOS.html?screen=add), [actions](../MagHop-macOS.html?screen=menu), [reply](../MagHop-macOS.html?screen=reply), [checking](../MagHop-macOS.html?screen=checking), [receiving](../MagHop-macOS.html?screen=offline), [receipts](../MagHop-macOS.html?screen=delivery), [message info](../MagHop-macOS.html?screen=info) |
| Media and safety | [Full photo](../MagHop-macOS.html?screen=photo), [attachments](../MagHop-macOS.html?screen=attachment), [recording](../MagHop-macOS.html?screen=record), [transcript](../MagHop-macOS.html?screen=transcript), [audio files](../MagHop-macOS.html?screen=audio), [invalid signature](../MagHop-macOS.html?screen=invalid), [report](../MagHop-macOS.html?screen=safety) |
| First run | [Public name](../MagHop-macOS.html?screen=onboarding), [server choice](../MagHop-macOS.html?screen=server-choice), [custom server](../MagHop-macOS.html?screen=setup), [LAN](../MagHop-macOS.html?screen=lan), [restore](../MagHop-macOS.html?screen=restore), [import](../MagHop-macOS.html?screen=import) |
| Connectivity | [Servers](../MagHop-macOS.html?screen=connection), [drag to reorder](../MagHop-macOS.html?screen=server-order), [retry](../MagHop-macOS.html?screen=retry), [Automatic](../MagHop-macOS.html?screen=relay), [Off](../MagHop-macOS.html?screen=relay-off), [Manual](../MagHop-macOS.html?screen=relay-manual), [activity](../MagHop-macOS.html?screen=activity), [export](../MagHop-macOS.html?screen=diagnostics) |
| Preferences | [Profile](../MagHop-macOS.html?screen=profile), [appearance](../MagHop-macOS.html?screen=appearance), [voice](../MagHop-macOS.html?screen=voice), [notifications](../MagHop-macOS.html?screen=notifications), [privacy](../MagHop-macOS.html?screen=privacy), [blocked](../MagHop-macOS.html?screen=blocked) |
| Access and identity | [App Lock](../MagHop-macOS.html?screen=appLock), [locked](../MagHop-macOS.html?screen=locked), [identity](../MagHop-macOS.html?screen=identity), [card](../MagHop-macOS.html?screen=card), [backup](../MagHop-macOS.html?screen=backup), [deletion](../MagHop-macOS.html?screen=deleteIdentity) |

## Server setup and offline delivery

- **First run.** After the name step, including after restore or import, show [Choose a server](../MagHop-macOS.html?screen=server-choice) in the centered setup panel. Preselect **Prometheus One** at `1.maghop.app:4242`. Show **If you’re not sure, use Prometheus One.** Connect saves this public server without a LAN prompt. **Custom server** changes the action to **Continue** and opens the [custom form](../MagHop-macOS.html?screen=setup). Only Port starts filled, with 4242. Preserve Back in the footer. Save only on Connect. Follow the [shared validation and LAN rules](../README.md#server-setup).
- **Server order.** In [Connection](../MagHop-macOS.html?screen=connection) or a Servers list with at least two entries, press anywhere on a row for 350 ms. [The lifted row](../MagHop-macOS.html?screen=server-order) shows the gesture in place. Briefly compress, lift with a shadow, reveal the handle and insertion line, then animate neighboring rows. Release saves immediately. Escape cancels the drag before dismissing any window. A click still opens details. Keep the list free of separate edit controls. Offer **Move up** and **Move down** on secondary click and in VoiceOver. Under Reduce Motion, show the outline and insertion line with instant movement. Both the Settings pane and the Connection sheet use the same [local UUID display order](../README.md#server-display-order). Keep primary server, selection, connections and retry schedules unchanged.
- **Relay selection.** [Automatic](../MagHop-macOS.html?screen=relay) defaults to **Prefer MagHop inboxes** on. Only Automatic shows the switch. Show **MagHop inbox** when eligible and its exact address `68adfe8c7327a97e2db941af5e0a128c` in details. Use ordinary ranking when the preference is off or the inbox is unavailable. [Manual](../MagHop-macOS.html?screen=relay-manual) requires confirmation and uses only the chosen relay. [Off](../MagHop-macOS.html?screen=relay-off) stops all checks, including the previous relay, and new deposits. Preserve direct delivery and previously stored messages. Apply the [shared relay rules](../README.md#choosing-an-offline-relay--rm-060) independently of the server list.

## Chats sync on Mac

Use one status button directly under **Chats** in Pop and Glass, Light and Dark. This placement supersedes item 16 of the [Mac interaction review](Mac-interaction-review-2026-12-21.md). The phone and tablet keep their existing layouts.

| Phase | Visible status | Refresh control |
| --- | --- | --- |
| [Idle](../MagHop-macOS.html?screen=chat) or finished | `Connected` | Refresh icon |
| [Checking](../MagHop-macOS.html?screen=checking) or receiving without a known total | `Connected, checking for messages...` | Keep its place beside the filters |
| [Receiving](../MagHop-macOS.html?screen=offline) with progress from the engine | `Connected, receiving 4 of 7` | Replace the icon with a 16 pt progress ring in the same target |

- **Placement.** In `MacChatsSidebar`, remove the inline `syncLine` below the filters. Derive the button label from transport and inbox state. Reserve one line in all phases, with a 7 pt status dot, 6 pt gap and 12 pt semibold text. Keep the plus on the title row at narrow widths. At 260, 310 and 400 pt, search, filters, the first visible chat and the selected thread keep their positions. Never insert a spinner, progress, result or error row between the filters and chats.
- **Timing.** Show manual checks immediately. For automatic checks, keep `Connected` for the first 400 ms and skip the hint if already finished. Use three literal periods while the total is unknown. Use actual counts when available. On completion, remove the suffix and restore the refresh icon. On transport loss, immediately show the actual transport status. Suppress stale completions and keep the cached list usable. An empty automatic check ends silently.
- **Actions.** Clicking the status still opens [Connection](../MagHop-macOS.html?screen=connection). Preserve the secondary-click menu with **Announce now**. The separate refresh button and ⌘R still check for messages. Repeated requests join the active operation. With relay selection Off, suppress relay checks and leave the connection action available.
- **Results and failures.** Update chats and unread counts together while preserving the reading anchor. Use transient, non-displacing feedback for manual results. Keep actual failures inspectable from the refresh control in a popover with the reason, next check when known and **Try again**. A relay failure alone leaves the transport connected. Reuse existing retry behavior.
- **VoiceOver.** Give the status button the complete current text and the hint **Opens Connection**. Keep the full label and tooltip even if very large text truncates visually. Keep **Check for messages** separately operable. Announce a result or failure once, without speaking every number or duplicating the ring. Keep focus in place. With Reduce Motion, replace the label and ring value immediately.

## Native layout

Use Swift with SwiftUI for scenes, settings, selection and the primary [NavigationSplitView](https://developer.apple.com/documentation/swiftui/navigationsplitview). Use AppKit where the editor needs marked text, the responder chain, drag destinations or precise selection behavior. Follow the [Mac split-view conventions](https://developer.apple.com/design/human-interface-guidelines/split-views). Keep server routing, persistence and delivery in the shared Swift modules. A Rust boundary would require a measured benefit in a specific isolated operation and test vectors for both implementations. There is no new runtime in this handoff.

| Region | Sizing in points | Behavior |
| --- | --- | --- |
| Window | Initial 1,240 × 756 where it fits. Proposed minimum 540 × 500 | Respect the visible frame and the last useful size. Keep the title bar draggable outside controls. Standard close, minimize, zoom and full screen are system-owned. |
| Chats | 260 minimum, 310 ideal, 400 maximum | Resize with a real split divider. Follow the pointer directly. Remember width separately from collapsed state. Show a sidebar toggle and system traffic lights only once. |
| Conversation | 482 minimum in split view, 820 maximum for the centered reading column | Let the toolbar span the full width. Limit messages to 76% of the column and 540 pt. Keep the latest composer visible through resizing and text growth. |
| Inspector | 282 | Reserve space only if the list and thread still fit. Below 1,025 pt with the list visible, show details as a temporary overlay. Below 745 pt collapse the list and allow temporary reveal. |
| Settings | 756 × 542 initial, scroll each pane as needed | Show Profile first. Preserve the active thread and its drafts. Connection and Activity log are also available directly from the window. |
| Chat row | 63 minimum, avatar 40 in Pop or 36 in Glass | Keep names more prominent than previews. Use a single baseline for the name and time. Collapse the preview first. At large text sizes allow growth. |
| Message | 15 pt body, 11.5–12 pt secondary, 17/5 corners | Incoming aligns leading, outgoing trailing. The compact tail corner points to the author. Show retry or delete next to a failed receipt. |
| Editor | 44 minimum, about five text lines before internal scrolling | Grow upward without losing focus, selection or the last message. File review and the reply strip sit above the editor. |

Use semantic colors from [the app palette](../../Sources/MessengerUI/DesignSystem/MagHopDesignSystem.swift) and [theme roles](../../Sources/MessengerUI/DesignSystem/MagHopThemeRoles.swift). The [interactive swatches](Boards.html#system) show the four combinations. Use SF Pro, SF Symbols and native menus. Use monospaced text only for raw events and addresses. Use tabular numerals for time. Standard icon targets are 32–36 pt, with a larger interactive area around small indicators.

- Pop Light uses the warm canvas, cobalt conversation header and selection, lime outgoing bubbles, white incoming bubbles with an ink edge and the Chats rays. Pop Dark uses the graphite header, cobalt outgoing bubbles and lime actions.
- Glass uses native material on navigation, toolbar groups and floating controls. Use the system’s contrast adaptations and a solid reading surface when transparency is reduced. Keep dense text and waveforms readable over any wallpaper.
- Use `maghop.theme` and `reticulum.appearance` locally. Defaults are Pop and System. Theme changes preserve focus, scroll anchors, selection, drafts, playback position and transfers. Reuse the approved mark for both themes. The website and its short links play no role in setup.

## Approved Mac components

The [eight visual examples](Boards.html#system) and corresponding [Swift components](MagHopMacKit.swift) define the Mac layout in Pop and Glass, Light and Dark. Keep the existing native implementations and match these dimensions at default text size. The Swift examples live under `MagHopMacWindow` to avoid collisions. Increase targets and row heights when larger text needs more room.

| Component | Layout and behavior |
| --- | --- |
| `MacSidebarToggle` | One 17 pt `sidebar.leading` symbol in a 32 pt target in the 44 pt window strip. Keep the native window controls and toggle visible when the list collapses. Name the action **Hide sidebar** or **Show sidebar**. |
| `MacChatsStatus` | Keep one left-aligned transport and sync label under Chats. The [sync states](#chats-sync-on-mac) use the same height and open the same Connection view. |
| `MacFilterChip` | **All** and **Unread** use a 24 pt capsule, 12 pt semibold text, 15 pt horizontal insets and a 6 pt gap. Announce selection. Preserve the active thread and its draft when the filter changes. |
| `MacChatRow` | At least 63 pt tall, inset 9 pt from the list edges, with a 12 pt radius. Use 10 pt horizontal padding, 11 pt vertical padding, a 40 pt Pop or 36 pt Glass avatar and an 11 pt gap. Set name, time and preview at 14.5, 11.5 and 13 pt. Collapse the preview before the name or time. |
| `MacChatHeaderBar` and `MacHeaderButton` | A 68 pt bar spans the thread. Place a 38 pt avatar 20 pt from the leading edge, then an 11 pt gap and the 17 pt name over 12 pt activity. Open details from the identity. Align Find, Info and More to the trailing edge with 20 pt inset, 34 pt targets and 4 pt gaps. Glass groups them in one capsule. |
| `MacInspector` title | Reserve a 60 pt title row in the 282 pt pane. Use 15 pt side insets, **Contact details** at 16 pt and a trailing Close button. Restore focus to the initiating control on close. |
| `MacSettingsPaneRow` | In the 202 pt navigation pane, use 36 pt minimum rows with 11 pt corners, a 23 pt tile with 7 pt corners, a white 15 pt symbol, 9 pt gap and a 13 pt label. Start with Profile. Keep the tile color and a selected accessibility trait. |
| `MacComposerField` | Use a 15 pt AppKit text view in a 44 pt minimum field with 23 pt corners. Grow to about five lines, then scroll within. Preserve undo, selection and marked text. Return commits marked input before it can send. Paste images only on an explicit paste. |

**Surface and selection.** Pop uses a white Chats sidebar in Light and `#1D1E23` in Dark. The conversation canvas uses `#FAF9F5` and `#101114` respectively. Glass uses the native material. For the selected chat, filter and Settings section, use opaque `#0A32E5` in both Pop schemes, `#145BBC` in Glass Light and `#22559C` in Glass Dark. Use white foreground, `#E3EAFF` secondary text and the selected fill around the live dot. Keep a single selection layer. Suppress the default list highlight where the row draws its own.

**Settings tiles.** The values in [prefs.js](prefs.js) stay constant across schemes. Profile uses `#367BE4`, Appearance `#8E5AE8`, Voice notes `#EE6B27`, Notifications `#E64054`, Privacy `#24886D`, Identity `#4B5CD3`, Connection `#1986BD` and Activity log `#68788A`.

### Final board decisions

Use these boards for implementation in all four appearances.

- [Lock](../MagHop-macOS.html?screen=locked) and [first run](../MagHop-macOS.html?screen=onboarding) center the content. Use compact actions and a 482 pt maximum setup panel. Keep **Back** in the footer of subsequent steps, clear of the window controls.
- [Empty composer](../MagHop-macOS.html?screen=chat) keeps the 39 pt paperclip 10 pt outside the field. Inside, keep Emoji and a 34 pt microphone. In a [draft](../MagHop-macOS.html?screen=reply), replace only the microphone with Send when there is nonblank text or an attachment. Invalid drafts retain disabled Send. Never show a separate permanent Send button.
- [New chat](../MagHop-macOS.html?screen=new) has one centered title in the panel toolbar. Start the content with search. Keep **Show my code** and **Add contact** in the footer.

## Attaching files on Mac

**Attach file** opens the standard file chooser immediately. Wire the paperclip, **File → Attach File…** and ⇧⌘A to one `NSOpenPanel` on the active chat window. Allow local files, including images and audio. Keep folders unselectable. The same panel can accept multiple files subject to the existing attachment limits. Skip source menus, Camera, Photo Library and permission prompts. Recording belongs only to the separate microphone. Existing audio files stay file attachments.

- Use the hint **Choose a file to review before sending.** Preserve text, reply, selection and focus on Cancel or Esc.
- After **Attach**, validate the files and show the [review tray](../MagHop-macOS.html?screen=attachment) for the originating conversation. Use the same tray for Finder drops and paste. Preserve the existing photo quality, per-item size, total, removal and relay checks. Wait for explicit Send.
- The prototype invokes the browser file picker and shows samples based on file type. It never uploads the selected files or reads their contents. Native integration uses `chooseFiles(for:)` in [the Mac kit](MagHopMacKit.swift). iPhone and iPad retain their source menus.

## Saving attachments

Use **Save…** on the [photo viewer](../MagHop-macOS.html?screen=photo), [file menu](../MagHop-macOS.html?screen=file-menu), [voice note menu](../MagHop-macOS.html?screen=voice-menu) and corresponding Shared in chat items. Support secondary click and Shift-F10. Offer **Share…** separately in the menu.

Open an `NSSavePanel` attached to the active window. Suggest a safe original name and extension, or a neutral name with the actual format for unnamed photos and recordings. Let the user choose the folder. Preserve the original bytes and omit transcripts. Write only after confirmation, let macOS handle replacement, and leave the attachment in the conversation. On failure, show **Couldn’t save the file.** and **Try again**. Cancel returns focus to the item. There is no Photos action or Photos permission request. The browser simulates this panel and writes no attachment.

## Mac backups

Open **Settings → Privacy → Mac backups**. The [switch](../MagHop-macOS.html?screen=chat-backups) reads **Include chats in Mac backups**. Default to Off on a new installation. Preserve the last applied choice on upgrade. Use the existing backup policy for installations predating the preference. Keep [encrypted identity export](../MagHop-macOS.html?screen=backup) independent.

- **Off** asks macOS to exclude chat data. Explain that an excluded chat cannot be restored from that backup.
- **On** makes chat data eligible. Anyone who restores an included copy may read it. Recommend encrypting the backup. Explain that MagHop runs no backups and that other tools can ignore macOS exclusions.
- Switch on immediately. For On → Off, [confirm exclusion](../MagHop-macOS.html?screen=chat-backup-confirm) with **Keep chats out of Mac backups?**, **Cancel** and **Exclude chats**. Keep On until the exclusion succeeds. Cancel or Escape preserves On. On either write failure retain the previous state, show and announce **Backup settings couldn’t be changed. Try again.**
- Apply the choice to messages, contacts, saved names, attachments, reactions and any persisted drafts. Keep the identity key separate. Always request exclusion for profile photos, voice transcripts, heard peers and the activity log. Leave local files and earlier backups intact. Files saved to a user-selected folder follow that folder’s backup policy.

## Menus and keyboard

| Menu / control | Shortcut | Result |
| --- | --- | --- |
| MagHop → Settings… | ⌘, | Focus the Settings window. |
| File → New Chat… | ⌘N | Search saved contacts and known peers. The plus menu also contains Add contact and Show my code. |
| File → Attach File… | ⇧⌘A | Open the file picker directly. A drop or image paste uses the same tray. |
| Edit → Find | ⌘F / Return | Search the current thread and move to the next match. |
| Edit → Search Chats | ⇧⌘F | Search names, addresses and visible message text. Return opens a result. |
| View → Show Sidebar | ⌃⌘S | Preserve the selected address across collapse. |
| View → Contact Details | ⌘I | Toggle the inspector for this thread. |
| Focused server row | ⌥↑ / ⌥↓ | Move one position and save. Retain focus and announce the new position. |
| Conversation → Check for Messages | ⌘R | Disable when relay selection is Off. Coalesce with any active offline check. Show determinate progress only with a real count. |
| Message | Secondary click / Shift-F10 | Present reactions and state-specific commands. Keep selection and standard copy available for text. |
| Composer | Return / Shift-Return | Send or insert a line break. Let an input method confirm marked text first. |
| Current layer | Esc | Dismiss one menu, viewer or sheet, then return focus to its source. Never bypass App Lock. |
| Window | ⌘W / ⌘Q | Close the focused window or quit the process. Preserve drafts and queued work. Keep receiving while the process runs. |

Only the native menu owns system commands. A browser may intercept shortcuts. Provide visible equivalents, contextual help and accessibility actions. Opening or dismissing a transient surface must never confirm a destructive action. Suppress chat shortcuts while a sheet is active.

## Messaging and safety

- Give the thread, scroll anchor and draft stable destination IDs. Mark the first unread using the stored message ID. Keep arrival order across batches. Within one batch only, sort by sent time, with arrival order as a stable tie break. Preserve the viewport if the reader scrolled away and offer a jump to new arrivals. Global search excludes transcripts and untrusted or hidden bodies.
- The sidebar status describes the whole transport. One healthy server keeps it connected during another server’s backoff. The avatar dot requires an established direct link. Show **Connected** alongside it. Use a 12 pt badge with a 2 pt ring matching the surrounding surface. Header and details revert to the iOS last-heard tiers on closure. A path belongs in details. It makes no promise of presence.
- A local draft stays intact until enqueue succeeds. Apply the 16,000 UTF-8 byte limit. Show the ring at 80%, an exclamation at 95%, and a cross with the exact grapheme removal count above the limit. Keep Send disabled while over. Never trim a pasted draft automatically.
- Preserve the 24-hour retry deadline across launches. A closed window may keep working while the app runs. Sleep and quit preserve deadlines and pending items. Restart or wake reconciles them. Offer **Stop sending** for pending sends. Provide **Try again** and confirmed local **Delete message** after stop or expiry. **Stored for delivery** and **Delivered** are different. The latter confirms device receipt only. Never infer a read time.
- Use the existing limits and compression rules from the [attachment specifications](../README.md). Check serialized size with protocol overhead in production. Warn over the direct recommendation and enforce the chosen relay’s announced limit on relay delivery. A direct route still permits a send within the client’s bounds. Fit the full oriented photo with a 4 pt inset. Keep the original file and captions together under one receipt. Suppress synthetic image titles.
- Scrubbing and elapsed time follow media time. Keep a single active transport. Check audio contents before playback. Use the voice-only playback and on-device transcript policies. Preserve the original through Save and Share. Stop playback on lock. Never read a pasteboard just to draw the composer.
- For a failed signature, conceal the body and disable copying until **Show message**. Warn before revealing and retain the warning. Keep blocking local. Review a report’s recipient, reason, both addresses, optional note and selected evidence. Moderators may reply. Include only approved public proof and evidence. **Also block** defaults on for an unblocked contact. Apply it only on successful submission. Follow the existing backend review, retry and privacy specifications.
- Request local network or microphone permission in context. For contact exchange, prefer opening a QR image or pasting an address on Mac. Always review the decoded destination. Keep the public card export free of the photo and personal status. A raw key import requires an explicit warning. For replacement or deletion, offer **Back up first** and require separate confirmation.
- App Lock starts with a PIN. Offer Touch ID only when available and authorized. Use the existing failed-attempt delays. Cover all app windows, previews and secondary content when locked. Restore focus after authentication. Notification previews remain independent with **Name and message** as the default. See [Mac backups](#mac-backups) for the separate chat setting.

## Motion, accessibility and performance

Use immediate pressed feedback. Reveal actions on hover and keyboard focus. Open context menus at the target. For a new outgoing message use at most 7 pt of travel over 180 ms. Reactions settle over 230 ms. The inspector travels 10 pt over 170 ms. A direct link fades in over 120 ms and vanishes on closure. Keep actions available during all transitions. Reduce Motion removes travel, scaling and animated waveforms. Preserve static progress and focus. Respect Increase Contrast, Reduce Transparency and system text settings.

Expose the contact, latest safe preview, time and unread count as one list item. Read the contact label with direct link state or last heard. Offer message actions without a mouse. Label media with its type, duration, name where applicable, position, rate and available actions. Announce playback errors and completion, never every tick. Read one meaningful update per limit crossing. Avoid speaking every item during batch receipt. Trap keyboard focus in modal panels and return it to the originating control. Test long names, non-Latin initials, right-to-left layout and mixed-direction addresses with VoiceOver on a real Mac.

These are proposed acceptance targets for a release build, to measure with Instruments on the oldest supported Mac.

| Interaction | Target | Verification |
| --- | --- | --- |
| Scroll and split drag | 16.7 ms at 60 Hz, 8.3 ms at 120 Hz | Measure hitches with 10,000 mixed messages and live arrivals. Use stable IDs, bounded pages and pre-sized media. Decode thumbnails off the main actor. |
| Switch chats | 95th percentile below 100 ms to cached content or a usable placeholder | Switch rapidly while attachments download. Cancel stale tasks and apply results only to the same identity and contact. |
| Type and search | Visual echo on the next frame, 95th percentile under 150 ms for warm local results | Measure a 16 KB paste, emoji deletion and rapid queries. Incrementally update editor state and cancel older searches. |
| Send, receive and replay | Show local feedback immediately and preserve scroll position | Stress 100 arrivals, drag a divider and play audio together. Coalesce UI changes, limit waveform repaints to the active player and keep signing, networking and transcription off the main actor. |

Use SwiftUI observation at the row or message level. If tracing identifies layout stalls with a large history, isolate that list behind a native AppKit view and measure again. Preserve the shared model. Profile before adding an FFI layer.

## Integration and limits

[MagHopMacKit.swift](MagHopMacKit.swift) is an example for the text conversation, status, selection, draft bindings, sidebar and inspector. In the native module, provide the palette adapter under the macOS guard.

```swift
#if os(macOS)
extension MagHopPalette: MagHopMacRoles {}
#endif
```

Pass `roles: theme.palette(for: scheme)` and `pop: theme == .pop` at the window root. Use the app module’s cross-platform palette. The older iOS designer kit imports UIKit. Let the host supply validation, filtered and selected contacts, the plus menu, focus, real controls and asynchronous work. Connect the existing identity, network, messaging, verification and storage policies. The sample does not add a target or change the historical Phase 0 preview.

The browser fixture reuses the app mark, portraits, cabin image, public QR and local recording from the iOS design reference. No service is contacted. It keeps temporary state in memory. Sample attachments stand in for dropped or pasted files. Playback uses the local clip. The transcript is prewritten. The preview simulates system panels, recording, QR decoding, storage, permissions, PIN, Touch ID, delivery, timings and reports. Explicit copy and download actions can write sample data to the clipboard or Downloads. Use only example information. Native performance, VoiceOver, drag security, lock coverage, key handling, permissions and real transport need validation in the future app. Calls, group chat, radio setup and multi-device sync are outside this design.

## Mac app icon

[AppIcon.svg](AppIcon.svg) is the bitmap master for the [Mac asset catalog](AppIcon.appiconset/Contents.json). Replace the contents of the Mac target’s AppIcon.appiconset together. The ten Mac slots cover 16, 32, 128, 256 and 512 pt at both scales. Keep the approved cobalt and lime mark in both themes. Leave the phone and tablet assets unchanged.

The 1024 px master has a centered 824 px tile with a transparent surround, edge highlight and contact shadow. At 16 and 32 physical pixels the links widen from 45 to 62 design units and the two smaller nodes use radius 85. Check the [size strip](Boards.html#system) and Finder against light and dark desktops. Do not apply a second corner radius. For a future layered asset, supply the foreground group on its own and let the system shape the background as described in [Apple’s icon guidance](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass).
