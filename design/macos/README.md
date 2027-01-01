# MagHop for Mac

[Interactive prototype](../MagHop-macOS.html) · [Screen gallery](Boards.html) · [Desktop design system](Boards.html#system) · [SwiftUI reference](MagHopMacKit.swift) · [iOS specifications](../README.md)

This is the proposed desktop experience for macOS 26. Keep the product’s one-to-one messaging model, network behavior and privacy choices. Keep one primary window, a collapsible conversation list, one selected thread and an optional trailing inspector. Settings has its own window. The Mac app uses a local identity. There is no paired-device sign-in or synchronized chat history in this proposal.

[Implementation decisions · December 22](../Implementation-review-2026-12-22.md) · [Native Settings components](#native-settings-components) · [Mac interaction review](Mac-interaction-review-2026-12-21.md) · [Compare the installed build with the Mac design](UI-review.html) · [Read the findings and acceptance checks](UI-review-2026-12-21.md)

## Try it

1. Open `design/MagHop-macOS.html` in a browser. Use the center title to search the screen library. The arrows step through states. The header above the wallpaper belongs to the design reference. The expansion button hides it and Esc brings it back.
2. Start in [Chats](../MagHop-macOS.html?screen=chat). Drag the divider, open Maya’s details, play the voice note and click **Transcribe**. Type a draft, switch chats and return. Secondary-click the photo to reply or react. Use the paperclip or paste an image to review example attachments.
3. Try [first run](../MagHop-macOS.html?screen=onboarding). Enter a public name, then [choose a connection](../MagHop-macOS.html?screen=server-choice). Try **Connect** with Prometheus One or choose **Custom server** and **Continue**. For a [local network example](../MagHop-macOS.html?screen=lan), type `node.local` and name it **Home**. Back keeps the choice and draft.
4. Open [Appearance](../MagHop-macOS.html?screen=appearance) and switch themes and schemes independently. Try [the narrow window](../MagHop-macOS.html?screen=compact) and [Glass with details](../MagHop-macOS.html?screen=contact&theme=glass&scheme=dark).
5. Choose [Connection](../MagHop-macOS.html?screen=connection-radio), inspect a paused server and try a different relay. Filter [Activity log](../MagHop-macOS.html?screen=activity) by **Contacts only**, search for Maya and review a sample export.

## Jump to latest message

[Try the jump](../MagHop-macOS.html?screen=jump-latest) · [Pop Light](boards/pop-light/jump-latest.png) · [Pop Dark](boards/pop-dark/jump-latest.png) · [Glass Light](boards/glass-light/jump-latest.png) · [Glass Dark](boards/glass-dark/jump-latest.png)

Scroll up in [Conversation](../MagHop-macOS.html?screen=chat). The down chevron appears even with no new arrivals. It takes the reader to the last edge below receipts and transfer cards. Keep the existing first-unread position on opening, the new-message count for the first pending arrival and **Back to reply** for a saved quote.

- Align the 32 pt circle over the center of **Send**, 8 pt above the entire composer including reply and attachment previews. Follow the centered reading column through divider changes, resizing and inspector visibility. Float it without shifting the thread. Use a neutral outlined surface and a cobalt or lime symbol in Pop. Use a bordered material with an opaque fallback in Glass.
- Follow the [shared visibility and motion rules](../README.md#jump-to-latest-message). Show at 88 pt from the bottom and hide within 44 pt. Keep the current visibility in between and hide when the thread fits. Ease out for 280 ms. Stop on wheel, trackpad or keyboard input. Move immediately with Reduce Motion.
- Use **Jump to latest message** for the tooltip and VoiceOver label. Support a click, or Return and Space while the button has focus. Preserve the draft, text selection and editing focus. Otherwise move accessibility focus to the latest message. Leave text navigation keys, including Command-Down, to the editor.

## Saved contacts

[Contacts](../MagHop-macOS.html?screen=contacts) · [Namesakes](../MagHop-macOS.html?screen=contacts-search) · [Contact details](../MagHop-macOS.html?screen=contacts-detail) · [Blocked](../MagHop-macOS.html?screen=contacts-blocked) · [No results](../MagHop-macOS.html?screen=contacts-none) · [No contacts yet](../MagHop-macOS.html?screen=contacts-empty)

From [Chats](../MagHop-macOS.html?screen=chat), open **Contacts** beside **All** and **Unread** without changing either filter. Place a 17 pt address book symbol and **Contacts** before refresh. At narrow sidebar widths keep the symbol and tooltip. Open a panel with native window controls. Keep the existing chat, draft and read position intact. Keep this action available in [empty Chats](../MagHop-macOS.html?screen=empty).

- Include every saved LXMF destination for this identity, even with no conversation or connection. Group by saved name using the current locale. Put names without a leading letter and unnamed contacts under **#** at the end, including in search results. Use the full address as the key. Never add people from an announce or request access to the system address book.
- **Name or address** matches local names and any part of the full address. Preserve short addresses for namesakes even when a query leaves only one visible. **Clear search** restores the whole list. When there are no contacts, offer **Add contact** directly.
- A row opens **Contact details**. Tap the full address to copy. **Message** opens that exact chat. **Add contact** reuses the existing review and returns to Contacts after **Save contact**. No message goes out and no thread is created on save.
- Keep saved blocked addresses visible with initials, the short address and **Blocked**. Omit their photo, status, connection and Message. **Unblock…** requires confirmation and leaves the user in details. Cancel keeps the restriction.
- In the directory use ⌘F or Tab for **Search contacts**, ↓ to enter results and ↑ from the first row to return. Return opens a focused row. Escape dismisses the confirmation, goes back to the row at its original offset, clears a query, then closes the directory and restores focus. Announce the result count once after typing pauses. VoiceOver reads the name, block state or visible note and final address digits as a single button.

### Share and remove a contact

[Quick actions](../MagHop-macOS.html?screen=contacts-menu) · [Share contact](../MagHop-macOS.html?screen=contacts-share) · [Send to Maya](../MagHop-macOS.html?screen=contacts-recipient) · [Sent](../MagHop-macOS.html?screen=contacts-sent) · [Received](../MagHop-macOS.html?screen=contacts-received) · [Review](../MagHop-macOS.html?screen=contacts-review) · [Confirm removal](../MagHop-macOS.html?screen=contacts-remove) · [Removed](../MagHop-macOS.html?screen=contacts-removed)

Secondary-click a contact in the directory or search results. Shift F10 on a focused result opens the same menu. Use ↑ and ↓ to choose an action and Escape to dismiss. Offer equivalent VoiceOver actions. In [saved details](../MagHop-macOS.html?screen=contacts-detail) and the [chat inspector](../MagHop-macOS.html?screen=contact), place **Share contact** below **Offline delivery**, followed by a separate red **Remove from Contacts** row. Keep sharing out of blocked profiles and retain removal.

**Send.** Keep **Cancel** in the footer. Escape or a click outside also dismisses the panel. Keep window controls on the parent window only. Keep the footer pinned, and preserve the search through resizing. Avoid a system share sheet or file picker. Preview exactly what the recipient gets. Send only the full LXMF address and optional public name. Maya Chen previews as Juniper. For an address with no known public name show **LXMF contact** and send the address alone. Keep initials local to the card. Exclude private labels, status, photos and verification history. Search saved recipients by name or address. Exclude the subject, this identity and blocked addresses. The first Tab focuses search. Select one eligible recipient, then confirm with **Send** or ⌘Return. Disambiguate identical names using address endings. Keep existing drafts. The card uses the ordinary delivery states in the recipient’s conversation.

**Receive.** The example switches to Maya’s perspective. Follow the [shared rules](../README.md#sharing-and-removing-saved-contacts) for **This is your address**, **Contact details hidden**, unhyphenated addresses and reporting. On a delayed card, only the timing line opens **Message info** directly. **Add contact** opens a review with the sender, full copyable address and optional local name. **Save contact** returns to the same message and changes matching cards to **View contact**. Match the full address. Preserve existing labels, blocks and trust decisions. A shared card never verifies or saves a contact automatically. VoiceOver reads the sender, public name, last address digits and available action.

**Remove.** Identify the selected contact in the alert and include the address ending for a namesake. Focus **Cancel** first. After confirmation remove only this identity’s local entry. Keep chat history, drafts, shared cards and any block. Stop future contacts-only updates. Restore the query and list position or keep the open chat. Announce success once. The removed example holds the brief confirmation for inspection.

## Search active peers · after 0.3.0

[Empty field](../MagHop-macOS.html?screen=peer-search-empty) · [Two matches](../MagHop-macOS.html?screen=peer-search-matches) · [One server](../MagHop-macOS.html?screen=peer-search-one) · [No match](../MagHop-macOS.html?screen=peer-search-none) · [Quiet network](../MagHop-macOS.html?screen=peer-search-zero) · [Disconnected](../MagHop-macOS.html?screen=peer-search-offline)

Reuse the New chat field with **Name or address** above **Active peers** as soon as the list has one person. In Connection, combine the last 30 minutes from connected servers and the ready radio by full LXMF address. In Server details, use only that server. Keep each query separate. A quiet connection shows **No active peers**. Going offline shows **Disconnected** with **Connect** immediately below it. Omit the field on initial empty and offline screens. If the last result expires while typing, keep the query, focus and keyboard.

Filter on this device. Match the saved name, announced name or any part of the full address. Try **Juniper** to find Maya Chen. **Nina** returns two namesakes. Keep both short addresses even when an address fragment narrows the list to one person. Update **Active peers · 2 of 34** as observations change. Preserve the field, list anchor and selected address during live updates. Open the existing peer actions and return to the same result on dismissal.

Reserve a 32 pt line directly under the status in [Connection](../MagHop-macOS.html?screen=connection). This line shows the server count when connected, [**Connect** when disconnected](../MagHop-macOS.html?screen=peer-search-offline), or [**Retry now** and the next attempt time](../MagHop-macOS.html?screen=connection-retry) during a protective pause. Leave **Done** in the footer. While connected, keep **Disconnect all** there too. If only one of several servers is paused, leave the aggregate status connected and explain the pause in [that server’s details](../MagHop-macOS.html?screen=retry).

Do not insert a notice above the search field when the state changes. Keep the field, its caret, keyboard focus and the first visible result anchored. At larger sizes, reserve the height of the tallest wrapped version of the status line for the current width and type size. Keep the full explanation in Server details.

[**Search in New chat**](../MagHop-macOS.html?screen=new-from-peers) repeats the query across local history. Try **Robin** to find Robin Ellis outside the window. A complete address offers **Review in New chat**. Show the full address for review. Only **Message** opens the composer. Respect existing blocks and never send a message or save a contact from a search.

Open New chat as the next step in the same window. Offer **Back** beside the window controls with the accessible label **Back to Connection** or **Back to Server details**. Back, Escape or closing New chat restores the source, original query, scroll offset, keyboard focus and text selection. Editing the broader search leaves the previous query intact. Opening a conversation ends the search. A standalone New chat has no Back control.

| Hardware keyboard | Behavior |
| --- | --- |
| ⌘F or Tab | Focus **Search active peers** in this window. ⌘F selects the current text. |
| ↓, ↑ | Move from the field to the first result and through matches. ↑ from the first returns to the field. Keep text editing shortcuts and input method composition intact. |
| Return | Open actions for the focused result. With focus in the field, use the first match. |
| Escape | Dismiss one popover step first. Then clear the query and keep focus. Escape in an empty field ends search and leaves the window open. The next Escape follows ordinary dismissal. |

VoiceOver labels the field **Search active peers**. Speak **2 matches among 34 active peers.** once after 400 ms without editing. Avoid repeating the count on each live announcement. Preserve the full selection by address even if the row expires. Return to the heading if the selected address has gone.

## Active peers · 0.3.0

[Server](../MagHop-macOS.html?screen=peer-server) · [Connection](../MagHop-macOS.html?screen=connection) · [Pressed](../MagHop-macOS.html?screen=peer-pressed) · [Keyboard focus](../MagHop-macOS.html?screen=peer-focused)

**Personal status in Active peers.** In both lists and filtered results, place an available [status](../README.md#personal-status-rm-063) under the name. Keep the source label in the expanded view only. Keep the network time trailing, beside the name. Retain the address or matched alias on its own line. At standard sizes truncate only the note. Let it wrap at larger sizes and show it in full in the existing popover, above the source and **Last heard**. Keep the original row if the note is missing, blocked, expired or revoked. Search excludes status text. Compare the [two namesakes](../MagHop-macOS.html?screen=peer-search-matches) by full destination.

Click the row or use a secondary click to open a popover anchored to that person. Use the same actions and order from either list. Give the entire 44 pt row a single target with an avatar, name, last-heard time and trailing chevron. Show **In contacts** with a checked person for saved addresses and **Blocked** with a slash for blocked ones. Keep both meanings in the accessibility label when space is tight. Highlight the row during a press and while its popover is open. Use a separate accent outline for keyboard focus. Include the 30-minute boundary, then age the row out. Show a short address for unnamed and same-name rows. Blocked status takes priority over a saved badge. Keep the 30-minute threshold independent of direct-link status.

| Peer | Actions |
| --- | --- |
| [New](../MagHop-macOS.html?screen=peer-new) | **Message** opens the conversation with **Add contact** available. **Add contact** goes to review. |
| [Saved](../MagHop-macOS.html?screen=peer-saved) | **Message** or **Contact details** for this exact address. Reuse the contact inspector. |
| [Blocked](../MagHop-macOS.html?screen=peer-blocked) | Only **Unblock…**. [Confirm](../MagHop-macOS.html?screen=peer-unblock) with **Unblock Kai Brooks?**, the full address, **You’ll be able to exchange messages and calls again.** and **Cancel** first. After **Unblock**, restore the person without starting a chat. |
| [Unnamed](../MagHop-macOS.html?screen=peer-unnamed) | Show **Unnamed** and a short address in the row. **Message** or **Add contact** still work. Leave the local name blank in review. |

Keep **Last heard 5 min ago**, the full selectable **LXMF address** and **Names and photos aren’t verified. Check the address.** visible before choosing. Use the address as the selection key. A live reorder, a duplicate name or an expired row must never retarget the popover. Detach it if the row disappears. [After disconnection](../MagHop-macOS.html?screen=peer-stale), retain the last observation, allow local edits and show **Messages will wait for a connection.** Keep a sent message queued if all routes are disconnected. If the window cannot fit the popover beside the row, keep all actions in the same window and allow the content to scroll.

[Review contact](../MagHop-macOS.html?screen=peer-review) shows an editable **Contact name**. Prefill only a real name and disable **Save contact** while it is blank. Explain **Saved on this device. They won’t be notified.** Save locally and restore the originating list, reading position and focus. [Contact saved](../MagHop-macOS.html?screen=peer-added) offers **Message** without changing screens automatically.

Use Tab and Shift-Tab for controls, ↑ and ↓ between rows, Return or Space to open, and Shift-F10 for the same actions. Escape cancels the top step. Restore focus by address, falling back to the section heading if that address has left. Use the screen heading if disconnection removes the section. VoiceOver groups each row, for example “Maya Chen, Status, On a hike 🏔️, In contacts, Last heard 11 min ago, Address ending in 4 6 7 0, button.” Hint “Show actions.” Offer the same eligible actions directly. In the popover read the full address in groups, preserve the unbroken value for copying, then read the warning and actions. Speak **Contact saved** once. Leave live sorting silent.

## Personal status

### Public status · MH-030

**After 1.1.0.** Only a [new identity](../MagHop-macOS.html?screen=onboarding) starts with **Hello! I’m using MagHop** and **Everyone**. Explain that both the name and status are public in one wrapping paragraph before Continue and the first announce. The [restored](../MagHop-macOS.html?screen=onboarding-restored) and [imported](../MagHop-macOS.html?screen=onboarding-imported) examples ask for the public name only. They start without a note. Retain any saved preference, otherwise use **My Contacts** for a future note. An [existing user](../MagHop-macOS.html?screen=status-private) keeps their status and audience.

In [Profile](../MagHop-macOS.html?screen=profile), the footer always describes the saved text’s actual audience or the absence of a status. Keep the photo preference independent. Open [Personal status](../MagHop-macOS.html?screen=status-edit) from the text row. Put the current audience directly below the field and the public warning immediately below that row, before **Save**. Keep the action buttons in the Settings sheet footer. Tab moves between controls, arrow keys change the selected audience and Escape cancels the current sheet.

Compare the footer for [Everyone](../MagHop-macOS.html?screen=profile), [My Contacts](../MagHop-macOS.html?screen=status-private), [Everyone I chat with](../MagHop-macOS.html?screen=status-chats), [Nobody](../MagHop-macOS.html?screen=status-nobody) and [no status](../MagHop-macOS.html?screen=status-empty). When there is no text, show **Set a status** and retain the audience for the next note. VoiceOver includes the old status timing in the **Save** description only while the notice is visible.

[Status privacy](../MagHop-macOS.html?screen=status-privacy) lists **Everyone** first with a globe. Anyone on the network can read it without encryption, including servers and people without MagHop. **My Contacts** and **Everyone I chat with** share end-to-end encrypted updates with eligible recipients. **Nobody** keeps the note on this device. **Done** returns to the editor. **Save** commits both changes together. **Cancel** in the editor discards both.

[Clear](../MagHop-macOS.html?screen=status-clear) empties the draft and keeps the selected audience. For an edit, removal or narrower audience affecting a public status, explain that the previous note can remain visible in MagHop for up to 24 hours and longer elsewhere. Its replacement or removal goes out with the next announce, within 15 minutes. Keep this timing out of the recipient’s contact view.

When identical public and private copies are current, show the note once with a globe and [**Public**](../MagHop-macOS.html?screen=contact-public). Keep source labels out of Active peers rows. The [status editor](../shared/status-wide.js) and [adaptive styles](../shared/status-wide.css) are shared by both larger layouts.

### Reading a status

In the [inspector](../MagHop-macOS.html?screen=contact) or narrow overlay, center the full note directly below the name. Leave 6 pt before the secondary line. A lock with **Shared privately** or a globe with **Public** identifies the source. Keep the contact’s network activity separate. Let both labels wrap. VoiceOver reads the name, note, source and reachability in that order. Omit the receipt and announcement time from the note and speech.

Compare [Maya’s private status](boards/pop-light/contact.png) with [Sofia’s public status](boards/glass-dark/contact-public.png). Use the full destination to match an accepted note. Drop its text, source, divider and spacing on expiry, revocation or block. Only public notes expire after 24 hours. An absent status leaves the original network line. Retain the conversation header and Chats preview.

In [New chat](../MagHop-macOS.html?screen=new) and [Add contact](../MagHop-macOS.html?screen=add), show the note under the name, followed by the compact address and activity. Search names and addresses only. In **New chat**, show elapsed time since the last announce or incoming message, such as **45 min ago**. Use **Not heard yet** when unknown. Keep the two-hour **Active** label in the conversation header and contact details. If grouping peers by activity, use the 30-minute threshold only for the section boundary. See [Personal status](../README.md#personal-status-rm-063) for validation and privacy. The HTML references share [one profile component](../shared/contact-status.js) and its [styles](../shared/contact-status.css). Include [ContactStatusHeader.swift](../shared/ContactStatusHeader.swift) with the SwiftUI example.

## Shared in chat

In [Files](../MagHop-macOS.html?screen=shared-files), play supported audio directly under its row. Open details with the filename. A single player owns playback and preserves its position across both views. Keep audio files separate from recorded voice notes.

See [incoming signatures](../README.md#incoming-signatures) for the [verification examples](../MagHop-macOS.html?screen=invalid). Use **Couldn’t verify message** when the verification data is gone. Keep the text readable. The clock applies only to a pending check.

[Media](../MagHop-macOS.html?screen=shared-photos) · [Videos](../MagHop-macOS.html?screen=video-media) · [Files](../MagHop-macOS.html?screen=shared-files) · [Voice notes](../MagHop-macOS.html?screen=shared-voice) · [Links](../MagHop-macOS.html?screen=shared-links)

Open **Shared in chat** from the contact inspector. The sheet keeps the conversation selected. At 660 pt of available sheet width the four categories move to a sidebar. Narrower sheets use the top selector. Search with Command-F, move between photos with the arrow keys and press Escape to step back. Closing the collection restores focus to its entry. See the [common interaction and privacy rules](../README.md#shared-in-chat).

## Gallery

The gallery has 159 named states and 636 PNGs. Select a thumbnail for the corresponding interactive state. **PNG** opens its static asset. Standalone sheets are exported at a closer crop. All anchors use `?screen=<id>&theme=pop|glass&scheme=system|light|dark`. Add `&full` for the focused window. Files in `boards/{pop,glass}-{light,dark}/` use the IDs in [catalog.js](catalog.js). Each board is a fresh fixture. Reload to restore demo data.

| Review | Interactive states |
| --- | --- |
| Window and navigation | [Chats](../MagHop-macOS.html?screen=chat), [jump to latest](../MagHop-macOS.html?screen=jump-latest), [narrow](../MagHop-macOS.html?screen=compact), [contact](../MagHop-macOS.html?screen=contact), [search](../MagHop-macOS.html?screen=search), [unread](../MagHop-macOS.html?screen=unread), [empty](../MagHop-macOS.html?screen=empty) |
| Write and receive | [New chat](../MagHop-macOS.html?screen=new), [add contact](../MagHop-macOS.html?screen=add), [actions](../MagHop-macOS.html?screen=menu), [reply](../MagHop-macOS.html?screen=reply), [checking](../MagHop-macOS.html?screen=checking), [receiving](../MagHop-macOS.html?screen=offline), [receipts](../MagHop-macOS.html?screen=delivery), [message info](../MagHop-macOS.html?screen=info) |
| Media and safety | [Full photo](../MagHop-macOS.html?screen=photo), [attachments](../MagHop-macOS.html?screen=attachment), [recording](../MagHop-macOS.html?screen=record), [transcript](../MagHop-macOS.html?screen=transcript), [audio files](../MagHop-macOS.html?screen=audio), [invalid signature](../MagHop-macOS.html?screen=invalid), [report](../MagHop-macOS.html?screen=safety) |
| First run | [Public name](../MagHop-macOS.html?screen=onboarding), [connection choice](../MagHop-macOS.html?screen=server-choice), [custom server](../MagHop-macOS.html?screen=setup), [LAN](../MagHop-macOS.html?screen=lan), [restore](../MagHop-macOS.html?screen=restore), [import](../MagHop-macOS.html?screen=import) |
| Connectivity | [TCP and radio](../MagHop-macOS.html?screen=connection-radio), [Servers](../MagHop-macOS.html?screen=connection), [drag to reorder](../MagHop-macOS.html?screen=server-order), [retry](../MagHop-macOS.html?screen=retry), [Automatic](../MagHop-macOS.html?screen=relay), [fallback](../MagHop-macOS.html?screen=relay-fallback), [Off](../MagHop-macOS.html?screen=relay-off), [Manual](../MagHop-macOS.html?screen=relay-manual), [activity](../MagHop-macOS.html?screen=activity), [export](../MagHop-macOS.html?screen=diagnostics) |
| Preferences | [Profile](../MagHop-macOS.html?screen=profile), [appearance](../MagHop-macOS.html?screen=appearance), [voice](../MagHop-macOS.html?screen=voice), [notifications](../MagHop-macOS.html?screen=notifications), [privacy](../MagHop-macOS.html?screen=privacy), [blocked](../MagHop-macOS.html?screen=blocked) |
| Access and identity | [App Lock](../MagHop-macOS.html?screen=appLock), [locked](../MagHop-macOS.html?screen=locked), [identity](../MagHop-macOS.html?screen=identity), [card](../MagHop-macOS.html?screen=card), [backup](../MagHop-macOS.html?screen=backup), [deletion](../MagHop-macOS.html?screen=deleteIdentity) |

## Server setup and offline delivery

### First run

Keep the normal main window. Center setup on the window background without a card. The [server steps](../../Sources/MessengerUI/Views/ServerChoiceViews.swift#L36) use a 482 pt maximum content width and compact **Back** and primary buttons below the form. Allow scrolling in a short window. The [native setup layout](../Implementation-review-2026-12-22.md#setup-and-connection) takes precedence over the small window shown on earlier boards.

1. After the name step show [Choose a connection](../MagHop-macOS.html?screen=server-choice) when the device has no saved route. Keep the desktop panel and its default action on the right. Use the radio group for keyboard selection.
2. Preselect **Prometheus One** at `1.maghop.app:4242`. Show **If you’re not sure, use Prometheus One.** Connect saves this public server without a LAN prompt. **Custom server** and **LoRa radio** change the action to **Continue**. The first opens the [custom form](../MagHop-macOS.html?screen=setup). Only **Port** starts filled, with 4242. Back preserves the selection and draft. Save only on Connect. Follow the [shared validation and LAN rules](../README.md#server-setup).
3. For servers, show **Connection** while connecting. Open **Chats** automatically on success. On failure keep **Connection** visible with recovery actions. This matches the [native flow](../../Sources/MessengerUI/Views/OnboardingViews.swift#L158) on Mac and iPad. iPhone stays on **Connection**.

4. **MH-032.** In first setup, [Server unreachable](../MagHop-macOS.html?screen=setup-unreachable) offers **Edit server** and **Try again**. [Local access off](../MagHop-macOS.html?screen=setup-denied) requires a confirmed denial. Offer **Choose another server** and **Open System Settings…**. Recheck permission on return. Use a centered, 482 pt maximum panel with a trailing default action. Keep the quiet **Open chats** on its own line below. Closing the window has the same effect.
5. Opening Chats keeps the saved server and pending retries. **Disconnected** returns to the same issue with the two recovery actions only. Closing this window goes back to Chats. Preserve the address, port and optional name in Edit server.

### First radio setup · MH-033

Use the same centered setup panel through the [method choice](../radio/index.html?device=mac&screen=first-method), manual settings and review. **LoRa radio** reads **Use an RNode over Bluetooth or Wi-Fi.** Only this selection reveals **Large files may not send. Offline delivery needs a server.** Arrow keys change selection only. Back restores the draft. With [radio unavailable](../MagHop-macOS.html?screen=server-choice&radio=0), keep **Choose a server** and its two options.

After deleting an identity, restoring or importing, check the routes kept on this device. The backup and imported key supply no connection settings. Try [a retained radio](../MagHop-macOS.html?screen=onboarding-restored&retained=radio), [one server](../MagHop-macOS.html?screen=onboarding-imported&retained=server) or [both](../MagHop-macOS.html?screen=onboarding&retained=both). Continue from the name to Connection without asking again. With [neither](../MagHop-macOS.html?screen=onboarding&retained=none), show the choice.

- [Connected](../radio/index.html?device=mac&screen=first-connected) and [Listen only](../radio/index.html?device=mac&screen=first-listen) both allow **Open chats**. Explain that a lone receive-only radio cannot send.
- A [failed attempt](../radio/index.html?device=mac&screen=first-failed) offers the specific recovery action, **Choose a server**, then **Open chats**. Keep the radio draft. Avoid repeated setup once Chats opens.
- [No saved TCP server](../radio/index.html?device=mac&screen=no-servers) shows **None saved**. The [empty list](../radio/index.html?device=mac&screen=empty-servers) explains how to add one. Remove the [last server](../radio/index.html?device=mac&screen=remove-last) only with a saved radio. Explain how its actual state affects sending. Confirm [removing the only radio](../radio/index.html?device=mac&screen=remove-only-radio) before showing [Add radio and Add server](../radio/index.html?device=mac&screen=no-routes). Keep chats and contacts.

### TCP servers and a Bluetooth radio

[First radio attempt](../radio/index.html?device=mac&screen=first-connecting) · [Both attempts failed](../radio/index.html?device=mac&screen=both-failed) · [Radio working after TCP failure](../radio/index.html?device=mac&screen=first-both)

Follow the [combined status rules](../README.md#tcp-servers-and-a-bluetooth-radio). With no usable route, the first radio attempt reads **Connecting** in Chats and **Connecting to radio…** in Connection. Reserve **Reconnecting** for recovery after a link drops. If both attempts fail, show **Disconnected** with a separate gray note below each failed route. Keep **Connected** when either route works.

For the first release, use [manual Radio settings](../radio/index.html?device=mac&screen=setup) for **Bandwidth**, **Spreading factor** and **Coding rate**, then [Review your radio](../radio/index.html?device=mac&screen=review). Named [LoRa presets](../README.md#lora-profiles) in earlier examples are for a future release. A radio may be the only saved route. If that radio can only receive, show [Listen only](../radio/README.md#frequency-and-power) instead of Connected.

Open **Connection** from the Chats status or Settings. Keep the existing desktop sheet, server details and reorder gestures. Place **Radio** under the TCP list, outside its drag targets. The [TCP-only board](../MagHop-macOS.html?screen=connection) remains available for comparison. [Network boards](Boards.html#network) include all four states in Pop and Glass, Light and Dark.

| Screen | Behavior |
| --- | --- |
| [TCP and radio](../MagHop-macOS.html?screen=connection-radio) | Keep the count under **Connected** specific to TCP. Open **RNode Alba** to edit the radio settings or disconnect the radio. Show **Bluetooth LE · SF9** with the effective spreading factor. |
| [Add radio](../MagHop-macOS.html?screen=radio-add) | Start here after first server setup. Request Bluetooth access only after the user chooses Bluetooth LE. Select a nearby RNode, review the settings and choose **Connect**. Cancel or Escape returns to Connection. |
| [Radio disconnected](../MagHop-macOS.html?screen=radio-down) | **Reconnect** targets the radio alone. Disable it while the radio row reads **Reconnecting…**. If the cause is known, use the [radio explanation and action](../radio/README.md#radio-problems). Otherwise, restore **Reconnect**. Preserve ongoing TCP sessions, retry times and the search query. |
| [Radio only](../MagHop-macOS.html?screen=radio-only) | Keep **Connected** while the RNode can send. With a single saved server down, show **Radio only · 0 of 1 TCP server connected** below it. Select a TCP server and choose **Connect**, or use **Connect servers**. **Disconnect servers** also acts on TCP alone. |

Bluetooth LE connects the Mac to an external RNode. LoRa carries radio traffic. Count a usable interface only after initialization. A radio with zero peers still qualifies. If neither route works, show the existing disconnected or retry state. Preserve the relay choice. Offline delivery requires a connected server even when the radio is working.

The sample hears Nina Vale on both transports. Count her once in **Active peers**, using the freshest observation for the full address. Only Nina remains when all servers disconnect. Server details and their counts stay local to each server. Keep keyboard focus, row actions and search available when the set changes. Read the radio name, transport, spreading factor and status together. On a short laptop display, keep Done visible, place Offline delivery and Activity log side by side when they fit and let the peer list scroll. The interactive examples simulate a nearby device, setup and recovery locally.

### Server order

Reorder directly in [Connection](../MagHop-macOS.html?screen=connection), in Settings or its sheet. Keep **Add server** there. Mac has no separate Servers pane or **Manage servers** step. With two or more entries, press anywhere on a row for 350 ms. Briefly compress, [lift with a shadow](../MagHop-macOS.html?screen=server-order), reveal the handle and insertion line, then animate neighboring rows. Release saves immediately. Escape cancels the drag before dismissing any window. A click opens details. Offer **Move up** and **Move down** on secondary click and in VoiceOver.

Count the one-time hint as seen only after the animation finishes. With Reduce Motion, skip the hint and keep it eligible for later. The outlined row jumps between insertion positions as the pointer crosses them. Both entry points use the same [local UUID display order](../README.md#server-display-order). Keep the primary server, selection, connections and retry schedules unchanged.

### Relay selection

Keep the existing navigation in **Offline delivery**. Omit the extra footer shown in earlier boards. Keep the selected option’s label in the regular foreground and use the themed accent for its checkmark and the information note. Follow the [switch color rules](#native-settings-components) for the switch track. **Details** includes **Last successful check** and **Last deposit**.

- [Automatic](../MagHop-macOS.html?screen=relay) starts with **Prefer MagHop inboxes** on. Only Automatic shows the switch. Show **MagHop inbox** when eligible and its exact address `68adfe8c7327a97e2db941af5e0a128c` in details. Use ordinary ranking when the preference is off or the inbox is unavailable.
- [Another relay in use](../MagHop-macOS.html?screen=relay-fallback) keeps Automatic and the preference on. Show the actual relay at the top. Under the switch, say “MagHop is using another relay for now. It will switch to the MagHop inbox when it’s available.” Remove the hint when the preferred inbox takes over or the preference is turned off.
- [Manual](../MagHop-macOS.html?screen=relay-manual) requires confirmation and uses only the chosen relay.
- [Off](../MagHop-macOS.html?screen=relay-off) forgets the manual choice. Returning to Manual requires a fresh selection. Stop checks, including checks of the previous relay, and new deposits. If a message has already transferred in full, wait for the relay’s response. Retry other pending messages directly without a relay error. Previously stored messages remain on the relay.

Apply the [shared relay rules](../README.md#choosing-an-offline-relay--rm-060) independently of the server list.

## Chats sync on Mac

Use one status button directly under **Chats** in Pop and Glass, Light and Dark. This placement supersedes item 16 of the [Mac interaction review](Mac-interaction-review-2026-12-21.md). [iPhone and iPad](../README.md#chats-sync-on-iphone-and-ipad) share the single status line. Their narrower layouts can shorten the visible text and retain the full VoiceOver label.

| Phase | Visible status | Refresh control |
| --- | --- | --- |
| [Idle](../MagHop-macOS.html?screen=chat) or finished | `Connected` | Refresh icon |
| [Checking](../MagHop-macOS.html?screen=checking) or receiving without a known total | `Connected, checking for messages...` | Keep its place beside the filters |
| [Receiving](../MagHop-macOS.html?screen=offline) with progress from the engine | `Connected, receiving 0 of 1` | Replace the icon with a 16 pt progress ring in the same target |

- **Placement.** In `MacChatsSidebar`, remove the inline `syncLine` below the filters. Derive the button label from transport and inbox state. Reserve one line in all phases, with a 7 pt status dot, 6 pt gap and 12 pt semibold text. Keep the plus on the title row at narrow widths. At 260, 310 and 400 pt, search, filters, the first visible chat and the selected thread keep their positions. Never insert a spinner, progress, result or error row between the filters and chats.
- **Timing.** Show manual checks immediately. For automatic checks, keep `Connected` for the first 400 ms and skip the hint if already finished. Use three literal periods while the total is unknown. Use actual counts when available. On completion, remove the suffix and restore the refresh icon. On transport loss, immediately show the actual transport status. Suppress stale completions and keep the cached list usable. An empty automatic check ends silently.
- **Actions.** The status opens [Connection](../MagHop-macOS.html?screen=connection-radio). Preserve the secondary-click menu with **Announce now**. With a connected server and relays enabled, ⌘R requests a check even after a failure. Repeated requests join the active check. Disable checks while disconnected. With relay selection Off, hide refresh and leave the connection action available.
- **Manual result.** Update chats and unread counts together while preserving the reading anchor. Show **Up to date** or **7 new messages in 2 chats** using actual counts for 2.6 seconds in a capsule over the bottom of the list. Keep the rows clickable underneath. See [MacSyncResultNotice](../../Sources/MessengerUI/Mac/MacChatsStatus.swift#L222).
- **Failure.** Keep **Connected** for a relay failure alone. Turn the [refresh icon](../../Sources/MessengerUI/Mac/MacChatsStatus.swift#L89) amber. A click now opens a popover with the reason, next check and last successful check when known, and **Try again**. Never open it automatically or take focus from typing. Preserve its explanation during a new check and close on success or transport loss.
- **Empty inbox.** With no chats, hide search, filters and refresh. There is no failure popover in that layout. Keep the status and the eligible ⌘R command. A search or Unread filter with zero results keeps its controls.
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

The [visual examples](Boards.html#system) and [Swift reference](MagHopMacKit.swift) show the Mac layout in Pop and Glass, Light and Dark. Use the native components below at default text size. The example kit lives under `MagHopMacWindow` to avoid collisions. Increase targets and row heights when larger text needs more room.

| Component | Layout and behavior |
| --- | --- |
| `MacSidebarToggle` | One 17 pt `sidebar.leading` symbol in a 32 pt target in the 44 pt window strip. Keep the native window controls and toggle visible when the list collapses. Name the action **Hide sidebar** or **Show sidebar**. |
| `MacChatsStatus` | Keep one left-aligned transport and sync label under Chats. The [sync states](#chats-sync-on-mac) use the same height and open the same Connection view. |
| `MacFilterChip` | **All** and **Unread** use a 24 pt capsule, 12 pt semibold text, 15 pt horizontal insets and a 6 pt gap. Use white on `#22559C` in Glass Dark. Reserve `#80AEFF` for foreground accents such as links. Announce selection. Preserve the active thread and its draft when the filter changes. |
| `MacChatRow` | At least 63 pt tall, inset 9 pt from the list edges, with a 12 pt radius. Use 10 pt horizontal padding, 11 pt vertical padding, a 40 pt Pop or 36 pt Glass avatar and an 11 pt gap. Set name, time and preview at 14.5, 11.5 and 13 pt. Collapse the preview before the name or time. |
| `MacChatHeaderBar` and `MacHeaderButton` | A 68 pt bar spans the thread. Place a 38 pt avatar 20 pt from the leading edge, then an 11 pt gap and the 17 pt name over 12 pt activity. Open details from the identity. Align Find, Info and More to the trailing edge with 20 pt inset, 34 pt targets and 4 pt gaps. Glass groups them in one capsule. |
| `MacInspector` title | Reserve a 60 pt title row in the 282 pt pane. Use 15 pt side insets, **Contact details** at 16 pt and a trailing Close button. Restore focus to the initiating control on close. |
| `MacSettingsPaneRow` | In the 202 pt navigation pane, use 36 pt minimum rows with 11 pt corners, a 23 pt tile with 7 pt corners, a white 15 pt symbol, 9 pt gap and a 13 pt label. Start with Profile. Keep the tile color and a selected accessibility trait. |
| [Reply and More](Boards.html#system) | On hover or keyboard focus, anchor the 28 pt buttons to the visible bubble. Keep a 5 pt gap outside its inward-facing edge and start 4 pt below its top. Use the same position for **Ok** with a wide receipt or a reaction. Reserve room below for the badge. Keep a pointer bridge across the gap. |
| `MacComposerField` | Use a 15 pt AppKit text view in a 44 pt minimum field with 23 pt corners. Align both the [quote](../MagHop-macOS.html?screen=reply) and [attachment tray](../MagHop-macOS.html?screen=attachment) with the actual field edge. The 39 pt paperclip target and 10 pt gap give a 49 pt leading inset. Grow to about five lines, then scroll within. Preserve undo, selection and marked text. Return commits marked input before it can send. Paste images only on an explicit paste. |

**Surface and selection.** Pop uses a white Chats sidebar in Light and `#1D1E23` in Dark. The conversation canvas uses `#FAF9F5` and `#101114` respectively. Glass uses the native material. For the selected chat, filter and Settings section, use opaque `#0A32E5` in both Pop schemes, `#145BBC` in Glass Light and `#22559C` in Glass Dark. Use white foreground, `#E3EAFF` secondary text and the selected fill around the live dot. Keep a single selection layer. Suppress the default list highlight where the row draws its own.

**Settings tiles.** The values in [prefs.js](prefs.js) stay constant across schemes. Profile uses `#367BE4`, Appearance `#8E5AE8`, Voice notes `#EE6B27`, Notifications `#E64054`, Privacy `#24886D`, Identity `#4B5CD3`, Connection `#1986BD` and Activity log `#68788A`.

### Native Settings components

Use the linked Swift definitions as the implementation source for Settings, Connection and the associated sheets. The [December 22 review](../Implementation-review-2026-12-22.md) specifies the changes to color and behavior. Reuse these components directly. The design kit needs no second copy.

| Component | Role and layout on Mac |
| --- | --- |
| [`ScreenActions`](../../Sources/MessengerUI/DesignSystem/SettingsPaneScreen.swift#L30) | End a form in a Settings pane or a sheet using panel actions. Arrange the optional quiet actions first, tertiary then secondary, and the primary action last, 8 pt apart. Use [31 pt minimum capsules](../../Sources/MessengerUI/Mac/MacPanelControls.swift#L12) with 13 pt semibold text and 15 pt side insets. Bind Escape to a declared Cancel and Return to an explicitly designated default. Preserve disabled state, spoken label and hint. |
| [`SettingsContactScreen`](../../Sources/MessengerUI/DesignSystem/SettingsPaneScreen.swift#L119) | Present a contact or network step inside the pane. Use the pane title, optional note and content, followed by trailing actions when present. On a pushed screen place the [28 pt round Back button](../../Sources/MessengerUI/DesignSystem/MagHopThemeRoles.swift#L352) 8 pt before the title. Support ⌘[ and suppress the duplicate toolbar Back. |
| [`SettingsPaneScroll`](../../Sources/MessengerUI/DesignSystem/SettingsPaneScreen.swift#L166) | Scroll the whole pane on the window background. Use the [grid insets](../../Sources/MessengerUI/DesignSystem/MagHopDesignSystem.swift#L24) of 12 pt top, 21 pt leading, 27 pt trailing and 24 pt bottom. Give the 22 pt title a heading trait. Place an optional wrapping 12 pt note 8 pt below it with 3 pt side insets. Leave 22 pt between content groups. |
| [`SettingsPaneError`](../../Sources/MessengerUI/DesignSystem/SettingsPaneScreen.swift#L198) | Explain an invalid entry or failed action directly below the relevant field or group. Use 12 pt `badText` red with 3 pt side insets. Wrap the full reason. Include the field label in the accessible error. |
| [`MacServerFields`](../../Sources/MessengerUI/Mac/MacServerPanes.swift#L12) | In [custom setup](../MagHop-macOS.html?screen=setup), Add server and Edit server, top-align **Server address** with a 91 pt **Port** field. Use 10 pt gaps across and down. Show address and port errors across the full width below the pair, then **Name (optional)**. Use [13 pt semibold labels](../../Sources/MessengerUI/DesignSystem/DesignComponents.swift#L295) 6 pt above [14 pt inputs](../../Sources/MessengerUI/Mac/MacPanelControls.swift#L149) with 9 pt corners, 10 pt horizontal and 8 pt vertical padding. For a local address add **For this local server, join the same network.** |
| [`MacRemoveServerSheet`](../../Sources/MessengerUI/Mac/MacServerPanes.swift#L50) | Present **Remove server?** in a [404 pt sheet](../../Sources/MessengerUI/Mac/MacPanelControls.swift#L99) with 21 pt insets. Put the 13 pt note 10 pt below the 18 pt bold heading. Use **Remove {name} from this device? Chats and contacts will stay here.** Place **Cancel** and the destructive **Remove server** 8 pt apart at the trailing edge, 20 pt below the note. Escape cancels. Return never confirms. |
| [`MacSettingsSwitches`](../../Sources/MessengerUI/Mac/MacSettingsWindow.swift#L240) | Apply the [full-row switch style](../../Sources/MessengerUI/Mac/MacSettingsWindow.swift#L185) to Connection, Activity log, export review and reports. The leading label expands, with a 10 pt gap before the trailing small system switch. Allow 27 pt minimum for the control row inside a 43 pt minimum Settings group row. Expose one labeled switch and its value to VoiceOver. |
| [`.dangerLink`](../../Sources/MessengerUI/Mac/MacPanelControls.swift#L23) | Open a destructive confirmation from a text action such as **Remove server…**. Use 13 pt semibold `badText`, 4 pt side insets, a clear background and 24 pt minimum height. Reserve the filled red `.danger` button for the explicit confirmation in the sheet. |

**Switch color.** Use `switchOn` for the track when a switch is on in [Privacy](../MagHop-macOS.html?screen=privacy), [Offline delivery](../MagHop-macOS.html?screen=relay) and other Settings screens. Use a white thumb in every appearance. Keep the [theme’s accent](../../Sources/MessengerUI/DesignSystem/MagHopDesignSystem.swift#L107) for checkmarks, links and the relay information note. A selected sidebar row keeps its own selection fill and white foreground.

| Role | Pop Light | Pop Dark | Glass Light | Glass Dark |
| --- | --- | --- | --- | --- |
| `switchOn` | `#0A32E5` | `#2777E9` | `#075AE9` | `#2777E9` |
| `accent` | `#0A32E5` | `#A8BAFF` | `#075AE9` | `#80AEFF` |

### Final board decisions

Apply these decisions in all four appearances.

- [Lock](../MagHop-macOS.html?screen=locked) and [first run](../MagHop-macOS.html?screen=onboarding) center the content. Follow the [first-run window and navigation rules](#first-run) for setup.
- [Empty composer](../MagHop-macOS.html?screen=chat) keeps the 39 pt paperclip 10 pt outside the field. Inside, keep Emoji and a 34 pt microphone. In a [draft](../MagHop-macOS.html?screen=reply), replace only the microphone with Send when there is nonblank text or an attachment. Invalid drafts retain disabled Send. Never show a separate permanent Send button.
- [New chat](../MagHop-macOS.html?screen=new) has one centered title in the panel toolbar. Start the content with search. Keep **Show my code** and **Add contact** in the footer.

## Attaching files on Mac

**Attach file** opens the standard file chooser immediately. Wire the paperclip, **File → Attach File…** and ⇧⌘A to one `NSOpenPanel` on the active chat window. Allow local files, including images, videos and audio. Keep folders unselectable. The same panel can accept multiple files subject to the existing attachment limits. Skip source menus, Camera, Photo Library and permission prompts. Recording belongs only to the separate microphone. Existing audio files stay file attachments.

- Use the hint **Choose a file to review before sending.** Preserve text, reply, selection and focus on Cancel or Esc.
- After **Attach**, validate the files and show the [review tray](../MagHop-macOS.html?screen=attachment) for the originating conversation. Use the same tray for Finder drops and paste. Preserve the existing photo quality, per-item size, total, removal and relay checks. Wait for explicit Send.
- The prototype invokes the browser file picker and shows samples based on file type. It never uploads the selected files or reads their contents. Native integration uses `chooseFiles(for:)` in [the Mac kit](MagHopMacKit.swift). iPhone and iPad retain their source menus.

## Direct attempts and file actions · 0.3.0

During a [direct attempt](../MagHop-macOS.html?screen=direct-attempt), use **Trying to reach Maya…** with the outline SF Symbol `antenna.radiowaves.left.and.right`. Use a reliable short name. Fall back to **Trying to reach the recipient…** when it is missing or would be misleading. Let the receipt wrap. Keep a clock with **Queued** while nothing is happening, for example when disconnected. Retain the existing retry window and **Stop sending**. A relay transfer keeps its paper plane.

VoiceOver treats the receipt as one button. Read “09:42, Trying to reach Maya…, Message info” or “09:42, Queued, Message info” once. Hide the symbol from speech and skip repeated announcements during retries.

The [receiving example](../MagHop-macOS.html?screen=offline) shows **Connected, receiving 0 of 1** at 42%. The refresh ring uses bytes received divided by the current transfer’s known size. Completed message count can stay at zero while the ring advances. Keep the existing target, refresh glyph position and silent ring. Include “Current transfer, 42 percent” in the status value on focus. Skip progress updates in live speech. Drop the determinate arc when the engine has no byte fraction.

### File details

Click a file in chat to open [File details](../MagHop-macOS.html?screen=file-details) first. Show its full name, file type, size and sender. Only TXT, PDF and supported audio have [inline previews](../MagHop-macOS.html?screen=file-preview). For other formats show **No inline preview.** Video keeps its separate player. Anchor **Save…**, **Share…** and primary **Open** to the footer. Wrap the actions at larger text sizes. Keep the original file and extension.

**Open** uses the default app. Space in File details requests [Quick Look](../MagHop-macOS.html?screen=file-quicklook). Escape returns to the selected file. The interactive examples simulate system handoff. No external file is launched, saved or sent.

- **First open.** [Ask for confirmation](../MagHop-macOS.html?screen=file-warning) before Open or Quick Look when the sender is outside Contacts or the content is an app, script, installer or configuration profile. Use the actual detected type. Display **Open this file?**, name, type, sender and reason. Say **This sender isn’t in your contacts.** and explain any applicable content risk, for example **Scripts can run commands on your device.** End with **Only open it if you trust the sender and expected this file.** Default to **Cancel**. Only an explicit **Open** acknowledges that immutable file copy. A second attachment or changed contents require a new confirmation. Keep system restrictions in force.
- **[Opening…](../MagHop-macOS.html?screen=file-opening)** prevents duplicate handoffs. Allow Cancel and restore focus to the file. VoiceOver reads “Opening Route notes.docx.”
- **[Couldn’t open this file](../MagHop-macOS.html?screen=file-failed)** shows **Share it to try another app.** Make **Share…** primary and retain **Save…**. [File no longer on this device](../MagHop-macOS.html?screen=file-missing) shows **Ask the sender to share it again.** Remove all file actions, including shortcuts. VoiceOver reads each outcome and its explanation once with the filename.
- **[Multiple files](../MagHop-macOS.html?screen=file-actions)** use one **Files…** command in the message menu. Open the [file list](../MagHop-macOS.html?screen=file-multiple) in attachment order, then details for the chosen file. Keep direct **Save…** and **Share…** shortcuts for a single local file. Read each row as name, type, size and availability. Leave the chat’s selection and scroll position intact.

#### Shared in chat and file access

| Example | Behavior |
| --- | --- |
| [First open](../MagHop-macOS.html?screen=shared-warning) | Present the question as a sheet above the file. Space on the focused file requests Quick Look. Leave Space to any focused control. Keep the viewer closed until **Open**. **Cancel** or Escape leaves the copy unapproved. |
| [Opening…](../MagHop-macOS.html?screen=shared-opening) | Keep **Show in chat** in the toolbar and **Cancel** in the footer. Announce progress once. |
| [GPX track](../MagHop-macOS.html?screen=shared-details) → [Couldn’t open this file](../MagHop-macOS.html?screen=shared-failed) | Keep the sender and size in view. Move focus to **Share…** and preserve saving. |
| [Missing copy](../MagHop-macOS.html?screen=shared-missing) | A deleted, incomplete or wrong-size copy has no verified type. Show only the original size beneath its name, the recovery note and **Show in chat**. |
| [Unverified message](../MagHop-macOS.html?screen=shared-unverified) | Show **Not verified yet** and **Waiting for sender identity**. Only **Show in chat** remains in the footer. Suppress preview, Open, Save, Share and keyboard equivalents. |

[Files with a missing copy](../MagHop-macOS.html?screen=file-list-missing) keeps attachment order. Replace that row’s metadata with **File no longer on this device**. Its details retain the original size. Use **Opens the file details** as the row hint, **Back** to return to the row and **Close** to dismiss the panel.

Use **GPX track**, **Audio file** and **File** for an unknown format. Compare the [script warning](../MagHop-macOS.html?screen=file-script) and [combined warning](../MagHop-macOS.html?screen=file-combined). Present all applicable reasons together, with the sender first. Apply the same first-open rule from chat and Shared in chat. See [file handling](../Transfers-and-files-0.3.0.md#22--file-details) for the full copy.

Keep the extension visible in [long filenames](../MagHop-macOS.html?screen=file-long). At [large text sizes](../MagHop-macOS.html?screen=file-large) allow the body to scroll between the header and footer. The enlarged Mac example tests text wrapping in a 440 pt panel. The native panel currently uses fixed text sizes. In the message menu, let rows grow with their labels and scroll the menu only when needed. Keep **Message info** and **Report message** separate.

## Sending to relay

Open the [pending transfer](../MagHop-macOS.html?screen=relay-sending) in either theme. The 16 MB file fits Lake relay’s advertised 20 MB limit. Keep the original time and show the outline SF Symbol `paperplane` at 12 pt next to **Sending to relay…**. Align with the receipt baseline and inherit the neutral secondary color. Scale with the text. Leave the existing Share action unchanged.

Keep the whole receipt as the **Message info** target. VoiceOver reads “09:42, Sending to relay…, Message info” once. The icon is decorative. Keep **Stop sending** available while the transfer is pending. Switch to **Stored for delivery** on confirmation from the relay. Only the recipient can confirm delivery to the device.

## Video attachments · 0.3.0

**Attach File…**, ⇧⌘A, a Finder drop and an explicit paste use the same [video attachment tray](../MagHop-macOS.html?screen=video-draft). The [Open panel](../MagHop-macOS.html?screen=video-attach) accepts video files. Keep the system file picker as the only paperclip action.

The existing attachment tray adds a poster, duration, size when known, **Shorten** and a quality control. **Small** is the default. **Medium** and **Original** recheck the complete message. One video can travel with a caption and files. Ask the user to remove an existing inline photo before adding a video or send it separately. Keep the original unchanged.

### Photo and video privacy

[Settings → Privacy](../MagHop-macOS.html?screen=privacy) groups **Remove metadata** under **Photos and videos**. Default to off and preserve the previous photo preference on upgrade. Apply it to every supported photo or video selected through **Attach File…**, dropped from Finder or pasted into the composer. The Mac file picker has no exemption.

With the switch off, the [draft](../MagHop-macOS.html?screen=video-draft) and [Shorten](../MagHop-macOS.html?screen=video-trim) explain that the copy keeps its metadata. When it’s on, remove date, location and camera details from the [outgoing copy](../MagHop-macOS.html?screen=video-draft-private), including at **Original** quality and after [trimming](../MagHop-macOS.html?screen=video-trim-private). Recheck the preference before sending and discard any prepared copy that no longer matches.

If [removal fails](../MagHop-macOS.html?screen=video-metadata-error), disable Send and identify the affected file. Announce the error once. **Remove video** keeps the caption and other files. The user can then choose a replacement. Never offer **Use Original** as a way around this error.

### Video states

**First update after 1.0.0.** Selection and edits start local work immediately. The composer stays ready for Send. Keep the 1.0.0 release unchanged. See [the video handoff](../Video-0.3.0.md) for shared rules.

| Existing component | Video behavior |
| --- | --- |
| Draft and Send | In the [draft](../MagHop-macOS.html?screen=video-pending), show duration until the final size is known. Omit progress, percentages, Cancel and VoiceOver updates. Keep Send available. Photos follow the same rule. A ready video goes straight to the normal delivery checks. |
| Outgoing preparation | Move the poster, caption and files into a single [pending message](../MagHop-macOS.html?screen=video-preparing) immediately. Use an outline clock with **Preparing video…** and announce **Preparing video** once. Only actual network transfer has determinate progress. Update this receipt in place as sending proceeds automatically. Later messages can leave first and remain below it. |
| Stop and resume | Secondary-click or use Shift-F10. Use the neutral **Stop sending** action in the message menu. Stop immediately without confirmation. Keep the [stopped item](../MagHop-macOS.html?screen=video-cancelled) for **Try again**. After relaunch restart unfinished preparation on the same message unless stopped or expired. |
| Failure in the draft | [Try again](../MagHop-macOS.html?screen=video-failed) preserves the caption and selected range. Only show **Use Original** when the result can fit and respect metadata removal. Never reuse a stale revision. |
| Failure after Send | Keep the unsent item in place. [Try again](../MagHop-macOS.html?screen=video-retry) reprocesses that message. For [over 25 MB](../MagHop-macOS.html?screen=video-too-large) offer **Edit draft** to restore the complete selection and caption. For [metadata failure](../MagHop-macOS.html?screen=video-private-error) require removal or replacement. Never transmit a fallback. |
| Late relay decision | A [relay mismatch](../MagHop-macOS.html?screen=video-relay) pauses only this video. Show the final size, announced limit and **Send directly?** under the poster. **Send directly** consents to wait for a direct path. **Edit draft** restores the selection without sending. If the composer already has content, keep both items and say **Send or clear your current draft first.** |
| Size checks | Enforce **25 MB** across the final message. If [Small is too large](../MagHop-macOS.html?screen=video-limit), shorten the clip or remove a file. Show [Send directly?](../MagHop-macOS.html?screen=video-direct) when the selected relay’s announced limit is lower. The examples use 256 KB. Warn that MagHop 0.1.0 accepts only 1 MB. |
| Outgoing bubble | [Waiting for path](../MagHop-macOS.html?screen=video-waiting) → [sending](../MagHop-macOS.html?screen=video-send) → [delivered](../MagHop-macOS.html?screen=video-sent). Keep the sender’s poster visible. Follow the normal 24-hour retry and stop rules. |
| Incoming bubble | Show only [size and progress](../MagHop-macOS.html?screen=video-receive), including after an [interruption](../MagHop-macOS.html?screen=video-interrupted). During [checking](../MagHop-macOS.html?screen=video-checking) withhold Play, dimensions, duration and the poster. Make the poster locally only after verification. |
| Message and quote | Fit the whole checked frame in the [bubble](../MagHop-macOS.html?screen=video-chat). Keep the caption, reaction and receipt separate. Use the caption for text previews when available, otherwise **Video · 0:18** once duration is known. Notification privacy still applies. |
| Playback | [Play](../MagHop-macOS.html?screen=video-inline) starts sound on demand and pauses a playing voice note. Keep one playback session across presentations. Pause on scroll out, app background or lock. Require Play to resume. Never autoplay. |
| Local file | A checked [unsupported format](../MagHop-macOS.html?screen=video-unsupported) still offers saving and sharing. Confirm [Remove video](../MagHop-macOS.html?screen=video-delete) on this device. Keep the message and caption for a [missing file](../MagHop-macOS.html?screen=video-missing). |
| Message info and Shared in chat | [Message info](../MagHop-macOS.html?screen=video-info) keeps per-item sizes, total and route together. Use [Media → Videos](../MagHop-macOS.html?screen=video-media) to search by caption or filename. Keep filenames out of automatic captions. |

Open a resizable [player window](../MagHop-macOS.html?screen=video-player) at the inline position. With the player focused, Space toggles playback and ← or → seeks five seconds. Escape returns to the same conversation or filtered collection. **Save…** opens the [save panel](../MagHop-macOS.html?screen=video-save). Keep **Share…** separate.

VoiceOver announces state changes and meaningful progress milestones. One example is “Downloading attachment, 1.6 MB of 3.8 MB.” After checking, offer “Play video with sound, 18 seconds.” Label the scrubber with elapsed time and duration. Expose captions only when present. Wrap actions and size text as type grows. Keep transport controls on dark material and skip animations with Reduce Motion.

[Video fixtures](../shared/video-wide.js) and [styles](../shared/video-wide.css) extend the current thread and composer. The prototype simulates system panels, transfer states, playback controls and seeking with a still frame. It never requests camera access, reads real media, encodes, saves or transmits a video.

## Saving attachments

Use **Save…** on the [photo viewer](../MagHop-macOS.html?screen=photo), [video player](../MagHop-macOS.html?screen=video-player), [file menu](../MagHop-macOS.html?screen=file-menu), [voice note menu](../MagHop-macOS.html?screen=voice-menu) and corresponding Shared in chat items. Support secondary click and Shift-F10. Offer **Share…** separately in the menu.

Open an `NSSavePanel` attached to the active window. Suggest a safe original name and extension, or a neutral name with the actual format for unnamed photos and recordings. Let the user choose the folder. Preserve the original bytes and omit transcripts. Write only after confirmation, let macOS handle replacement, and leave the attachment in the conversation. On failure, show **Couldn’t save the file.** and **Try again**. Cancel returns focus to the item. There is no Photos action or Photos permission request. The browser simulates this panel and writes no attachment.

## Voice note footer

In the [Mac player](../MagHop-macOS.html?screen=transcript), leave 6 pt between the transcript and the footer. Use a **22 pt minimum footer height** and an **8 pt bottom inset** between the footer and the bubble edge. Apply that minimum height to the [footer and its actions](../../Sources/MessengerUI/Attachments/VoiceTranscriptViews.swift#L229) and the [time button](../../Sources/MessengerUI/Views/ChatView.swift#L2771). Keep the 44 pt minimum on iPhone and iPad.

Before transcription, align **Transcribe** or its progress at the leading edge and the time and receipt at the trailing edge. Keep at least 8 pt between them. Once the transcript is visible, including when expanded, leave only the time and applicable receipt in the footer. The time opens **Message info**. Keep the transcript’s own expand and collapse control with the text. Remove any empty action space.

Let the footer grow. For a delayed arrival or larger text, stack the timing phrases at the trailing edge and keep the info symbol with the arrival time. If needed, move the timing to the next line below the action. Preserve the full wording and keyboard focus.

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
| Edit → Find | ⌘F / Return | Focus active peer search in Connection or Server details. In a conversation search the thread and move to the next match. |
| Edit → Search Chats | ⇧⌘F | Search names, addresses and visible message text. Return opens a result. |
| View → Show Sidebar | ⌃⌘S | Preserve the selected address across collapse. |
| View → Contact Details | ⌘I | Toggle the inspector for this thread. |
| Focused server row | ⌥↑ / ⌥↓ | Move one position and save. Retain focus and announce the new position. |
| Conversation → Check for Messages | ⌘R | Check directly even after a failed check. Disable while disconnected or when relay selection is Off. Join any active check. Show determinate progress only with a real count. |
| Message | Secondary click / Shift-F10 | Present reactions and state-specific commands. Keep selection and standard copy available for text. |
| Composer | Return / Shift-Return | Send or insert a line break. Let an input method confirm marked text first. |
| Current layer | Esc | Dismiss one menu, viewer or sheet, then return focus to its source. Never bypass App Lock. |
| Window | ⌘W / ⌘Q | Close the focused window or quit the process. Preserve drafts and queued work. Keep receiving while the process runs. |

Only the native menu owns system commands. A browser may intercept shortcuts. Provide visible equivalents, contextual help and accessibility actions. Opening or dismissing a transient surface must never confirm a destructive action. Suppress chat shortcuts while a sheet is active.

## Retry information

For an interrupted transfer or a failed attempt through a relay, show the reason followed by [what the engine will do next](../../Sources/MessengerCore/AppModel/MessagePresentation.swift#L717). Use **Trying again now…**, **Next attempt at 10:14.** with the actual scheduled time and day when needed, or **Waiting for a connection to the server.** If the engine has no next step, use **Retrying while the app is open.**

When only direct delivery is possible, use [the recipient’s name](../../Sources/MessengerCore/AppModel/MessagePresentation.swift#L216) in **Maya couldn’t be reached directly.** Use **The recipient couldn’t be reached directly.** if unnamed. Follow with the same next step. Reserve **No relay answered.** for an actual relay attempt. In [Message info](../MagHop-macOS.html?screen=info), show **Next attempt** below **Last attempt** only while scheduled. Keep relay preferences in **Offline delivery** and show only the delivery path in the path detail.

## Messaging and safety

- Give the thread, scroll anchor and draft stable destination IDs. Mark the first unread using the stored message ID. Keep arrival order across batches. Within one batch only, sort by sent time, with arrival order as a stable tie break. Preserve the viewport if the reader scrolled away and offer a jump to new arrivals. Global search excludes transcripts and untrusted or hidden bodies.
- The sidebar status describes the whole transport. One healthy server keeps it connected during another server’s backoff. The avatar dot requires an established direct link. Show **Connected** alongside it. Use a 12 pt badge with a 2 pt ring matching the surrounding surface. Header and details revert to the iOS last-heard tiers on closure. A path belongs in details. It makes no promise of presence.
- A local draft stays intact until enqueue succeeds. Apply the 16,000 UTF-8 byte limit. Show the ring at 80%, an exclamation at 95%, and a cross with the exact grapheme removal count above the limit. Keep Send disabled while over. Never trim a pasted draft automatically.
- Preserve the 24-hour retry deadline across launches. A closed window may keep working while the app runs. Sleep and quit preserve deadlines and pending items. Restart or wake reconciles them. Offer **Stop sending** for pending sends. Provide **Try again** and confirmed local **Delete message** after stop or expiry. **Stored for delivery** and **Delivered** are different. The latter confirms device receipt only. Never infer a read time.
- Use the existing limits and compression rules from the [attachment specifications](../README.md). Check serialized size with protocol overhead in production. Warn over the direct recommendation and enforce the chosen relay’s announced limit on relay delivery. A direct route still permits a send within the client’s bounds. Fit the full oriented photo with a 4 pt inset. Tighten the bubble corners around the photo and omit the caption strip when empty. Keep the original file and captions together under one receipt. Suppress synthetic image titles.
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
