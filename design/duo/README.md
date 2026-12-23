# MagHop for iPhone Duo

[Interactive prototype](../MagHop-iPhone-Duo.html?screen=open&theme=pop&scheme=light) · [Boards](Boards.html) · [Design system](Boards.html#system) · [Shared iOS behavior](../README.md#ios)

Start in **Open**, select a conversation, scroll back and write a draft. Switch to **Chat** and then **Seated**. Keep the same destination, draft and reading position. Return to **Chats** to see the list. Switch Pop or Glass independently of Light or Dark. **Reset** returns to the sample data. The prototype uses local examples and the design assets in this checkout. This handoff changes design files only.

## Board index

The gallery shows the complete, flat viewport with system controls. Select a thumbnail, then choose **Full PNG** for the original or **Open prototype** for that view and appearance. The interactive prototype adds the device silhouette and seated perspective. Keep those effects outside the app.

| Interactive view | Logical size | Export at 3× | Pop Light | Pop Dark | Glass Light | Glass Dark |
| --- | --- | --- | --- | --- | --- | --- |
| [Chats · closed](../MagHop-iPhone-Duo.html?screen=chats) | 466 × 678 pt | 1398 × 2034 px | [PNG](boards/pop-light/chats.png) | [PNG](boards/pop-dark/chats.png) | [PNG](boards/glass-light/chats.png) | [PNG](boards/glass-dark/chats.png) |
| [Chat · closed](../MagHop-iPhone-Duo.html?screen=chat) | 466 × 678 pt | 1398 × 2034 px | [PNG](boards/pop-light/chat.png) | [PNG](boards/pop-dark/chat.png) | [PNG](boards/glass-light/chat.png) | [PNG](boards/glass-dark/chat.png) |
| [Open · split view](../MagHop-iPhone-Duo.html?screen=open) | 951 × 669 pt | 2853 × 2007 px | [PNG](boards/pop-light/open.png) | [PNG](boards/pop-dark/open.png) | [PNG](boards/glass-light/open.png) | [PNG](boards/glass-dark/open.png) |
| [Seated · typing](../MagHop-iPhone-Duo.html?screen=seated) | 669 × 951 pt | 2007 × 2853 px | [PNG](boards/pop-light/seated.png) | [PNG](boards/pop-dark/seated.png) | [PNG](boards/glass-light/seated.png) | [PNG](boards/glass-dark/seated.png) |

## Layout and continuity

- **Closed.** Push the selected thread over the list. In the upright study, 382 pt of content sits beside an 84 pt system column. Use system toolbar placements for navigation and actions. Leave the camera and status area clear. Back restores the list position, search, unread filter and focus.
- **Open.** Use a 381 pt list and a 570 pt thread on the flat inner display. The thread surface extends to the outside edge. Respect the system region in its upper corner. Keep the current row visibly selected and expose selection to VoiceOver. Changing contacts replaces the detail pane and restores each chat’s draft. Avoid a third column.
- **Seated.** Keep the earlier messages visible above the fold. Place the latest reply, composer and inline keyboard below it. Avoid splitting any bubble across the fold. Follow the actual keyboard frame, including predictive text, dictation and hardware keyboard changes. Keep the text insertion point and Send reachable. The prototype illustrates one keyboard layout.
- **Transition.** Use one conversation model keyed by destination. Retain the visible message ID and offset, the bottom anchor when following new messages, draft, selection, reply target, attachments and audio position. Preserve accessibility focus on the corresponding control. A pose change alone must never send a draft, start another check or mark hidden messages read.

Treat these dimensions as reference frames. In the app, respond to available space, size class, safe areas and reserved regions. Controls can change sides. Let the system supply the camera, status, keyboard and home indicator. Follow Apple’s [Duo layout guidance](https://developer.apple.com/design/human-interface-guidelines/designing-for-iphone-duo), [adaptive layout guidance](https://developer.apple.com/iphone-duo/prepare/) and [screenshot dimensions](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/).

## Components and states

Open the [component examples](Boards.html#system) and switch appearances. They use the actual board images. Start from the [iOS visual roles](../README.md#visual-roles) with the following Duo decisions.

- **Outgoing bubbles.** In both Pop appearances, use cobalt `#0A32E5` with white text. Keep lime for unread counts and the new-chat action. Scope the Pop Light change to Duo. Glass retains `#145BBC` in Light and `#204D8E` in Dark with white text.
- **Selection and identity.** The selected row uses solid cobalt in Pop and `#145BBC` / `#22559C` in Glass Light / Dark. Use a neutral conversation header. The green avatar dot and **Connected** under a contact’s name indicate a live direct link. The status under **Chats** describes the app’s network connection.
- **Accessibility.** Give controls at least 44 × 44 pt hit areas. Expose each chat as a single element with contact name, link state, preview, time, unread count and selection as applicable. At large Dynamic Type sizes let labels wrap, use one column if needed and preserve the full status on focus. Respect Reduce Motion and Reduce Transparency. Keep all actions available without a drag.

## Inbox activity

Keep one stable line directly beneath **Chats**. The status opens Connection. Show **Connected** when idle, **Connected, checking for messages...** while checking and **Connected, receiving 4 of 7** when a total is known. Replace the refresh glyph with a determinate ring for known progress. Restore **Connected** on completion. Keep search, filters and chat rows in place throughout. Show failure details and retry in Connection.

- Pull down from the top of Chats, cross 64 pt and release to check. Releasing early cancels. Offer the refresh control and the same check in Connection. Coalesce simultaneous requests and honor **Off**.
- A manual check gives immediate feedback. Suppress automatic checks shorter than 400 ms. In the prototype, the initial checking state stays visible for review. A manual check demonstrates 900 ms of checking and 1,500 ms of receiving. Production follows engine events.
- Give VoiceOver the full current status on focus. Announce a manual check’s result once, including a failure. Keep automatic activity and individual count updates quiet.
