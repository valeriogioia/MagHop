# MagHop for iPad

[Open the prototype](../MagHop-iPadOS.html) · [Browse 180 screens](Boards.html) · [Try the design system](Boards.html#system) · [SwiftUI example](MagHopPadKit.swift)

![Chats and a conversation in Pop Light](boards/pop-light/chat.png)

## Review the design

Open the HTML files from a checkout. The gallery filters by feature and text. **Compare** shows Pop and Glass side by side in either appearance. The prototype starts in Pop with the system appearance. Choose a scene in the middle of the toolbar. Change the preview size to keep the current conversation and try another layout. The expand control removes the frame and uses the browser window. Press Escape to return after closing any open sheets.

The [iOS reference](../MagHop-iOS.html) defines the product behavior, language and palette. This tablet reference extends the same app to resizable windows. It uses local fixtures and the existing design assets. It runs without a server or a checkout of another design branch.

## Instant notifications · MH-001

[First use](../MagHop-iPadOS.html?screen=instant-notice) · [After update](../MagHop-iPadOS.html?screen=instant-update) · [What our server sees](../MagHop-iPadOS.html?screen=instant-info) · [Largest text](../MagHop-iPadOS.html?screen=instant-large) · [Settings](../MagHop-iPadOS.html?screen=notifications)

This design follows the [mobile notification rules](../README.md#notifications) for after 1.0.0. Show the notice in a single centered sheet after setup. From the notice, open the disclosure in that sheet. On a new installation, either switch position leads from **Continue** to the system question. In the compact update example, permission was already granted and **Continue** closes the sheet. No device or address information is shared for this feature before the notice is complete. There is no secondary dismissal. Escape returns from the disclosure to its link. Leave the draft intact through resizing.

In Settings, open **What our server sees** in the Notifications pane. Keep the sidebar selection and return focus to the link with Back. Group **Message notifications** with the instant switch above the preview choices. Keep preview content independent. In compact width, return to Settings using the leading back control. The buttons for the system permission use local examples.

| State | Try in the prototype |
| --- | --- |
| [Permission undecided](../MagHop-iPadOS.html?screen=instant-ask) | The notice was completed. **Enable notifications** resumes the interrupted system question. |
| [Denied](../MagHop-iPadOS.html?screen=instant-denied) | Open Settings, change the sample permission and return. Restore the switch’s last value. |
| [Off](../MagHop-iPadOS.html?screen=instant-off) | Change the switch independently of the three preview choices. |
| [Waiting](../MagHop-iPadOS.html?screen=instant-pending) | Turn off while disconnected. The [pending removal](../MagHop-iPadOS.html?screen=instant-removing) note replaces the retry note immediately. |
| [Other servers](../MagHop-iPadOS.html?screen=instant-other) | Review [Prometheus One](../MagHop-iPadOS.html?screen=instant-server). Confirm to add it without replacing the existing list. |
| [Delete identity](../MagHop-iPadOS.html?screen=deleteIdentity) | Read the link-removal sentence alongside the backup warning. For replacement, follow [Identity](../MagHop-iPadOS.html?screen=identity) → **Import identity** and review the incoming address. |
| [Erase local data](../MagHop-iPadOS.html?screen=instant-erase) | Try [Forgot PIN?](../MagHop-iPadOS.html?screen=locked) and choose **Erase local data…**. Include the same link-removal sentence as deletion for an affected identity. Cancel returns to help. |
| [Private alert](../MagHop-iPadOS.html?screen=instant-alert) | Use **MagHop · New message** if the content is unavailable. Use the same text silently when a muted or blocked alert must appear. The example opens App Lock. |

At the largest text size, allow scrolling above the fixed action and wrap the disclosure link. The switch is one accessible control with its name, current value and note. Keep the reason for an unavailable control discoverable. **What our server sees** is a separate action. The prototype never requests notifications or links a real device.

Compare [Pop Light](boards/pop-light/instant-notice.png), [Pop Dark](boards/pop-dark/instant-notice.png), [Glass Light](boards/glass-light/instant-notice.png) and [Glass Dark](boards/glass-dark/instant-notice.png) or use [Compare in Settings](Boards.html#settings).

## Saved contacts

[Contacts](../MagHop-iPadOS.html?screen=contacts) · [Namesakes](../MagHop-iPadOS.html?screen=contacts-search) · [Contact details](../MagHop-iPadOS.html?screen=contacts-detail) · [Blocked](../MagHop-iPadOS.html?screen=contacts-blocked) · [No results](../MagHop-iPadOS.html?screen=contacts-none) · [No contacts yet](../MagHop-iPadOS.html?screen=contacts-empty)

From [Chats](../MagHop-iPadOS.html?screen=chat), open **Contacts** beside **All** and **Unread** without changing either filter. Use the address book button in a 44 pt hit area, before the refresh action in split view. Show its text when the row has room. Present a sheet, including at compact width. Keep the search and selected address through rotation and resizing. Keep the existing chat, draft and read position intact. Keep this action available in [empty Chats](../MagHop-iPadOS.html?screen=empty).

- Include every saved LXMF destination for this identity, even with no conversation or connection. Group by saved name using the current locale. Put names without a leading letter and unnamed contacts under **#** at the end, including in search results. Use the full address as the key. Never add people from an announce or request access to the system address book.
- **Name or address** matches local names and any part of the full address. Preserve short addresses for namesakes even when a query leaves only one visible. **Clear search** restores the whole list. When there are no contacts, offer **Add contact** directly.
- A row opens **Contact details**. Tap the full address to copy. **Message** opens that exact chat. **Add contact** reuses the existing review and returns to Contacts after **Save contact**. No message goes out and no thread is created on save.
- Keep saved blocked addresses visible with initials, the short address and **Blocked**. Omit their photo, status, connection and Message. **Unblock…** requires confirmation and leaves the user in details. Cancel keeps the restriction.
- In the directory use ⌘F or Tab for **Search contacts**, ↓ to enter results and ↑ from the first row to return. Return opens a focused row. Escape dismisses the confirmation, goes back to the row at its original offset, clears a query, then closes the directory and restores focus. Announce the result count once after typing pauses. VoiceOver reads the name, block state or visible note and final address digits as a single button.

### Share and remove a contact

[Quick actions](../MagHop-iPadOS.html?screen=contacts-menu) · [Share contact](../MagHop-iPadOS.html?screen=contacts-share) · [Send to Maya](../MagHop-iPadOS.html?screen=contacts-recipient) · [Sent](../MagHop-iPadOS.html?screen=contacts-sent) · [Received](../MagHop-iPadOS.html?screen=contacts-received) · [Review](../MagHop-iPadOS.html?screen=contacts-review) · [Confirm removal](../MagHop-iPadOS.html?screen=contacts-remove) · [Removed](../MagHop-iPadOS.html?screen=contacts-removed)

Touch and hold a row or use a pointer’s secondary click. Shift F10 on a focused result opens the same menu. Use ↑ and ↓ to choose an action and Escape to dismiss. Offer equivalent VoiceOver actions. In [saved details](../MagHop-iPadOS.html?screen=contacts-detail) and the [chat inspector](../MagHop-iPadOS.html?screen=contact), place **Share contact** below **Offline delivery**, followed by a separate red **Remove from Contacts** row. Keep sharing out of blocked profiles and retain removal.

**Send.** Present an adaptive sheet with a pinned send action. If the keyboard leaves little height, hide the card preview and its privacy note during search. Restore them on selection or keyboard dismissal. Keep targets at least 44 pt high, including in compact width. Preserve the selection and query through rotation. Preview exactly what the recipient gets. Send only the full LXMF address and optional public name. Maya Chen previews as Juniper. For an address with no known public name show **LXMF contact** and send the address alone. Keep initials local to the card. Exclude private labels, status, photos and verification history. Search saved recipients by name or address. Exclude the subject, this identity and blocked addresses. The first Tab focuses search. Select one eligible recipient, then confirm with **Send** or ⌘Return. Disambiguate identical names using address endings. Keep existing drafts. The card uses the ordinary delivery states in the recipient’s conversation.

**Receive.** The example switches to Maya’s perspective. Follow the [shared rules](../README.md#sharing-and-removing-saved-contacts) for **This is your address**, **Contact details hidden**, unhyphenated addresses and reporting. On a delayed card, only the timing line opens **Message info** directly. **Add contact** opens a review with the sender, full copyable address and optional local name. **Save contact** returns to the same message and changes matching cards to **View contact**. Match the full address. Preserve existing labels, blocks and trust decisions. A shared card never verifies or saves a contact automatically. VoiceOver reads the sender, public name, last address digits and available action.

**Remove.** Identify the selected contact in the alert and include the address ending for a namesake. Focus **Cancel** first. After confirmation remove only this identity’s local entry. Keep chat history, drafts, shared cards and any block. Stop future contacts-only updates. Restore the query and list position or keep the open chat. Announce success once. The removed example holds the brief confirmation for inspection.

## Search active peers · after 0.3.0

[Empty field](../MagHop-iPadOS.html?screen=peer-search-empty) · [Two matches](../MagHop-iPadOS.html?screen=peer-search-matches) · [One server](../MagHop-iPadOS.html?screen=peer-search-one) · [No match](../MagHop-iPadOS.html?screen=peer-search-none) · [Quiet network](../MagHop-iPadOS.html?screen=peer-search-zero) · [Disconnected](../MagHop-iPadOS.html?screen=peer-search-offline)

Reuse the New chat field with **Name or address** above **Active peers** as soon as the list has one person. In Connection, combine the last 30 minutes from connected servers and the ready radio, counting each full LXMF address once. In Server details, use only that server. Keep each query separate. A quiet connection shows **No active peers**. Going offline shows **Disconnected** with the existing Connect button. Omit the field on initial empty and offline screens. If the last result expires while typing, keep the query, focus and keyboard.

Filter on this device. Match the saved name, announced name or any part of the full address. Try **Juniper** to find Maya Chen. **Nina** returns two namesakes. Keep both short addresses even when an address fragment narrows the list to one person. Update **Active peers · 2 of 34** as observations change. Preserve the field, list anchor and selected address during live updates. Open the existing peer actions and return to the same result on dismissal.

**Search in New chat** repeats the query across local history. Try **Robin** to find Robin Ellis outside the window. A complete address offers **Review in New chat**. Show the full address for review. Only **Message** opens the composer. Respect existing blocks and never send a message or save a contact from a search.

| Hardware keyboard | Behavior |
| --- | --- |
| ⌘F or Tab | Focus **Search active peers** in this window. ⌘F selects the current text. |
| ↓, ↑ | Move from the field to the first result and through matches. ↑ from the first returns to the field. Keep text editing shortcuts and input method composition intact. |
| Return | Open actions for the focused result. With focus in the field, use the first match. |
| Escape | Dismiss one popover step first. Then clear the query and keep focus. Escape in an empty field ends search and leaves the window open. The next Escape follows ordinary dismissal. |

VoiceOver labels the field **Search active peers**. Speak **2 matches among 34 active peers.** once after 400 ms without editing. Avoid repeating the count on each live announcement. Preserve the full selection by address even if the row expires. Return to the heading if the selected address has gone.

## Active peers · 0.3.0

[Server](../MagHop-iPadOS.html?screen=peer-server) · [Connection](../MagHop-iPadOS.html?screen=connection) · [Pressed](../MagHop-iPadOS.html?screen=peer-pressed) · [Keyboard focus](../MagHop-iPadOS.html?screen=peer-focused)

**Personal status in Active peers.** In both lists and filtered results, place an available [status](../README.md#personal-status-rm-063) under the name. Keep the source label in the expanded view only. Keep the network time trailing, beside the name. Retain the address or matched alias on its own line. At standard sizes truncate only the note. Let it wrap at larger sizes and show it in full in the existing popover, above the source and **Last heard**. Keep the original row if the note is missing, blocked, expired or revoked. Search excludes status text. Compare the [two namesakes](../MagHop-iPadOS.html?screen=peer-search-matches) by full destination.

Tap, touch and hold, or use a secondary click to open a popover anchored to that person. Use the same actions and order from either list. Give the entire 52 pt (44 pt minimum) row a single target with an avatar, name, last-heard time and trailing chevron. Show **In contacts** with a checked person for saved addresses and **Blocked** with a slash for blocked ones. Keep both meanings in the accessibility label when space is tight. Highlight the row during a press and while its popover is open. Use a separate accent outline for keyboard focus. Include the 30-minute boundary, then age the row out. Show a short address for unnamed and same-name rows. Blocked status takes priority over a saved badge. Keep the 30-minute threshold independent of direct-link status.

| Peer | Actions |
| --- | --- |
| [New](../MagHop-iPadOS.html?screen=peer-new) | **Message** opens the conversation with **Add contact** available. **Add contact** goes to review. |
| [Saved](../MagHop-iPadOS.html?screen=peer-saved) | **Message** or **Contact details** for this exact address. Reuse the contact inspector. |
| [Blocked](../MagHop-iPadOS.html?screen=peer-blocked) | Only **Unblock…**. [Confirm](../MagHop-iPadOS.html?screen=peer-unblock) with **Unblock Kai Brooks?**, the full address, **You’ll be able to exchange messages and calls again.** and **Cancel** first. After **Unblock**, restore the person without starting a chat. |
| [Unnamed](../MagHop-iPadOS.html?screen=peer-unnamed) | Show **Unnamed** and a short address in the row. **Message** or **Add contact** still work. Leave the local name blank in review. |

Keep **Last heard 5 min ago**, the full selectable **LXMF address** and **Names and photos aren’t verified. Check the address.** visible before choosing. Use the address as the selection key. A live reorder, a duplicate name or an expired row must never retarget the popover. Detach it if the row disappears. [After disconnection](../MagHop-iPadOS.html?screen=peer-stale), retain the last observation, allow local edits and show **Messages will wait for a connection.** Keep a sent message queued if all routes are disconnected. In compact windows present a sheet with the same actions. Leave enough room above the software keyboard to edit the name.

[Review contact](../MagHop-iPadOS.html?screen=peer-review) shows an editable **Contact name**. Prefill only a real name and disable **Save contact** while it is blank. Explain **Saved on this device. They won’t be notified.** Save locally and restore the originating list, reading position and focus. [Contact saved](../MagHop-iPadOS.html?screen=peer-added) offers **Message** without changing screens automatically.

Use Tab and Shift-Tab for controls, ↑ and ↓ between rows, Return or Space to open, and Shift-F10 for the same actions. Escape cancels the top step. Restore focus by address, falling back to the section heading if that address has left. Use the screen heading if disconnection removes the section. VoiceOver groups each row, for example “Maya Chen, Status, On a hike 🏔️, In contacts, Last heard 11 min ago, Address ending in 4 6 7 0, button.” Hint “Show actions.” Offer the same eligible actions directly. In the popover read the full address in groups, preserve the unbroken value for copying, then read the warning and actions. Speak **Contact saved** once. Leave live sorting silent.

## Personal status

### Public status · MH-030

**After 1.1.0.** Only a [new identity](../MagHop-iPadOS.html?screen=onboarding) starts with **Hello! I’m using MagHop** and **Everyone**. Explain that both the name and status are public in one wrapping paragraph before Continue and the first announce. The [restored](../MagHop-iPadOS.html?screen=onboarding-restored) and [imported](../MagHop-iPadOS.html?screen=onboarding-imported) examples ask for the public name only. They start without a note. Retain any saved preference, otherwise use **My Contacts** for a future note. An [existing user](../MagHop-iPadOS.html?screen=status-private) keeps their status and audience.

In [Profile](../MagHop-iPadOS.html?screen=profile), the footer always describes the saved text’s actual audience or the absence of a status. Keep the photo preference independent. Open [Personal status](../MagHop-iPadOS.html?screen=status-edit) from the text row. Put the current audience directly below the field and the public warning immediately below that row, before **Save**. Let the explanation wrap as text grows. Keep the actions outside the scrolling content of the sheet.

Compare the footer for [Everyone](../MagHop-iPadOS.html?screen=profile), [My Contacts](../MagHop-iPadOS.html?screen=status-private), [Everyone I chat with](../MagHop-iPadOS.html?screen=status-chats), [Nobody](../MagHop-iPadOS.html?screen=status-nobody) and [no status](../MagHop-iPadOS.html?screen=status-empty). When there is no text, show **Set a status** and retain the audience for the next note. VoiceOver includes the old status timing in the **Save** description only while the notice is visible.

[Status privacy](../MagHop-iPadOS.html?screen=status-privacy) lists **Everyone** first with a globe. Anyone on the network can read it without encryption, including servers and people without MagHop. **My Contacts** and **Everyone I chat with** share end-to-end encrypted updates with eligible recipients. **Nobody** keeps the note on this device. **Done** returns to the editor. **Save** commits both changes together. **Cancel** in the editor discards both.

[Clear](../MagHop-iPadOS.html?screen=status-clear) empties the draft and keeps the selected audience. For an edit, removal or narrower audience affecting a public status, explain that the previous note can remain visible in MagHop for up to 24 hours and longer elsewhere. Its replacement or removal goes out with the next announce, within 15 minutes. Keep this timing out of the recipient’s contact view.

When identical public and private copies are current, show the note once with a globe and [**Public**](../MagHop-iPadOS.html?screen=contact-public). Keep source labels out of Active peers rows. The [status editor](../shared/status-wide.js) and [adaptive styles](../shared/status-wide.css) are shared by both larger layouts.

### Reading a status

In the [inspector](../MagHop-iPadOS.html?screen=contact) or [portrait sheet](../MagHop-iPadOS.html?screen=sheet), center the full note directly below the name. Leave 6 pt before the secondary line. A lock with **Shared privately** or a globe with **Public** identifies the source. Keep the contact’s network activity separate. Let both labels wrap. VoiceOver reads the name, note, source and reachability in that order. Omit the receipt and announcement time from the note and speech.

Compare [Maya’s private status](boards/pop-light/contact.png) with [Sofia’s public status](boards/glass-dark/contact-public.png). Use the full destination to match an accepted note. Drop its text, source, divider and spacing on expiry, revocation or block. Only public notes expire after 24 hours. An absent status leaves the original network line. Retain the conversation header and Chats preview.

In [New chat](../MagHop-iPadOS.html?screen=new) and [Add contact](../MagHop-iPadOS.html?screen=add), show the note under the name, followed by the compact address and activity. Search names and addresses only. In **New chat**, show elapsed time since the last announce or incoming message, such as **45 min ago**. Use **Not heard yet** when unknown. Keep the two-hour **Active** label in the conversation header and contact details. If grouping peers by activity, use the 30-minute threshold only for the section boundary. See [Personal status](../README.md#personal-status-rm-063) for validation and privacy. The HTML references share [one profile component](../shared/contact-status.js) and its [styles](../shared/contact-status.css). Include [ContactStatusHeader.swift](../shared/ContactStatusHeader.swift) with the SwiftUI example.

## Direct attempts and file actions · 0.3.0

During a [direct attempt](../MagHop-iPadOS.html?screen=direct-attempt), use **Trying to reach Maya…** with the outline SF Symbol `antenna.radiowaves.left.and.right`. Use a reliable short name. Fall back to **Trying to reach the recipient…** when it is missing or would be misleading. Let the receipt wrap. Keep a clock with **Queued** while nothing is happening, for example when disconnected. Retain the existing retry window and **Stop sending**. A relay transfer keeps its paper plane.

VoiceOver treats the receipt as one button. Read “09:42, Trying to reach Maya…, Message info” or “09:42, Queued, Message info” once. Hide the symbol from speech and skip repeated announcements during retries.

The [receiving example](../MagHop-iPadOS.html?screen=offline) shows **Connected, receiving 0 of 1** at 42%. The refresh ring uses bytes received divided by the current transfer’s known size. Completed message count can stay at zero while the ring advances. Keep the existing target, refresh glyph position and silent ring. Include “Current transfer, 42 percent” in the status value on focus. Skip progress updates in live speech. Drop the determinate arc when the engine has no byte fraction.

### File details

Tap a file in chat to open [File details](../MagHop-iPadOS.html?screen=file-details) first. Show its full name, file type, size and sender. Only TXT, PDF and supported audio have [inline previews](../MagHop-iPadOS.html?screen=file-preview). For other formats show **No inline preview. Choose Open to try Quick Look.** Video keeps its separate player. Anchor **Save to Files**, **Share…** and primary **Open** to the footer. Wrap the actions at larger text sizes. Keep the original file and extension.

**Open** uses [Quick Look](../MagHop-iPadOS.html?screen=file-quicklook) on iPad. Done returns to the selected file. The interactive examples simulate system handoff. No external file is launched, saved or sent.

- **First open.** [Ask for confirmation](../MagHop-iPadOS.html?screen=file-warning) before Open or Quick Look when the sender is outside Contacts or the content is an app, script, installer or configuration profile. Use the actual detected type. Display **Open this file?**, name, type, sender and reason. Say **This sender isn’t in your contacts.** and explain any applicable content risk, for example **Scripts can run commands on your device.** End with **Only open it if you trust the sender and expected this file.** Default to **Cancel**. Only an explicit **Open** acknowledges that immutable file copy. A second attachment or changed contents require a new confirmation. Keep system restrictions in force.
- **[Opening…](../MagHop-iPadOS.html?screen=file-opening)** prevents duplicate handoffs. Allow Cancel and restore focus to the file. VoiceOver reads “Opening Route notes.docx.”
- **[Couldn’t open this file](../MagHop-iPadOS.html?screen=file-failed)** shows **Share it to try another app.** Make **Share…** primary and retain **Save to Files**. [File no longer on this device](../MagHop-iPadOS.html?screen=file-missing) shows **Ask the sender to share it again.** Remove all file actions, including shortcuts. VoiceOver reads each outcome and its explanation once with the filename.
- **[Multiple files](../MagHop-iPadOS.html?screen=file-actions)** use one **Files…** command in the message menu. Open the [file list](../MagHop-iPadOS.html?screen=file-multiple) in attachment order, then details for the chosen file. Keep direct **Save to Files** and **Share…** shortcuts for a single local file. Read each row as name, type, size and availability. Leave the chat’s selection and scroll position intact.

#### Shared in chat and file access

| Example | Behavior |
| --- | --- |
| [First open](../MagHop-iPadOS.html?screen=shared-warning) | Present the question in a card inside the current sheet, up to 506 pt wide with a 28 pt corner radius. Dim the file and hide underlying controls from accessibility until dismissal. Keep the viewer closed until **Open**. **Cancel** or Escape leaves the copy unapproved. |
| [Opening…](../MagHop-iPadOS.html?screen=shared-opening) | Keep **Show in chat** in the toolbar and **Cancel** in the footer. Announce progress once. |
| [GPX track](../MagHop-iPadOS.html?screen=shared-details) → [Couldn’t open this file](../MagHop-iPadOS.html?screen=shared-failed) | Keep the sender and size in view. Move focus to **Share…** and preserve saving. |
| [Missing copy](../MagHop-iPadOS.html?screen=shared-missing) | A deleted, incomplete or wrong-size copy has no verified type. Show only the original size beneath its name, the recovery note and **Show in chat**. |
| [Unverified message](../MagHop-iPadOS.html?screen=shared-unverified) | Show **Not verified yet** and **Waiting for sender identity**. Only **Show in chat** remains in the footer. Suppress preview, Open, Save, Share and keyboard equivalents. |

[Files with a missing copy](../MagHop-iPadOS.html?screen=file-list-missing) keeps attachment order. Replace that row’s metadata with **File no longer on this device**. Its details retain the original size. Use **Opens the file details** as the row hint, **Back** to return to the row and **Close** to dismiss the panel.

Use **GPX track**, **Audio file** and **File** for an unknown format. Compare the [script warning](../MagHop-iPadOS.html?screen=file-script) and [combined warning](../MagHop-iPadOS.html?screen=file-combined). Present all applicable reasons together, with the sender first. Apply the same first-open rule from chat and Shared in chat. See [file handling](../Transfers-and-files-0.3.0.md#22--file-details) for the full copy.

Keep the extension visible in [long filenames](../MagHop-iPadOS.html?screen=file-long). At [large text sizes](../MagHop-iPadOS.html?screen=file-large) allow the body to scroll between the header and footer. At AX5, stack the footer buttons when their labels cannot fit on one line. The audio filename has its own 44 pt target, independent of Play. In the message menu, let rows grow with their labels and scroll the menu only when needed. Keep **Message info** and **Report message** separate.

## Sending to relay

Open the [pending transfer](../MagHop-iPadOS.html?screen=relay-sending) in either theme. The 16 MB file fits Lake relay’s advertised 20 MB limit. Keep the original time and show the outline SF Symbol `paperplane` at 12 pt next to **Sending to relay…**. Align with the receipt baseline and inherit the neutral secondary color. Scale with the text. Leave the existing Share action unchanged.

Keep the whole receipt as the **Message info** target. VoiceOver reads “09:42, Sending to relay…, Message info” once. The icon is decorative. Keep **Stop sending** available while the transfer is pending. Switch to **Stored for delivery** on confirmation from the relay. Only the recipient can confirm delivery to the device.

## Video attachments · 0.3.0

In the [attachment menu](../MagHop-iPadOS.html?screen=video-attach), **Photo library** and **Camera** each accept photos and videos. **Files** also accepts a movie. Keep **Voice note** separate. In a split layout keep Chats visible beside the [video draft](../MagHop-iPadOS.html?screen=video-draft). With the [onscreen keyboard](../MagHop-iPadOS.html?screen=video-keyboard), keep the caption and Send in view. Return inserts a line break and ⌘ Return sends.

The existing attachment tray adds a poster, duration, size when known, **Shorten** and a quality control. **Small** is the default. **Medium** and **Original** recheck the complete message. One video can travel with a caption and files. Ask the user to remove an existing inline photo before adding a video or send it separately. Keep the original unchanged.

### Photo and video privacy

[Settings → Privacy](../MagHop-iPadOS.html?screen=privacy) groups **Remove metadata** under **Photos and videos**. Default to off and preserve the previous photo preference on upgrade. Apply it to Photo library and Camera selections.

With the switch off, the [draft](../MagHop-iPadOS.html?screen=video-draft) and [Shorten](../MagHop-iPadOS.html?screen=video-trim) explain that the copy keeps its metadata. When it’s on, remove date, location and camera details from the [outgoing copy](../MagHop-iPadOS.html?screen=video-draft-private), including at **Original** quality and after [trimming](../MagHop-iPadOS.html?screen=video-trim-private). Recheck the preference before sending and discard any prepared copy that no longer matches.

If [removal fails](../MagHop-iPadOS.html?screen=video-metadata-error), disable Send and identify the affected file. Announce the error once. **Remove video** keeps the caption and other files. The user can then choose a replacement. Never offer **Use Original** as a way around this error.

[Photos and videos added from Files](../MagHop-iPadOS.html?screen=video-files) keep their original bytes even when removal is on. Tell the sender before sending. Omit quality and **Shorten** controls. Keep the usual size checks and suggest choosing the clip from Photo library to edit it or remove its details.

### Video states

**First update after 1.0.0.** Selection and edits start local work immediately. The composer stays ready for Send. Keep the 1.0.0 release unchanged. See [the video handoff](../Video-0.3.0.md) for shared rules.

| Existing component | Video behavior |
| --- | --- |
| Draft and Send | In the [draft](../MagHop-iPadOS.html?screen=video-pending), show duration until the final size is known. Omit progress, percentages, Cancel and VoiceOver updates. Keep Send available. Photos follow the same rule. A ready video goes straight to the normal delivery checks. |
| Outgoing preparation | Move the poster, caption and files into a single [pending message](../MagHop-iPadOS.html?screen=video-preparing) immediately. Use an outline clock with **Preparing video…** and announce **Preparing video** once. Only actual network transfer has determinate progress. Update this receipt in place as sending proceeds automatically. Later messages can leave first and remain below it. |
| Stop and resume | Touch and hold, secondary-click or use Shift-F10. Use the neutral **Stop sending** action in the message menu. Stop immediately without confirmation. Keep the [stopped item](../MagHop-iPadOS.html?screen=video-cancelled) for **Try again**. After relaunch restart unfinished preparation on the same message unless stopped or expired. |
| Failure in the draft | [Try again](../MagHop-iPadOS.html?screen=video-failed) preserves the caption and selected range. Only show **Use Original** when the result can fit and respect metadata removal. Never reuse a stale revision. |
| Failure after Send | Keep the unsent item in place. [Try again](../MagHop-iPadOS.html?screen=video-retry) reprocesses that message. For [over 25 MB](../MagHop-iPadOS.html?screen=video-too-large) offer **Edit draft** to restore the complete selection and caption. For [metadata failure](../MagHop-iPadOS.html?screen=video-private-error) require removal or replacement. Never transmit a fallback. |
| Late relay decision | A [relay mismatch](../MagHop-iPadOS.html?screen=video-relay) pauses only this video. Show the final size, announced limit and **Send directly?** under the poster. **Send directly** consents to wait for a direct path. **Edit draft** restores the selection without sending. If the composer already has content, keep both items and say **Send or clear your current draft first.** |
| Size checks | Enforce **25 MB** across the final message. If [Small is too large](../MagHop-iPadOS.html?screen=video-limit), shorten the clip or remove a file. Show [Send directly?](../MagHop-iPadOS.html?screen=video-direct) when the selected relay’s announced limit is lower. The examples use 256 KB. Warn that MagHop 0.1.0 accepts only 1 MB. |
| Outgoing bubble | [Waiting for path](../MagHop-iPadOS.html?screen=video-waiting) → [sending](../MagHop-iPadOS.html?screen=video-send) → [delivered](../MagHop-iPadOS.html?screen=video-sent). Keep the sender’s poster visible. Follow the normal 24-hour retry and stop rules. |
| Incoming bubble | Show only [size and progress](../MagHop-iPadOS.html?screen=video-receive), including after an [interruption](../MagHop-iPadOS.html?screen=video-interrupted). During [checking](../MagHop-iPadOS.html?screen=video-checking) withhold Play, dimensions, duration and the poster. Make the poster locally only after verification. |
| Message and quote | Fit the whole checked frame in the [bubble](../MagHop-iPadOS.html?screen=video-chat). Keep the caption, reaction and receipt separate. Use the caption for text previews when available, otherwise **Video · 0:18** once duration is known. Notification privacy still applies. |
| Playback | [Play](../MagHop-iPadOS.html?screen=video-inline) starts sound on demand and pauses a playing voice note. Keep one playback session across presentations. Pause on scroll out, app background or lock. Require Play to resume. Never autoplay. |
| Local file | A checked [unsupported format](../MagHop-iPadOS.html?screen=video-unsupported) still offers saving and sharing. Confirm [Remove video](../MagHop-iPadOS.html?screen=video-delete) on this device. Keep the message and caption for a [missing file](../MagHop-iPadOS.html?screen=video-missing). |
| Message info and Shared in chat | [Message info](../MagHop-iPadOS.html?screen=video-info) keeps per-item sizes, total and route together. Use [Media → Videos](../MagHop-iPadOS.html?screen=video-media) to search by caption or filename. Keep filenames out of automatic captions. |

Open the [full-screen player](../MagHop-iPadOS.html?screen=video-player) at the inline position. The [share sheet](../MagHop-iPadOS.html?screen=video-save) offers **Save Video** and **Save to Files**. Ask for permission to add to Photos only at that point. On denial, offer **Save to Files**. Keep the controls clear of the status bar and home indicator, with 44 pt minimum touch targets.

VoiceOver announces state changes and meaningful progress milestones. One example is “Downloading attachment, 1.6 MB of 3.8 MB.” After checking, offer “Play video with sound, 18 seconds.” Label the scrubber with elapsed time and duration. Expose captions only when present. Wrap actions and size text as type grows. Keep transport controls on dark material and skip animations with Reduce Motion.

[Video fixtures](../shared/video-wide.js) and [styles](../shared/video-wide.css) extend the current thread and composer. The prototype simulates system panels, transfer states, playback controls and seeking with a still frame. It never requests camera access, reads real media, encodes, saves or transmits a video.

## Shared in chat

In [Files](../MagHop-iPadOS.html?screen=shared-files), play supported audio directly under its row. Open details with the filename. A single player owns playback and preserves its position across both views. Keep audio files separate from recorded voice notes.

See [incoming signatures](../README.md#incoming-signatures) for the [verification examples](../MagHop-iPadOS.html?screen=invalid). Use **Couldn’t verify message** when the verification data is gone. Keep the text readable. The clock applies only to a pending check.

[Media](../MagHop-iPadOS.html?screen=shared-photos) · [Videos](../MagHop-iPadOS.html?screen=video-media) · [Files](../MagHop-iPadOS.html?screen=shared-files) · [Voice notes](../MagHop-iPadOS.html?screen=shared-voice) · [Links](../MagHop-iPadOS.html?screen=shared-links)

Tap **Shared in chat** in the contact inspector or the compact contact sheet. At 660 pt of available sheet width the four categories move to a sidebar. Narrower sheets use the top selector. Search with Command-F, move between photos with the arrow keys and press Escape to step back. Closing the collection restores focus to its entry. See the [common interaction and privacy rules](../README.md#shared-in-chat).

## Window behavior

Measure the available window in points after system insets. Use the same state and the same selected destination through rotation, tiling and keyboard changes. The breakpoints below are MagHop design choices. They apply to the window, including on an external display.

| Available width | Chats and conversation | Contact details |
| --- | --- | --- |
| 1,100 pt and above | [Landscape](boards/pop-light/chat.png) with a 322 pt list and a flexible conversation | [300 pt trailing inspector](boards/pop-dark/contact.png) on request |
| 780–1,099 pt | [Two columns](boards/glass-light/portrait.png) with at least 460 pt for the conversation | [Dismissible sheet](boards/glass-dark/sheet.png) with the same actions |
| Below 780 pt or accessibility text | [Chats](boards/pop-light/list.png) pushes [one conversation](boards/pop-dark/compact.png). Back restores the list position, search and filter. | Present a sheet, then return focus to the contact name. |

- Keep the selected chat visible when the list collapses. Preserve the message ID and its offset, reply target, draft, attachments, playback and text selection. When expanding, restore the selected row. If details are open, move them between inspector and sheet once. Never show two copies.
- Center the reading area at up to 720 pt of content. Give the conversation and composer 20 pt side margins in a split view and 16 pt in a single column, matching the phone. Measure the layout after any inspector change. Limit bubbles to 490 pt with 20 pt corners and a 5 pt corner at the lower sender edge. Start at 17 pt body text. At large sizes, wrap names, actions, addresses and receipts. The [large text example](boards/pop-light/type.png) shows an enlarged conversation. Test the actual accessibility sizes with Dynamic Type.
- Use 52 pt list avatars in Pop and 44 pt in Glass. Use 44 pt in the conversation header. Only an open direct link earns the green dot and “Connected” under the name. The separate status under Chats opens Connection. Path information belongs in details and Message info.
- Keep the **+** menu for **New chat**, **Add contact** and **Show my code**. Review the decoded LXMF address before saving. Open Settings from the gear beside **+**.

## Chats sync on iPad

Follow the [shared mobile status](../README.md#chats-sync-on-iphone-and-ipad) in every window. Align Settings and **+** with **Chats**. Give the connection button the full width below them, with a 44 pt target, 7 pt dot, 6 pt gap and 14 pt semibold text at default size. Tapping the status always opens **Connection**.

| State | Full label | When space is tight |
| --- | --- | --- |
| [Idle](../MagHop-iPadOS.html?screen=chat) and finished | Connected | Connected |
| [Checking](../MagHop-iPadOS.html?screen=checking) or unknown total | Connected, checking for messages… | Checking for messages… |
| [Receiving](../MagHop-iPadOS.html?screen=offline) | Connected, receiving 0 of 1 | Receiving 0 of 1 |

Use the full label where it fits, including the 322 pt list at default size. On a narrow sidebar or with larger text, keep the green dot and choose the short label by measured width. Keep one line and expose the full label to VoiceOver. Preserve the search field, filters, visible row, active conversation and draft through every phase.

- Use the same [ChatsView](../../Sources/MessengerUI/Views/ChatsView.swift#L148) in the [split sidebar](../../Sources/MessengerUI/Views/MessengerRootView.swift#L541) and [single column](../../Sources/MessengerUI/Views/MessengerRootView.swift#L525). Delay the automatic checking hint by 400 ms. [Pull to refresh](../MagHop-iPadOS.html?screen=refresh), the [refresh button](../../Sources/MessengerUI/Views/ChatsView.swift#L706) and ⌘R give immediate feedback and join an active check. Hide relay controls when Off and disable checks while disconnected.
- With a known total, show actual counts. When the current byte fraction is available, replace the split view’s refresh glyph with a 19 pt progress ring in the same 44 pt target. Keep the ring silent. Crossfade phase text over 150 ms, or switch immediately with Reduce Motion.
- Restore **Connected** and the refresh glyph on completion. Overlay the manual result above the list footer for 2.6 seconds without intercepting taps. The prototype shows **7 new messages in 2 chats** and then **Up to date** on a second check. An empty automatic check ends silently. Keep relay errors and **Try again** separate from the connection label. A transport change takes precedence.

## Navigation and selection

| Example | Implementation |
| --- | --- |
| [Conversation header](../MagHop-iPadOS.html?screen=chat) | Keep the sidebar toggle, 44 pt avatar, name and activity on the leading side. Tap the name or Info for details. Keep Search, Info and More trailing. A narrow thread uses Back in place of the toggle and can move actions into More. |
| [Chats footer](../MagHop-iPadOS.html?screen=portrait) | Pin the 40 pt avatar, public name and **My profile** below the scrolling list. The profile button opens Profile. A separate QR button labeled **Show my code** opens the owner’s card. Keep these reachable with a keyboard and VoiceOver. |
| [Settings](../MagHop-iPadOS.html?screen=profile) | From 740 pt of available window width, use a sheet up to 876 × 728 pt with a 230 pt sidebar, 28 pt colored icon tiles and the selected detail pane. Start with Profile. Below 740 pt use a stack in the same sheet. Preserve selection and edits across resizing. |
| [New chat](../MagHop-iPadOS.html?screen=new) | Use a single title and a leading × labeled **Close**. Keep **Show my code** leading and **Add contact** trailing in the bottom bar, above the keyboard. Dismissal restores focus to the opener. |
| [Selected conversation](boards/glass-dark/chat.png) and **All** or **Unread** | Use solid blue in both appearances. Glass uses `#145BBC` in Light and `#22559C` in Dark. Pop uses `#0A32E5` in both. Reserve Glass Dark `#80AEFF` for foreground accents such as links. Use white text and the selected accessibility trait. Reserve translucent fills for controls and hover. |

The [SwiftUI example](MagHopPadKit.swift) demonstrates layout, selection, adaptive sync labels and refresh progress. Supply the actual phase, counts, result overlay and recovery actions from the host. Wire the full header actions, footer, Settings and New chat using the linked boards.

## Server setup

Follow the [native setup layout](../Implementation-review-2026-12-22.md#setup-and-connection) where earlier boards differ. On regular-width iPad, center the setup panel for **Choose a connection**, the custom server form and radio setup. Keep the existing name, restore and import layouts. Stack the fields at compact widths or accessibility text sizes.

After the public name step show [Choose a connection](../MagHop-iPadOS.html?screen=server-choice) when the device has no saved route. Preselect **Prometheus One** at `1.maghop.app:4242`. Keep **If you’re not sure, use Prometheus One.** Make the whole row selectable. Only **Connect** starts the default server. Use **Continue** for the custom form or [LoRa radio](../radio/index.html?device=ipad&screen=first-radio). Save only on Connect. Preserve field values and selection through Back and resizing.

[Connect to a server](../MagHop-iPadOS.html?screen=setup) places the address beside a **132 pt Port field** with room for Clear. **Name (optional)** spans the next row. Only the editable port starts filled, with 4242. The address placeholder `node.example` cannot be selected as a server. Back keeps the draft.

For a local address, show **For this local server, join the same network.** inline during setup, Add server and Edit server. Once validation passes, **Connect** starts the connection immediately. Let iPadOS handle any permission request. Show **Connection** while connecting, then open **Chats** automatically on success. On failure keep **Connection** visible with recovery actions. The prototype’s shortcut to empty Chats illustrates a successful result.

**MH-032 · First setup.** [Server unreachable](../MagHop-iPadOS.html?screen=setup-unreachable) and [Local access off](../MagHop-iPadOS.html?screen=setup-denied) both end with a quiet **Open chats** below the recovery actions. Keep 44 pt targets or larger, wrap text and scroll the sheet as a unit. Open the empty Chats list with **Disconnected** and preserve any scheduled retries. Tap that status to see the same server with Close and two recovery actions. An ordinary timeout allows **Try again** and **Edit server** with all values retained.

**Profile in this version.** Follow the [regular layout](../MagHop-iPadOS.html?screen=profile) with **Sharing** below the status panel. In a [narrow window](../MagHop-iPadOS.html?screen=profile&layout=compact) keep one column, with status privacy and photo visibility directly after the relevant fields. Retain the same values through resizing.

If iPadOS reports that access was denied, keep the address, port and name. Show **Local access off** with **Open Settings** and **Choose another server**. Recheck when the app returns to the foreground. A timeout alone does not establish a denial. Follow the [shared validation and permission rules](../README.md#server-setup).

### First radio setup · MH-033

Use the same centered setup panel through the [method choice](../radio/index.html?device=ipad&screen=first-method), manual settings and review. **LoRa radio** reads **Use an RNode over Bluetooth or Wi-Fi.** Only this selection reveals **Large files may not send. Offline delivery needs a server.** Arrow keys change selection only. Back restores the draft. With [radio unavailable](../MagHop-iPadOS.html?screen=server-choice&radio=0), keep **Choose a server** and its two options.

After deleting an identity, restoring or importing, check the routes kept on this device. The backup and imported key supply no connection settings. Try [a retained radio](../MagHop-iPadOS.html?screen=onboarding-restored&retained=radio), [one server](../MagHop-iPadOS.html?screen=onboarding-imported&retained=server) or [both](../MagHop-iPadOS.html?screen=onboarding&retained=both). Continue from the name to Connection without asking again. With [neither](../MagHop-iPadOS.html?screen=onboarding&retained=none), show the choice.

A first radio alone ends on the short result below. With [both routes saved](../radio/index.html?device=ipad&screen=first-both), finish on the full Connection sheet showing each route’s state even if the first server failed.

- [Connected](../radio/index.html?device=ipad&screen=first-connected) and [Listen only](../radio/index.html?device=ipad&screen=first-listen) both allow **Open chats**. Explain that a lone receive-only radio cannot send.
- A [failed attempt](../radio/index.html?device=ipad&screen=first-failed) offers the specific recovery action, **Choose a server**, then **Open chats**. Keep the radio draft. Avoid repeated setup once Chats opens.
- [No saved TCP server](../radio/index.html?device=ipad&screen=no-servers) shows **None saved**. Open [TCP servers](../radio/index.html?device=ipad&screen=empty-servers) in the same sheet with a leading title, Back and **Add server**. Remove the [last server](../radio/index.html?device=ipad&screen=remove-last) only with a saved radio. Explain how its actual state affects sending. Confirm [removing the only radio](../radio/index.html?device=ipad&screen=remove-only-radio) before showing [Add radio and Add server](../radio/index.html?device=ipad&screen=no-routes). Keep chats and contacts.

### TCP servers and a Bluetooth radio

[First radio attempt](../radio/index.html?device=ipad&screen=first-connecting) · [Both attempts failed](../radio/index.html?device=ipad&screen=both-failed) · [Radio working after TCP failure](../radio/index.html?device=ipad&screen=first-both)

Follow the [combined status rules](../README.md#tcp-servers-and-a-bluetooth-radio). With no usable route, the first radio attempt reads **Connecting** in Chats and **Connecting to radio…** in Connection. Reserve **Reconnecting** for recovery after a link drops. If both attempts fail, show **Disconnected** with a separate gray note below each failed route. Keep **Connected** when either route works.

For the first release, use [manual Radio settings](../radio/index.html?device=ipad&screen=setup) for **Bandwidth**, **Spreading factor** and **Coding rate**, then [Review your radio](../radio/index.html?device=ipad&screen=review). Named [LoRa presets](../README.md#lora-profiles) in earlier examples are for a future release. A radio may be the only saved route. If that radio can only receive, show [Listen only](../radio/README.md#frequency-and-power) instead of Connected.

[Both connected](../MagHop-iPadOS.html?screen=connection-radio) · [Add radio](../MagHop-iPadOS.html?screen=radio-add) · [Reconnect](../MagHop-iPadOS.html?screen=radio-down) · [Radio only](../MagHop-iPadOS.html?screen=radio-only)

Open **Connection** from the status under Chats or from Settings. With saved servers, keep the status, **Last announce** and **Announce now** above one card. With none saved, use a leading title and keep **Open chats** at the bottom. Open **TCP servers** for the saved list. Open **RNode Alba** to edit the radio settings or disconnect the radio. Display the active spreading factor, for example **Bluetooth LE · SF9**. Keep **Offline delivery**, peer search and the activity log in the same sheet.

- After first server setup show **Add radio**. Request Bluetooth access only after the user chooses Bluetooth LE. Cancel discards the draft. Connect and Apply leave the TCP list, sessions and retry deadlines intact.
- For an unknown disconnection, choose **Reconnect** to retry only that radio. Show **Reconnecting…** on the radio row until the interface is ready. When the cause is known, show the [radio explanation and action](../radio/README.md#radio-problems). With radio alone, select **TCP servers**, choose a saved server and tap **Connect**. The bulk actions in **TCP servers** affect only those servers.
- Keep Chats **Connected** whenever any route can send, even with no peers. In the example, Nina Vale was heard on both routes. She appears once among four destinations and remains searchable when only the radio works. Keep individual server counts and preserve the relay choice. Offline delivery requires a connected server.
- In compact windows, let the sheet scroll and keep the route actions at least 44 pt high. Preserve the radio draft and selected server on resize. Escape returns one step. Restore focus to the originating row. VoiceOver reads the name, transport, status and action together and announces each change once.

See the [shared rules](../README.md#tcp-servers-and-a-bluetooth-radio) and compare [Pop Light](boards/pop-light/connection-radio.png), [Pop Dark](boards/pop-dark/connection-radio.png), [Glass Light](boards/glass-light/connection-radio.png) and [Glass Dark](boards/glass-dark/connection-radio.png).

### Server display order

Keep **Add server** at the end of the inline list in [TCP-only Connection](../MagHop-iPadOS.html?screen=connection). In the [combined design](../MagHop-iPadOS.html?screen=connection-radio), tap **TCP servers** to reach that list. Keep the radio outside the reorder gesture. In either list, hold any server row for 350 ms when two or more are saved. A tap opens details. Allow scrolling before the hold completes. Briefly compress the row, then [lift it](../MagHop-iPadOS.html?screen=server-order) with a shadow and handle. Show an insertion line and animate neighboring rows. Release saves immediately. Escape or cancellation restores the previous order. Keep the gesture in the list without a separate edit screen.

Count the one-time hint as seen only after it finishes playing. With Reduce Motion, skip the hint and keep it eligible for later. The outlined row jumps between insertion positions as the finger or pointer crosses them.

Offer **Move up** and **Move down** by secondary click and as VoiceOver actions. Keep focus on the row and announce its new position. Share the [local UUID display order](../README.md#server-display-order) between panes and windows. Keep the selected and primary servers, active connections and retry deadlines unchanged.

### Offline delivery

Keep the existing navigation. The footer on earlier boards illustrates destinations only. In **Details**, show **Last successful check** and **Last deposit** for the selected relay. Keep the option label in the regular foreground. Use the [themed accent](../Implementation-review-2026-12-22.md#switches-and-selections) for the selected checkmark and the information note, and `switchOn` for the enabled track with a white thumb.

- [Automatic](../MagHop-iPadOS.html?screen=relay) starts with **Prefer MagHop inboxes** on. Show the switch only here. Select **MagHop inbox** when eligible and show its full propagation address `68adfe8c7327a97e2db941af5e0a128c` in details. Use ordinary ranking if it is unavailable or the switch is off.
- [Another relay in use](../MagHop-iPadOS.html?screen=relay-fallback) keeps Automatic and the preference on. Show the actual relay at the top. Under the switch, say “MagHop is using another relay for now. It will switch to the MagHop inbox when it’s available.” Remove the hint when the preferred inbox takes over or the preference is turned off.
- [Manual](../MagHop-iPadOS.html?screen=relay-manual) uses only the confirmed relay.
- [Off](../MagHop-iPadOS.html?screen=relay-off) forgets the manual relay. The next Manual selection opens the picker. Stop new deposits and all relay checks, including previous-relay collection. If a handoff completed, wait for that relay’s answer. Resume other pending sends directly and clear stale relay warnings. Already stored messages stay on the relay.

Follow the [shared relay rules](../README.md#choosing-an-offline-relay--rm-060) in every window.

## Jump to latest message

| Preview | Pop Light | Pop Dark | Glass Light | Glass Dark |
| --- | --- | --- | --- | --- |
| [Split view](../MagHop-iPadOS.html?screen=jump-latest) | [Light](boards/pop-light/jump-latest.png) | [Dark](boards/pop-dark/jump-latest.png) | [Light](boards/glass-light/jump-latest.png) | [Dark](boards/glass-dark/jump-latest.png) |
| [Docked keyboard](../MagHop-iPadOS.html?screen=jump-keyboard) | [Light](boards/pop-light/jump-keyboard.png) | [Dark](boards/pop-dark/jump-keyboard.png) | [Light](boards/glass-light/jump-keyboard.png) | [Dark](boards/glass-dark/jump-keyboard.png) |
| [Compact chat](../MagHop-iPadOS.html?screen=jump-compact) | [Light](boards/pop-light/jump-compact.png) | [Dark](boards/pop-dark/jump-compact.png) | [Light](boards/glass-light/jump-compact.png) | [Dark](boards/glass-dark/jump-compact.png) |

All three previews open on the same incoming message. Tap the down chevron to return to the last voice note. In [Conversation](../MagHop-iPadOS.html?screen=chat), scroll up to reveal the control again.

- Center the 44 pt circle over the actual Send or microphone button, 8 pt above the entire composer including a quote or tray. Use the chat column for positioning. Recalculate after resizing, keyboard or inspector changes. Keep the 720 pt reading width and leave the list and details pane in place.
- Use the [shared visibility and motion rules](../README.md#jump-to-latest-message). Reveal at 88 pt above the end, hide within 44 pt or when the whole thread fits, and retain the prior visibility in between. The circle floats without reserving any reading space.
- Keep the opening unread divider, first-new action and **Back to reply** independent. Preserve the draft, selection and keyboard. A drag interrupts the 280 ms ease-out. With Reduce Motion, jump immediately. Announce **Jump to latest message** in VoiceOver. Move focus to the newest message unless the editor retains it.

## Touch, pointer and keyboard

| Task | Touch or pointer | Hardware keyboard |
| --- | --- | --- |
| New chat | Tap + and choose New chat | ⌘N |
| Search | Search chats or use the magnifier in a thread | ⇧⌘F for Chats, ⌘F for this thread or active peers in Connection and Server details |
| Contact | Tap the contact name or Info | ⌘I |
| Refresh | While connected in Automatic or Manual, pull from the top of Chats or use the split view’s refresh button | ⌘R |
| Focused server | Hold and drag, or secondary-click to move one position | ⌥↑ / ⌥↓ |
| Jump to latest message | Tap the circle above Send | Focus the button and press Space or Return |
| Message actions | Hold or secondary-click a bubble. Swipe right to reply. | Shift-F10 on a focused message |
| Attach | Tap the paperclip, drop or paste into review | ⇧⌘A |
| Write | Tap Send after reviewing the draft | Return adds a line, ⌘Return sends |
| Settings | Tap the gear | ⌘, |
| Dismiss | Use Back, Done or Close | Escape dismisses the active layer |

- Favor vertical scrolling until the horizontal gesture is deliberate. Reveal the reply arrow and arm at 54 pt of horizontal finger travel on both iPad and iPhone. Give one light haptic on arming. Commit on release. Reverse below 54 pt or cancel to keep the draft unchanged. Measure finger travel independently of bubble travel. The pull-to-refresh gesture keeps its own threshold. Keep Reply in the menu and VoiceOver actions. Follow [Apple’s gesture guidance](https://developer.apple.com/design/human-interface-guidelines/gestures).
- Keep the composer above the [docked keyboard](boards/glass-dark/keyboard.png). With a floating keyboard, reveal the insertion point without shifting the whole window. Preserve the current reading anchor while the user is away from the latest message. Let the system handle input methods, dictation and shortcuts. The browser’s sample keyboard demonstrates placement and editing.
- Keep 44 × 44 pt hit areas, including close controls, playback speed, reactions, receipt details and small icons. Let pointer hover reveal shortcuts without making any essential action hover-only. Keep focus visible. In a modal sheet, contain keyboard focus and restore it to the originating control when dismissed.
- Group each chat name, direct-link state, unread count and preview for VoiceOver. Read message direction, body, time and receipt once. Provide Reply, Copy where safe and Message info as custom actions. Announce the end of a refresh once. Avoid reading every item in a batch. Respect Reduce Motion, Reduce Transparency and Increase Contrast. Reserve glass for navigation and controls following [Apple’s material guidance](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass).

## Product rules to keep

Open at the [first unread](boards/pop-light/unread.png). Preserve arrival order across batches and sort by send time only within one newly received batch. Keep the visible anchor when older messages arrive. Never insert an attachment filename as a photo caption. Fit the full image and preserve its aspect ratio. Keep voice playback compact with speed, duration and transcription. Ordinary audio files retain their file actions.

Delivery to a relay and delivery to the destination stay distinct. Keep retry deadlines and failed-message actions from the phone design. A report needs review before submission. A failed signature stays hidden until the user chooses **Show message**. App Lock covers every window and the app switcher. Use the available biometric name on the device and retain a PIN fallback.

Device backups and encrypted identity exports are separate. A new installation excludes chats by default. Preserve existing choices on upgrade. Confirm [turning inclusion off](boards/pop-dark/excludeChats.png), and keep the previous state on Cancel. Follow [RM-089](../README.md#chats-in-device-backups--rm-089) for the contents and failure handling. Restoring an identity does not establish synchronized history between devices.

## Implementation and checks

Use [MagHopPadKit.swift](MagHopPadKit.swift) alongside [MagHopDesignSystem.swift](../kit/MagHopDesignSystem.swift) with `.magHopAppearance()` at the root. The iPadOS 26 sample illustrates selection, layout, draft bindings, scroll anchors and accessibility actions. Wire the host’s existing store, media, validation and network services. Keep the host responsible for queuing, retention and failure handling. Only clear a draft after the enqueue callback succeeds.

For responsive scrolling, page history by stable ID, decode thumbnails at display size off the main actor and cancel obsolete work. Coalesce transfer updates and keep playback ticks local to the visible player. Profile fast scrolling and keyboard rotation on hardware. Check 779/780 and 1,099/1,100 pt while the inspector is open. Verify both themes, all text sizes, VoiceOver focus, a floating keyboard and a hardware keyboard before release.

The [gallery](Boards.html) contains 180 screens and 720 PNGs under `boards/{pop,glass}-{light,dark}/`. The reference sizes are 1,194 × 834, 834 × 1,194 and 510 × 744. The **screen**, **theme**, **scheme** and **layout** query parameters allow [direct review](../MagHop-iPadOS.html?screen=contact&theme=glass&scheme=dark&layout=portrait). Use `board=1` at the appropriate viewport to omit the frame and reference controls.

The prototype keeps changes in memory. Scanning, identity operations, camera and microphone access, permissions, transfers and reports use samples. Dropped files select fixtures. The demo never sends messages. Use sample values only. These files are a design handoff and do not add a target to the app.
