# MagHop for iPhone Duo

[Interactive prototype](../MagHop-iPhone-Duo.html?screen=open&theme=pop&scheme=light) · [Boards](Boards.html) · [Design system](Boards.html#system) · [Shared iOS behavior](../README.md#ios)

## Seated typing · December 23 revision

**Keep the composer above the fold whenever the software keyboard occupies the lower half.** The [typing board](../MagHop-iPhone-Duo.html?screen=seated) replaces the earlier lower composer. At 130° in the iOS 27.3 simulator the upper safe area ends at y 455.5. The keyboard starts near y 506, leaving just 10.5 pt after the fold margins. Keep the latest message in the upper scroll view, followed by the composer. Let a growing draft scroll internally so the insertion point and Send stay visible.

[Close the keyboard](../MagHop-iPhone-Duo.html?screen=seated-chat) to move the newest message and the composer together below y 495.5. Leave the rest of the lower half in the conversation background. Keep previous messages in the upper scroll view. A long newest message can scroll above the composer. On focus, move that same message back into the thread and raise the composer. Use the actual keyboard frame, including predictive text, dictation and hardware keyboard changes.

Try **Seated → Chat**, tap the draft, type and use **Hide keyboard** or Escape. Send twice and change positions. The latest item always appears once. Switch Pop or Glass independently of Light or Dark. **Reset** returns to the local sample data. The perspective in the seated conversation belongs to the prototype only.

## Board index

Nine views in four appearances give 36 flat boards. Choose a position above the device, then use the screen switch below it. The [gallery](Boards.html) links to the original PNGs and the matching interactive view. Append `&board` to a prototype URL to render the window without the device frame, then capture `#duo-screen` at 3×.

| Interactive view | Logical size | Export at 3× | Pop Light | Pop Dark | Glass Light | Glass Dark |
| --- | --- | --- | --- | --- | --- | --- |
| [Cover · Chats](../MagHop-iPhone-Duo.html?screen=chats) | 466 × 678 pt | 1398 × 2034 px | [PNG](boards/pop-light/chats.png) | [PNG](boards/pop-dark/chats.png) | [PNG](boards/glass-light/chats.png) | [PNG](boards/glass-dark/chats.png) |
| [Cover · Chat](../MagHop-iPhone-Duo.html?screen=chat) | 466 × 678 pt | 1398 × 2034 px | [PNG](boards/pop-light/chat.png) | [PNG](boards/pop-dark/chat.png) | [PNG](boards/glass-light/chat.png) | [PNG](boards/glass-dark/chat.png) |
| [Open · Split view](../MagHop-iPhone-Duo.html?screen=open) | 951 × 669 pt | 2853 × 2007 px | [PNG](boards/pop-light/open.png) | [PNG](boards/pop-dark/open.png) | [PNG](boards/glass-light/open.png) | [PNG](boards/glass-dark/open.png) |
| [Book · Split view](../MagHop-iPhone-Duo.html?screen=book) | 951 × 669 pt | 2853 × 2007 px | [PNG](boards/pop-light/book.png) | [PNG](boards/pop-dark/book.png) | [PNG](boards/glass-light/book.png) | [PNG](boards/glass-dark/book.png) |
| [Upright · Chats](../MagHop-iPhone-Duo.html?screen=upright) | 669 × 951 pt | 2007 × 2853 px | [PNG](boards/pop-light/upright.png) | [PNG](boards/pop-dark/upright.png) | [PNG](boards/glass-light/upright.png) | [PNG](boards/glass-dark/upright.png) |
| [Upright · Chat](../MagHop-iPhone-Duo.html?screen=upright-chat) | 669 × 951 pt | 2007 × 2853 px | [PNG](boards/pop-light/upright-chat.png) | [PNG](boards/pop-dark/upright-chat.png) | [PNG](boards/glass-light/upright-chat.png) | [PNG](boards/glass-dark/upright-chat.png) |
| [Seated · Chats](../MagHop-iPhone-Duo.html?screen=seated-chats) | 669 × 951 pt | 2007 × 2853 px | [PNG](boards/pop-light/seated-chats.png) | [PNG](boards/pop-dark/seated-chats.png) | [PNG](boards/glass-light/seated-chats.png) | [PNG](boards/glass-dark/seated-chats.png) |
| [Seated · Chat](../MagHop-iPhone-Duo.html?screen=seated-chat) | 669 × 951 pt | 2007 × 2853 px | [PNG](boards/pop-light/seated-chat.png) | [PNG](boards/pop-dark/seated-chat.png) | [PNG](boards/glass-light/seated-chat.png) | [PNG](boards/glass-dark/seated-chat.png) |
| [Seated · Typing](../MagHop-iPhone-Duo.html?screen=seated) | 669 × 951 pt | 2007 × 2853 px | [PNG](boards/pop-light/seated.png) | [PNG](boards/pop-dark/seated.png) | [PNG](boards/glass-light/seated.png) | [PNG](boards/glass-dark/seated.png) |

## Layout and continuity

These simulator measurements are examples in window points. Read system safe areas and fold margins at runtime. Reserve 34 pt at the bottom in every position. Let the system supply status, keyboard, home indicator and toolbar placement.

| Position | Content and navigation | Reserved space |
| --- | --- | --- |
| Cover | One 382 pt column. Push a chat and use Back to restore the list. | Right 84 pt for vertical system controls |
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

Keep one stable line directly beneath **Chats**. The status opens Connection. Show **Connected** when idle, **Connected, checking for messages...** while checking and **Connected, receiving 4 of 7** when a total is known. Replace the refresh glyph with a determinate ring for known progress. Restore **Connected** on completion. Keep search, filters and chat rows in place throughout. Show failure details and retry in Connection.

- Pull down from the top of Chats, cross 64 pt and release to check. Releasing early cancels. Offer the refresh control and the same check in Connection. Coalesce simultaneous requests and honor **Off**.
- A manual check gives immediate feedback. Suppress automatic checks shorter than 400 ms. In the prototype, the initial checking state stays visible for review. A manual check demonstrates 900 ms of checking and 1,500 ms of receiving. Production follows engine events.
- Give VoiceOver the full current status on focus. Announce a manual check’s result once, including a failure. Keep automatic activity and individual count updates quiet.
