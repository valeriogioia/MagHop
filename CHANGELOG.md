# Changelog

## Unreleased

### Messages up to 25 MB

MagHop now sends and receives messages with attachments up to **25 MB** (it sent up to 16 MB
and received up to 1 MB). This also covers messages waiting on your relay, which could not be
downloaded above 1 MB even when the relay had accepted them. Messages over 1 MB are downloaded
one at a time, so a lost connection repeats at most the one in transfer.

A message over 1 MB no longer has to go directly when your relay accepts its size: it is sent
like any other and waits on the relay when the recipient is offline. The **Over 1 MB** notice
stays, since other apps and earlier versions of MagHop refuse such messages by default. To
protect memory, messages over 1 MB arriving at the same time are limited to 50 MB in all, over
every server. A further one is not answered: the sender's app offers it again a limited number of
times, so it arrives if there is room by then. One that brings nothing new for 5 minutes is
dropped. Smaller messages are not affected.

### Offline messages can reach stricter relays

A message left on a relay carries a proof of work, and keeps it when relays copy messages to each
other. MagHop did only the work its own relay asked for, so relays that ask for more often never
got the message. It now always does at least the work most relays accept (cost 20). Leaving a
message on a relay that asks for less takes longer than before.

### Choose a server at first launch

After your public name, MagHop now shows **Choose a server** with **Prometheus One**
(`1.maghop.app:4242`) selected: press **Connect** if you're not sure. **Custom server** opens the
form for your own address and port. Nothing is saved or connected before **Connect**, and going
back keeps your name, your choice and what you typed. On iPad the setup now ends in Chats as soon
as the server is connected. Servers you already saved are not changed, also when you set up a new
identity after deleting the previous one.

### No extra step for a server on your local network

On iPhone and iPad, MagHop no longer explains local network access on a screen of its own: it
connects at once, and the system asks for permission when it needs to. If access is off, the
connection shows **Local access off**, also for a server set by IP address, and MagHop tries again
as soon as you come back to the app.

**Edit server** and **Choose another server** on a failed connection now keep the server's name,
and refuse an address that is already in your list.

### Turn offline delivery off, or prefer MagHop inboxes

**Settings › Connection › Offline delivery** now has three choices under **Relay selection**:

- **Off** uses direct delivery only. MagHop checks no relay, the previous one included, and stores
  nothing new on one. A message on its way to a relay goes directly again, for as long as before,
  and shows no relay problem. Messages already on a relay stay there, and past receipts do not
  change. Chats no longer offers a refresh, since there is nothing to check.
- **Automatic** is still the default. Its new switch **Prefer MagHop inboxes** is on: MagHop uses
  the MagHop inbox (68ad…128c), recognized by its address, whenever it is available, and another
  compatible relay otherwise. With the switch off, it chooses from all compatible relays. When
  another relay is found first after connecting, the MagHop inbox is still checked as soon as it is
  found, also during a background refresh.
- **Manual** is what **Specific relay** was. A relay you had chosen stays chosen.

The choice belongs to the identity on this device, and the switch keeps its value in every mode.

A message you chose to **Send directly** now goes directly on **Try again** too. It could reach a
relay before.

### Put your servers in your own order

With two or more servers, hold a row in **Connection** or **Servers** and drag it where you want
it. A short tap still opens the server. The first time, the first row lifts briefly to show that
rows move. With a pointer, a secondary click offers **Move up** and **Move down**; VoiceOver has
the same actions, and **⌥↑** and **⌥↓** move the focused row on a hardware keyboard. **Escape**
puts a lifted row back where it was. The order is kept on this device and is only for display:
MagHop still uses every server that is on, and connections, routes and retry times do not change.

### Contacts stay reachable with several servers

With more than one server, MagHop remembered only the server that heard a contact first. When
that server went away, the contact showed **No known path** although another server could reach
it. MagHop now remembers how each server hears a contact, and moves to another one when the
server in use disconnects, is removed, or does not get an answer.

After a reconnection, also with one server, a node often answers with the contact's last
announce. MagHop ignored it as already heard, so **No known path** stayed until the contact
announced again; it now restores the path.

### Delivery path shows only what belongs to the contact

With no known path, **Delivery path** no longer lists the relay in use on this device under
**Offline delivery**: it is one setting for every contact, in **Settings › Connection**, and it
looked like a relay of that contact. **Recent deliveries** still shows the relay that stored each
message.

### See when a message is tried again

Under a message whose transfer was interrupted, or that no relay took, MagHop now says what it
is doing: **Trying again now…**, **Next attempt at 10:14.** with the real time, or **Waiting for
a connection to the server.** The text changes as soon as the state does. **Message info** shows
the **Next attempt** while one is scheduled. VoiceOver reads the same text with the message.

A message that goes directly only (**Send directly**, or too large for every relay) no longer says
**No relay answered** when the contact can't be reached: it says that the contact couldn't be
reached directly.

### Messages no longer stop after a link to the recipient fails

When a file or a long message timed out on a connection that had gone dead, MagHop sent it
again over the same dead connection, and could then lose track of it: the message stayed on
**Queued** with **Transfer interrupted** and was never tried again until the app restarted. A
failed connection is now closed before anything is sent again, and every message that was on it
goes out over a new one. The same applies to short messages sent on such a connection, and to
messages left with a relay that stops confirming.

### iPad contact details and header buttons

On iPad, the contact details beside the conversation and in the contact sheet now carry the
**Contact details** title, and **Shared in chat** fits on one line in the narrow column, also
beside three photos. The network rows are compact, one line each: **Last announce**, **Delivery
path** (with its hops), **Signature** and **Receipts**, with the full values still read by
VoiceOver. In Pop the conversation header shows Search, Info and More as plain glyphs on its
solid header, and the sidebar button is a plain glyph in both themes; Glass keeps its capsule.
The contact's photo in the details pane is larger and the name a size smaller, as on the iPad
design, and the address card there shows only the address with the copy symbol, which turns into
a checkmark once copied. The pane's groups use the iPad design's muted grey fill with no outline
and smaller corners. For a blocked contact the pane shows **Manage blocked contacts** under the
address, which opens Blocked contacts in Settings, instead of the Safety section, and
**Blocked** under the name as plain text rather than an outlined label. The pane and the contact sheet
now sit on the theme's surface colour (white in Pop Light) instead of the screen background. While the
details are open, Info in the conversation header shows as selected. **Block contact** and
**Report contact** now sit together at the end of the pane, and **Mute notifications** moves to
the conversation's More menu and the Chats row there (both already offered it).

### Relay back-off counts each unanswered path request once

When your relay did not answer a path request, a message sent just after the inbox check gave
up waited on that same request, and counted it as a second failure. The relay then rested
twice as long as it should (10 minutes instead of 5, and so on), delaying messages and inbox
checks once it was reachable again. One unanswered path request now counts as one failure.

### iPad search, Show in chat and VoiceOver focus

On iPad, **Command-F** opens Search in chat with the keyboard in the field, and pressing it
again while search is open puts the keyboard back there. **Escape** closes the search and
gives the keyboard back to the composer. **Shift-Command-F** searches your chats, and brings
Chats back first when you hid it with the sidebar button. **Show in chat** in Shared in chat,
and a message found by Chats search, now open the conversation beside Chats at that exact
message with a fresh highlight, even when that chat is already open. Beside the inspector the
contact details stay open; the contact sheet closes. When Settings, New chat or the contact
details close, VoiceOver goes back to the Settings button, the plus or the conversation
header that opened them.

### App Lock on iPad

On iPad, the lock screen now sits in one centered column over the whole window, with
**Unlock with Face ID** and **Use PIN** right below the message instead of stretched along the
bottom edge, in every window width. It still covers the window and any open sheet (Settings,
New chat, contact details). After you unlock, the field you were typing in, such as the
composer or a search field, gets the keyboard back, and VoiceOver returns to the app.

### Chat backup flags on every item

Turning **Include chats in device backups** off now flags every chat file and folder on its
own, not only the store folder, so an item moved out of the store stays out of backups. Turning
it back on can no longer leave the activity log, heard peers, profile photos or voice note
transcripts included on the Mac, where an item reads as excluded while its folder is. Applying
the setting to 5,051 items takes about the same time as before (191 to 613 ms against 288 to
466 ms on the same Mac, within run-to-run noise).
### Couldn’t verify message

A received message whose signature can never be checked, because the data needed for the
check expired or was never saved by an earlier version, now reads **Couldn’t verify message**
with an info symbol and "MagHop lacks the data to check who sent this." instead of waiting for
the sender's identity forever. Message info shows **Couldn’t verify**, and the contact details
show it when it applies to the latest received message. Only checks that can still resolve,
for up to 7 days after arrival, keep the clock and **Waiting for sender identity**. At launch,
older unchecked messages without the data switch at once, whether or not the sender's key is
known. Both states keep the text visible, and Message info explains when MagHop can check a
signature. Invalid signatures still hide the body until **Show message**.

### Shared in chat playback and Show in chat

A file playing in **Shared in chat → Files** keeps playing when you open its details, where the
player shows the same position. Leaving the details, changing category or closing Shared in
chat stops it. **Show in chat** now carries a speech bubble symbol. The category selector
stacks its choices when they don't fit on one line.

### Server setup placeholders

The server address field of setup and of Add a server now shows `node.example` as its
placeholder. The address still starts empty and the port at 4242.
### iPad header, Chats footer, Settings and New chat

On iPad the conversation header shows the contact on the leading side, with a button to hide
Chats and Search, Info and More on the trailing side. Chats ends with your profile and a
Show my code button. Settings opens with a sidebar and Profile first in a wide sheet, and New
chat has Close and a bar with Show my code and Add contact. The selected chat and Settings
section use a solid blue, and the conversation keeps 20 pt margins beside Chats. iPhone is
unchanged.

### Contact status below the name

A contact's personal status now sits directly below their name in contact details, as centered
text above Shared in chat, in place of the separate Personal status card. One line under it
pairs a lock and **Shared privately**, or a globe and **Public**, with the current network
activity, and wraps onto two lines at large text sizes. The time the status was received or
announced is no longer shown or read by VoiceOver, which now reads the name, the status, its
source and the reachability in that order. The iPad inspector and contact sheet use the same
header, and the line moves onto two lines whenever it does not fit. New chat and Find by name show the short address
(first and last four digits) with the activity, such as "aa3c…8217 · Active", below the status.

### Play audio files from Shared in chat

In **Shared in chat → Files**, an audio file that passes MagHop's audio check now has the same
inline player as voice notes, right under its row: play and pause, seek on the waveform and
the speed control. Only one item plays at a time on the screen, voice notes included, and
nothing plays until you tap Play. Audio files stay under Files, and a file that fails the check
keeps the plain row with its details. The design boards still show audio files as plain rows;
this follows the owner's request and reuses the voice note player.

### Name the server during setup

Connect to a server now has an optional Name field after the address and port, built from the
existing server form (the setup boards have no mockup for it). The name is saved with the
server, and an empty name shows the host as before. The local network step shows the name
with the address and port below it.

### Shared in chat and safer file previews

Tap a conversation's name or avatar, then **Shared in chat** under the contact's name, to
browse the photos, files, voice notes and links of that chat, sent and received, newest first
and grouped by month. Each category has its own search. Photos open fitted with previous and
next, voice notes play inline with seek and speed, and links show their full address before
**Open link**. **Show in chat** jumps to the original message. The collection is built only
from what is already on this device: it never downloads a missing file or loads a link
preview. Messages behind an invalid signature and quotes in replies are left out, and the row
is hidden for blocked contacts.

Files now follow one preview rule, in Shared in chat and in the conversation: MagHop checks the
complete local copy and its real type first. Text files show as plain text, PDFs open locally
without following their links, and audio files play only after you tap Play. Any other file,
such as a GPX track, shows its name, type, size, sender and time. **File unavailable** appears
only when the local copy is gone. Save and share in the conversation work as before.

### Messages from new senders get verified

A message from someone this device has never heard announce used to stay at "Waiting for
sender identity", without a name or a profile photo, until that person happened to announce
again. The app now asks the network for the sender's announce as soon as such a message
arrives: one path request for a burst of messages, again after 2, 10, 30 and 50 minutes and
on a new connection while the message still waits, at most five times. When the announce
comes, the messages are verified, the sender's name appears, and profile photos, personal
statuses and delivery receipts that arrived early are applied instead of being dropped.

These messages now wait for the sender's announce for up to seven days, also across app
restarts: MagHop keeps a copy of at most 200 of them (20 MB in all, the oldest dropped first)
with the chat data, so they still get verified when the sender announces days later. After a
restart it asks the network once more for each sender. The copies are deleted as soon as the
message is checked, when it expires, when you block the sender or delete the chat, and with
the identity, and they follow your choice about chats in device backups.

A message that can no longer be verified, because it arrived before this change or its copy
expired, keeps "Not verified yet" but no longer says "Waiting for sender identity" once the
sender's announce is known.
### MagHop on iPad

MagHop now runs on iPad, in every orientation and in resizable windows (Split View, Slide
Over and Stage Manager). In a wide window Chats stays beside the conversation, and contact
details open in a side panel; in a medium window they open in a sheet; a narrow window or an
accessibility text size uses the iPhone layout. The open chat, its draft, reply, playback and
reading position stay as the window changes size. Settings, New chat, Add contact, Connection
and Show my code open in a sheet over the chat. With a hardware keyboard, Command-Return sends,
Return adds a line, and Command-N, Command-comma, Command-R and Command-I open New chat,
Settings, refresh the chats and show contact details; Shift-Command-F searches
the chats. Photos and files dropped on a
conversation go into the draft for review. iPhone is unchanged.

## 0.1.0 - 2026-12-20

### Licenses in Settings

Open Settings → Licenses to read the GNU GPL, the App Store exception and the notices
including the bzip2 license, even offline. The app bundles the same three files referenced
in the source headers.

### Release guide and release tool

`docs/releasing.md` describes who decides a release, how versions and build numbers work, and
the steps from TestFlight to the App Store. `tools/release.py` sets the version, raises the
build number, moves the changelog entries under the new version, commits, and creates the
release tag. It never pushes and never uploads a build.

### License: GPLv3 or later with an app store permission

MagHop is now licensed under the GNU General Public License, version 3 or any later version,
instead of the MIT License. LICENSE holds the GPL text, and LICENSE-EXCEPTION adds a permission
under section 7 that allows distribution through the Apple App Store and comparable stores when
the source is published. NOTICE, README and CONTRIBUTING follow.

### Chats search finds messages in every chat

The search field in Chats now also looks inside the text of all chats, following the
designer's Search in Chats boards. Below the chats whose name or preview matches, a Messages
section lists the matching messages, newest first, with the contact, the time and an excerpt
with the matched words in bold on the search highlight; a tap opens the chat centred on that
message, outlined, with the words highlighted. Unread scopes both sections. Matching ignores
case, diacritics and automatic photo file name labels. Blocked contacts, messages hidden
behind an invalid signature and voice transcripts are left out. An in-memory index per
identity, folded off the main thread after launch, keeps typing smooth: in a Debug test build,
one search over 20,000 messages in 200 chats takes about 3–4 ms (best of five runs), about
3.5 ms right after a message arrives, and folding all 20,000 texts once takes 180–640 ms on a
loaded machine. Scanning each conversation's folded texts as one buffer instead of one
message at a time took the search from 29 ms to 4 ms.
### Chats in device backups

Settings → Privacy → Backups adds Include chats in device backups. New installations keep
chats, contacts and attachments out of iCloud and computer backups; installations from before
keep what they already backed up until the owner chooses. Turning it off asks first, applies to
the next backup only and never deletes anything. The identity key, transcripts, profile photos,
heard peers and the activity log always stay out of device backups.
### Own resource flow control

Receiving a resource now uses MagHop's own flow controller (`ResourceWindowController`): EWMA
estimates of the round-trip time and throughput, an AIMD window with a slow start, and a
ceiling that keeps a round near 2.5 s. The window grows by a quarter per clean round until the
first loss instead of one part per round, so fast links reach the largest window (75 parts) in
about 15 rounds instead of about 70. Request packets, hashmap handling and retries are
unchanged; the interoperability tests with Python RNS pass in both directions. The stamp
mantissa table is now computed from its formula, and NOTICE carries the full bzip2 licence.

### Voice note transcription on this device

Voice notes can be turned into text on the device with Transcribe, or automatically for new
received notes once enabled in Settings → Voice notes. Transcripts stay local, are searchable
with Search in chat, and never appear in previews or notifications.

### Minimum system raised to iOS 26

MagHop now requires iOS 26 or later (it was iOS 17), and the package targets macOS 26 for the
tests and the command-line tools. The code paths kept for older systems are gone: the
bordered prominent fallback of the primary buttons (Liquid Glass is always available), the
SwiftUI drag behind swipe to reply (the UIKit pan is always used), and the keyboard and
end-of-conversation tracking that stood in for the scroll geometry measurements. Behaviour on
iOS 26 and later is unchanged.
### An open chat no longer re-renders on every announce

The chat's title and header read the model's whole peer list, and so did the conversation's
initializer, which the navigation stack runs again whenever what it read changes. Every announce
heard from any peer therefore rebuilt and rendered the open conversation, several times a second
on a busy network. A small observable now follows the peer list for the open chat and changes
only when this peer or its title changes; the header is its own view, so the link state and
last-heard tier re-render only the header; and the initializer reads its peer without observing
the list (`peerWithoutObserving`). On the simulator with the mock engine, 200 messages and an
announce every 100 ms, the open conversation now renders 0 times in 2 s once positioned; the
two earlier attempts below still rendered it 20 to 70 times in 3 s. A first attempt made the conversation view `Equatable` instead; reopened chats then
showed no messages on the owner's iPhone, so this version drops it and compares no view. On the
simulator, ten open, back and reopen cycles each positioned the conversation and rendered it.

### Skip pause applies to notes already played

With Skip pause at the start turned on, a received voice note that had already been played
still started at 0: a finished note stays loaded in the player, and replaying it resumed with
the range chosen when it was first loaded. The opening-silence detector was not at fault; on
two real phone notes it found the first sound at 1.0 s and 1.66 s and cut 0.8 s and 1.46 s. A
loaded note that is paused or finished now takes the current setting when it plays again, and
its bubble shows the matching duration.

### Opening pause suggestion at the first paused note

"Skip the pause at the start?" now appears at the first voice note with more than 1 s of
opening silence instead of after the third sent take, and a received note played with such a
pause counts too (owner's choice over the board). It still appears once; Turn On, Not Now and a
choice in Settings work as before, and the note that triggered it is never changed.

### Delete chat removes the row at once

After Delete chat, a conversation that had been started from New chat or Contact details stayed
in Chats as an empty thread until the app was relaunched: the in-memory list of started threads
(`ContactsModel.startedConversations`) still held it, and Chats shows started threads that have
no message yet. Delete chat now forgets the started thread too.

### New chat stays light with thousands of announced peers

New chat built one row per heard peer in a non-lazy stack, and rebuilt every section on each
announce, ordering thousands of candidates with a name comparison on every tie. The Active and
Heard earlier groups now show their 50 newest peers, with a note that the search reaches the
rest; rows are built lazily; and only the rows kept are ordered by name. No mockup sets a length
for Heard earlier, so the cap and the note follow the existing design system. Measured with
5,000 heard peers and 50 saved contacts (Debug, swift test on a Mac): building the sections went
from 287 ms to 20 ms, and a search from 273 ms to 15 ms. The notification snapshot no longer
traps on a duplicate peer record.

### Save and share voice notes

Touch and hold a voice note to find Save to Files and Share… above Message info; Message info
offers the same two actions under the audio, and VoiceOver exposes them on the message. They
appear only while the complete original is on this device, including audio that cannot play
here. The first export explains that copies outside MagHop survive removal of the original. The
file keeps the original bytes and format, is named after the original send time
(`Voice note – 16 Dec 2026 22.10.ogg`), and passes to iOS as one protected temporary copy that
is removed afterwards. A voice-only message no longer offers Copy.
### Conversations in arrival order, with the original send time

Conversations now show messages in the order they reached this device, instead of the order
they were sent. A message that waited on a relay lands at the bottom, where the reader sees it
arrive, instead of appearing above messages read earlier. Messages from one relay download
(the same inbox check, or relay messages within 2 seconds of each other outside a tracked
check) share one arrival and are ordered among themselves by send time, so a burst written
offline stays readable. Messages that came live are never grouped, and one of ours ends a
batch. A received message that took more than 120 seconds shows "Sent 08:46 · Arrived 09:41"
in place of its time ("Sent yesterday, 22:10" or "Sent Dec 15, 18:20" on another day),
stacked at accessibility text sizes; tapping it opens Message info, also at 2 to 5 minutes.
This replaces "Delivered later", following the designer's arrival order boards. Day chips,
the unread divider and the Chats list follow arrival too: a late message bumps its chat and
becomes its preview. Messages saved by earlier versions get an ordering time from their
receive time, or their sender time without one, and their conversation is saved again once;
nothing is lost.

### Chats stay fast with thousands of known peers

A Time Profiler trace from an iPhone 14 Pro showed that typing and scrolling stalled the main
thread for up to 1.47 s. Most of the time went into copying `StoredPeer` values while computing
conversation titles. To tell same-named peers apart, `titleName` scanned every known peer, and
it looked up the alias of each one with two more linear scans: the contacts and the peers. The
chat header, the conversation menu and every reply quote call it on each render, and a phone
that hears announces knows thousands of peers. `MessengerModel` now keeps a destination index
of `peers`, `ContactsModel` keeps one of the contacts, and the count of peers showing each name
is computed once per change of the peers or the contacts. Measured with 5,000 known peers
(Debug, swift test on a Mac): a title lookup went from 3.26 s to 1.7 µs, after a one-time
rebuild of 3 ms per change of the peer list. When the keyboard opens or the composer grows
while the reader is at the end of the chat, the latest message now stays just above the
composer.

### Voice notes from other LXMF clients play

A voice note received from another LXMF client showed "This voice note can’t be played".
Those clients send Opus in Ogg (`AM_OPUS_OGG`) like this app, but with 60 ms packets, while
the decoder was set to 20 ms packets and the system codec refused every other duration. The
decoder now reads each packet's duration from its TOC byte. Ogg Opus with 10, 40 and 60 ms
packets, an 8 kHz input, stereo, and a stream that mixes durations now decode; before, only
20 ms streams did. Audio in a format this app can't decode (Codec2, bare Opus profiles) names
the format, and a note that fails to play writes its mode, size and reason to the activity log.

### Typing and scrolling in a chat no longer lag

Every keystroke in the composer re-rendered the whole conversation. The draft was state of
the conversation view, and message rows, which carry many action closures, never compared
equal, so every visible bubble rendered again on every keystroke. Each keystroke also saved
the draft into an observed property of the model. The conversation reads that property when
it opens, so the navigation stack rebuilt the conversation too. The UIKit composer added for
image paste delivers each edit synchronously, which put all that work on the key press. The
composer's text now lives in its own observable object that only the composer and the
attachment tray read. The per-chat draft is saved as before, but it is no longer observed.
Rows compare by what they show. The text view no longer rebuilds its font or writes the text
back on each edit.
Measured on the iOS 27.2 simulator (shared M1 Mac) with the mock engine, a 200-message chat and
150 typed characters, before → after. Conversation bodies per keystroke: 2 → 0. Message rows
re-rendered per keystroke: 10–14 → 0. Main-thread time per keystroke: 17–21 ms → 15–16 ms
mean. With 0773625 the rows were already at 0, but one conversation body per keystroke was
left: ComposerBar received a binding made in the conversation's body, and making a SwiftUI
binding reads the current text. The composer now receives the draft object and makes the
binding itself.

Scrolling stuttered because every bubble had a SwiftUI drag gesture for swipe to reply,
attached alongside the scroll view's pan. From iOS 18 swipe to reply is a UIKit pan that
begins only for a rightward, clearly horizontal movement, so a vertical drag belongs to the
scroll view alone. iOS 17 keeps the SwiftUI drag.
### Release builds ship without the demo and debug paths (RM-070)

Release builds ignore every launch argument, `--mock-engine` included, and compile out the
mock engine, its demo network and the screenshot seeds, so the archive carries neither demo
code nor sample data. The version and build number now live in `App/Version.xcconfig`, the
Release configuration states its optimization, dSYM and stripping settings, and
`App/ExportOptions-AppStore.plist` with the "Release builds and TestFlight" section of
TECHNICAL.md describes how to archive and upload.

### Reply to a message and react with emoji (RM-081, RM-076)

Swipe right on a message, or choose Reply, to answer it: "Replying to …" shows above the
composer with Cancel reply, and the reply bubble quotes its original, which a tap scrolls to
and outlines, with Back to reply. Touch and hold a message for the quick reaction bar (six
emoji and More reactions, the full emoji keyboard) above the message actions. Reactions show
as a chip in the bubble's corner, with a clock while sending and Try again after a failure;
the chip opens Reactions, where your own row removes yours. Blocked chats keep their chips
read-only. Reaction alerts are quiet. Demo mode replies and reacts to our own messages, and
`--screen reply-strip`, `reply-quote`, `reaction-bar`, `reaction-chips`, `reactions-sheet` and
`reaction-failed` open the states for screenshots.
### The inbox progress bar moves while a message is on its way

The bar under "Downloading messages…" counted whole messages, so a single message, or a batch
that a relay sends as one resource, jumped from empty to done at its end, however long the
transfer took on a multi-hop path. The engine now also reports how much of the response in
flight arrived (`InboxSyncState.transferring`, at most every 0.25 s), and the bar adds that share
of the batch to the messages completed. An advertised response shows a small sliver before its
first part, the bar never goes back within a check, and a resumed check goes on from the count
of the interrupted one ("8 of 12") instead of restarting at "0 of 4". The "N of M" count still
moves per message, and progress stays silent for VoiceOver.
### Offline messages follow the current route to the propagation node

MagHop now keeps the relay identity when the TCP server changes. It asks for a current
path before a deposit or an inbox check, even with one server online. A stored announce
can identify the relay. Only a live connection can supply its next hop.

If the next hop changes, MagHop replaces a pending handshake and keeps active transfers.
A repeated signed announce can update the route in the store. A new route can resume an
inbox check and a queued deposit. A shared handshake timeout counts once. The existing path
request rate limit still applies.

A relay path that does not arrive within 5 s counts as one relay failure, like an unanswered
handshake, so the relay backs off for 5 minutes, doubling up to 60. Any current path after
that waives the back-off at once. The 5 s wait now starts when the paced path request leaves,
not 3 s earlier at connect, so a relay that answers in time is not reported as not responding
at launch. With the production gates (45 s path request gate, 5 s wait, 60 s automatic checks)
and a relay that never answers, a simulated hour on a manual clock
(`RelayRouteTests.silentRelayBackoff`) sent 39 path requests before this change and 4 after
(at about 0, 5, 15 and 35 minutes).

In one loopback comparison with the same relay, the old client needed two link requests
and 6.06 s to retrieve one message. The new client needed one request and 3.04 s.
The test used the default 3 s delay for path requests and a 6 s handshake timeout.
The old client retried immediately after the timeout at the user's request.
A stored route that still works also needs a fresh response after a reconnect.
These times measure the test scenario only.

### Inbox downloads resume after an interruption and lose less on a drop

A check cut off by a lost link or connection, a suspension or an engine stop, with messages left
to download, now resumes at once on the next connect instead of waiting up to 5 minutes for the
periodic check. It still respects the relay back-off, and stops resuming at once after 3 failed
resumed checks within 30 minutes. The wish is saved with the pacing state, together with the
transient IDs of the latest 2048 downloaded messages, so a relaunch neither downloads them again
nor leaves them on the node: they go out as `haves`. A pacing file without these fields reads as
none.

Download requests now carry a transfer limit of 256 KB (raised to the node's announced
per-message limit plus 1 KB) instead of 1000 KB: an LXMF node then sends large messages one per
response while text messages still come 10 at a time, so a link drop, which restarts the
response in flight, costs at most about one large message. Each batch is acknowledged by the next
request, and the last one by a reference-style purge request `[nil, haves]`. The app confirms
each downloaded message only after writing it (`InboxStorageConfirming`): until then the node
keeps it, so a message that could not be saved is downloaded again. A new vector
(`download_batch_int_limit`, `tools/gen_propagation_vectors.py`) checks the batched request
bytes and the node's skipping against LXMF 1.3.2.

Measured with the reference node's batching rules (`InboxBatchPlanTests.redownloadedBytes`) on
an inbox of 6 text messages of 600 B and 4 pictures of 200 KB (803,600 B), with one link drop:

| | Downloaded again, drop at 60 % | Received in all | Requests | Mean over drop points every 10 KB |
| --- | --- | --- | --- | --- |
| Before (10 per request, 1000 KB) | 482,160 B | 1,285,760 B | 3 | 405,000 B |
| After (10 per request, 257 KB) | 78,560 B | 882,160 B | 6 | 102,300 B |
### Whole photos in chat (RM-084)

Sent and received photos are no longer cropped to a 120–220 pt fill frame: each is aspect-fit
with one scale factor on its upright pixel size, at most 280 pt wide (less in a narrow column),
at most 336 pt or half the window high, and never above one pixel per pixel; a photo smaller
than 44 pt keeps its pixels inside a 44 × 44 pt button. The upright size and EXIF orientation
are stored with new photo records (older records read them once from the file header), so a
bubble keeps its final size while the display copy is downsampled off the main thread to the
fitted size times the display scale and cached by attachment, orientation and target pixels.
Captions widen a narrow photo's bubble with the photo centered. The full-screen viewer decodes
its own copy, opens at fit on black, and supports pinch around the fingers (1–5×), double-tap
(fit and 2.5×), pan, keyboard zoom and VoiceOver zoom; Share and Save to Photos use the original
attachment. The LXMF image field carries no dimensions, so an incoming photo keeps the Incoming
attachment card until the verified message arrives. The wire format is unchanged.

Measured on an Apple silicon Mac with a 1600 × 1200 JPEG (ImageIO, 30 runs): the main-thread
cost of a photo's first display went from 9.9 ms (synchronous read and decode at 1600 px) to
0.1 ms (header read, older records only; none for new records), with the 16.4 ms decode at
840 × 630 px moved off the main thread. Each cached display copy shrank from 7.7 MB to 2.1 MB.

### Delivery path screen in contact details (RM-082)

The Delivery path row of contact details now opens a passive screen with the current path to
the contact: the path entry of the current server session (never the hops of an announce), the
server that heard it (a button to Connection), the next hop by its short hash and, when a relay
or peer of the same identity announced one, its name, the hops left as one dashed "+N more
hops" gap, the learned or confirmed time, the expiry, and the round-trip time of an open contact
link. The server and the next hop are combined only when the server's signed tunnel synthesis
proved its transport id (`EngineCore.Connection.serverTransportID`, new). Recent deliveries show
the recorded method of our latest messages, and a relay delivery opens that relay read only.
Find a new path asks once through the engine's path request gate and pacing
(`DeliveryPathInspecting.lookUpPath(for:)`), coalesces taps, accepts only a path learned or
renewed after the request for the same contact and identity, keeps a valid path on a timeout,
and is disabled until the engine allows another request. Blocked contacts lose the evidence and
the late results. The wire format is unchanged.

### The first announce after a reconnect waits the full announce interval

After a reconnect or a relaunch, the first automatic announce on a server waited until 10
minutes (`AnnounceSchedule.minimumInterval`) had passed since our last announce there, so a
connection that dropped every few minutes announced more often than the periodic 15 minutes.
`EngineConfiguration.reconnectAnnounceGap` is now optional and, when unset, follows
`announceInterval` (`effectiveReconnectAnnounceGap`): the first announce after a reconnect
comes when the next periodic one would have, also with a user-set interval. With periodic
announces off the gap stays 10 minutes; zero still announces after every connect. The time of
the last announce per server is already saved in `pacing.json` and is restored at launch; a new
test checks that it survives a save and a reopen of the store. A server never announced on
still gets the announce 2 s after connecting, and Announce now is unchanged.

### Reconnects recover from drops quickly, with short capped pauses

On a real iPhone the servers often read "Reconnecting" with the next retry minutes or hours away.
The causes, and what changed:

- Every session shorter than 25 s that the engine did not close counted as a short session,
  including the ones lost on our side (Wi-Fi to cellular, a socket reclaimed while the app was
  suspended, a timeout). A Python backbone sees no close for those until its own TCP timeout
  (24 s or more), so they are no flaps there. Now only a close sent by the server (end of stream
  or reset) counts as a short session, a refusal or a block sign.
- A public hub at its limit of 2 short sessions was paused until the count expired: 12 hours.
  A host at its limit now pauses 60 s, doubling per extra short session up to 5 minutes, for
  public hubs and LAN nodes alike (LAN nodes paused 120 s up to 15 minutes).
- Two instant closes without a byte blocked a public hub for 12 hours. A backbone that blocks an
  address closes its connections before they become sessions (`incoming_connection` returns
  before a `BackboneClientInterface` exists), so an attempt neither counts as a flap nor extends
  the block: the engine now checks again after 5 minutes. Saved longer blocks are cut to 5
  minutes at the next start.
- The backoff doubled from 1 s to 60 s, and to 600 s for a server that refuses the client;
  starting the engine again kept it. It now follows 1, 2, 5, 10, 30, 60 s (±20 % jitter), and
  120 then 300 s only for a refusing server.
- A return to the foreground left a retry that was still ahead to the backoff, and a change of
  the network path only waived pauses (public hubs after 30 s). Both now reset every backoff and
  refusal count, give each paused server one careful attempt, and reconnect every waiting server
  at once, at least 3 s after its previous attempt (`reconnectMinimumGap`).
- The "next retry" time includes the spacing of public hubs, so it is when the socket opens.

Waits before attempt N after failures in a row (no jitter), from `ReconnectBackoff` and
`ReconnectScheduleTests`:

| Failure in a row | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9+ |
|---|---|---|---|---|---|---|---|---|---|
| Drop, before | 1 s | 2 s | 4 s | 8 s | 16 s | 32 s | 60 s | 60 s | 60 s |
| Drop, after | 1 s | 2 s | 5 s | 10 s | 30 s | 60 s | 60 s | 60 s | 60 s |
| Refusing server, before | 1 s | 2 s | 4 s | 8 s | 16 s | 32 s | 64 s | 128 s | 256, 512, 600 s |
| Refusing server, after | 1 s | 2 s | 5 s | 10 s | 30 s | 60 s | 120 s | 300 s | 300 s |

| Pause | Before | After |
|---|---|---|
| Public hub, 2 short sessions closed by the server | 12 h | 60 s, then 120, 240, 300 s |
| Public hub, 2 sessions lost on our side | 12 h | none (1 s backoff) |
| LAN node, 4 short sessions | 120 s, up to 900 s | 60 s, up to 300 s |
| Hub block sign (2 instant closes) | 12 h public, 15 min LAN | 5 min |
| Return to the foreground while waiting | rest of the backoff or pause | at once (3 s gap) |
| Network path change while waiting | rest of the backoff; pauses after 30 s | at once (3 s gap) |
| Relaunch with a saved block | up to 12 h | up to 5 min |
### Conversations in send order (RM-074)

Conversations are shown in the order the messages were sent: a received message by the LXMF
time its sender wrote, ours by the time we wrote it. A sender time more than 10 minutes ahead or
more than 400 days old falls back to the receive time, and the original times stay in Message
info. Ties break by arrival, then by message hash, so the order never depends on how the
messages arrived. A message that took more than 2 minutes and lands above messages that arrived
before it shows "Delivered later" next to its time, and the conversation keeps the row being read
in place when it inserts above. A late message inserts by binary search; a conversation file is
checked in one pass at load and sorted only when an earlier version saved other ties. Unread
counts, the unread divider and the Chats preview and order are unchanged by late old messages.
### Replies and reactions core (RM-081, RM-076)

RNSKit reads and writes replies and emoji reactions in the standard LXMF 1.3.2 fields
(`FIELD_REPLY_TO` 0x30, `FIELD_REPLY_QUOTE` 0x31, `FIELD_REACTION` 0x40), with our own
`rnskit.reaction.v1` removal in the custom fields, checked against vectors from
`tools/gen_reply_reaction_vectors.py`. MessengerCore sends replies with a stored reference that
survives Try again and relaunches, resolves quotes within the conversation, and keeps one
reaction per person per message with pending, failed and Try again states, author ordering,
block handling and quiet reaction alerts. No UI yet; see TECHNICAL.md.

### Settings order and notification previews (RM-030, RM-031)

Settings starts with the Profile card, then Preferences (Appearance, Notifications, Privacy,
Help), Connection and Identity. Settings → Notifications shows the system permission with Enable
notifications, Open Settings or Manage in Settings, and links to Settings → Privacy →
Notification previews: Name and message (default), Name only or No preview, with a sample alert
that updates at once, VoiceOver text included. The choice is applied in the MessengerCore
notification builder, never asks for permission, and a stricter choice removes the alerts
already delivered. App Lock no longer hides previews: its settings explain When you switch apps
with a miniature app switcher card, and the cover still appears at once, even during Lock after.

### Blocking and reporting core (RM-064)

MessengerCore blocks LXMF destinations locally (`block`, `unblock`, `isBlocked`, per-identity
`blocked.json`): traffic from a blocked destination is dropped before it is accepted, in RNSKit
(`LXMFSourceFilter` in `LinkResponder` and `LinkTransfers`, before the proof) and in the engine
for every route, and nothing is sent to it. Chats, unread counts, notifications, receipts,
profile photos and statuses skip blocked destinations. Abuse reports are built locally
(`ReportBuilder`), reviewed in full and submitted to the report service with the identity key, a
proof of work and a signature (`HTTPSReportSubmitter`). The encrypted identity backup moves to
format version 2 with the block list; version 1 files still restore. No screen shows it yet: see
docs/blocking.md.

### Personal status core (RM-063)

RNSKit reads and writes private personal statuses (`LXMFPersonalStatus`: kinds 4 to 6 of the
`rnskit.profile.v1` profile messages, announced by the profile marker at version 2) and the
public status extension that some LXMF clients put in the fourth element of their
`lxmf.delivery` announce application data (`PublicStatusExtension`); our own announce is
unchanged. MessengerCore shares the owner's status with MagHop peers that read statuses, as the
audience allows (My Contacts, Everyone I chat with, Nobody), with coalesced saves, versioned
removals and a recheck before every send; it keeps peers' private statuses and public ones (24
hours) in `statuses.json`, and logs the exchange without its text. No screen shows it yet: see
docs/personal-status.md.

### Peers: 5000 peers stay cheap per announce, per save and per eviction

`MessengerStore` keeps the peer list in display order as peers change (binary search, one peer
moved or replaced in place) instead of sorting all of them on every read, so the app model's
`reloadPeers()` after each announce no longer sorts 5000 peers on the main actor. The order and
the change notifications are the same. The scheduled save (2 s after a burst of announces)
writes `peers.json` on the store's serial background queue, atomically as before; `flush()`
waits for a write still running and retries one that failed, so `saveNow()` and the flush
points (background, identity deletion) keep every change. The file format is unchanged.
`PathTable` evicts its one excess path with a single scan instead of sorting all 8192 entries
(the other 8192-entry tables already did).

Measured on a remote Mac (`swift test`, debug, 3 runs each, `PeerIngestBenchmarkTests` and
`PathTableEvictionBenchmarkTests`):

- 1000 announces of known peers into a store with 5000 peers, each followed by reading the
  sorted list (all on the main actor): 23.0–24.3 s before (about 23 ms per announce), 0.31 s
  after (0.31 ms per announce).
- The save that follows: 50–53 ms on the main actor before (sort, encode and write of the
  3.0 MB `peers.json`); 0.07 ms on the main actor after, plus 26–27 ms on the background queue.
- 1000 new destinations into a full 8192-entry path table (one eviction each): 47.7–48.0 s
  before (about 48 ms per eviction), 3.1–3.2 s after (about 3.1 ms per eviction).

### The app is now called MagHop

The iOS app is renamed MagHop, following the designer's naming rules (design commit 871998b):
home-screen name, bundle name, app lock, settings, notices, the Face ID usage description, the
contact card seal, the share text ("Add me on MagHop"), the shared files `MagHop-contact-card.png`
and `MagHop-activity.txt`, the activity log header (app name, version and build), "Set up
MagHop" after deleting the identity, and the suggested backup name `MagHop identity.reticulumbackup`.
The Xcode project, target, scheme, product and folder are `App/MagHop.xcodeproj`, `MagHop` and
`App/MagHop/`; the bundle identifier is `com.valeriogioia.maghop` (Background App Refresh task
`com.valeriogioia.maghop.refresh`, backup type `com.valeriogioia.maghop.identity-backup`, log
subsystem `com.valeriogioia.maghop`, Keychain service `MagHop`). The app's copy of the design kit
uses the kit's new names (`MagHopStyle`, `MagHopPrimaryButton`, `.magHopAppearance()`, ...); the
appearance key stays `reticulum.appearance`, shared with `Settings.bundle`. "Reticulum" stays where
it names the network, its servers and interfaces, or identity keys. The new bundle identifier
starts with an empty sandbox and there is no migration: move the identity with an encrypted
backup. The backup format and the `.reticulumbackup` extension are unchanged, and restore opens
backups under any name, including the earlier `Reticulum identity.reticulumbackup`.

### Peers: forget strangers after a day, keep up to 5000 (RM-056, RM-057)

A peer that is not a saved contact and has no conversation is now forgotten
when it was not heard for a day (at launch, then hourly), and the peer list holds up to 5000
peers (was 500): going over evicts the strangers heard least recently down to 4000. The engine's
peer table, path table, announced keys and per-server heard lists hold up to 8192 (were 2048 and
4096). `peers.json` and `heard.json` keep their format.

Store with 5000 peers (about 300-byte announces) and 5000 `heard.json` entries, on a remote Mac
(`PeerCapacityBenchmarkTests`, `swift test`, debug, median of 3): opening the store (both
files) 33 ms; decoding `heard.json` alone 8 ms (17 ms before, when the 4096 cap sorted the
entries to trim them); sorting the peer list 23 ms; writing `peers.json` 68 ms. `peers.json` is
3.0 MB, `heard.json` 0.3 MB.

### Activity log: filtering cached outside the view body

The activity log screen filters the events in `ActivityLogResultsCache` only when the events, the filters or the contacts change, and draws a bounded page from the cached results; `ActivityLog.latestID` is stored instead of scanning every event. 20 redraws over 5,000 events on a remote Mac (`swift test`, debug): with the search "north", 4.968 s before, 0.255 s after (one filter plus 20 pages); without a search, 0.067 s before, 0.037 s after.

### App lock with a PIN and Face ID

Settings → App lock turns on a 6-digit PIN (asked twice), optional Face ID, and a grace period
(Immediately, 1, 5 or 15 minutes). Only a salted PBKDF2-HMAC-SHA256 hash of the PIN is kept, in
the Keychain (this device only). After 5 wrong PINs the next attempts wait 1, 5, 15 and 60
minutes, also across relaunches; nothing is wiped. The engine keeps running behind the lock,
the app switcher shows the launch canvas, and notifications say only "New message".

### Import an existing Reticulum identity

First launch offers **Import identity** below Restore from backup, and Settings → Identity offers
**Import identity…**. Both read a key file made by another LXMF client or the Python tools from
Files: the 64-byte private key of `RNS.Identity.to_file`, or the same bytes as hexadecimal,
Base32 or Base64 text (`IdentityKeyImport` in RNSKit). Input is bounded to 4 KiB, decoded
strictly, and refused with an all-zero half; both key pairs are derived and exercised before the
LXMF address and identity hash are shown for confirmation. From Settings the import replaces the
identity through the deletion path (`IdentityRemoval.replace`, all or nothing) after the deletion
alert's confirmation with **Back up first**. `messengerctl import-identity` checks a key file
offline. Vectors: `tools/gen_vectors.py --identity-files`
(`Tests/RNSKitTests/Fixtures/identity_file_vectors.json`, RNS 1.6.2).

### Activity log: shared date formatters

`ActivityPresentation` reuses its date formatters instead of creating one per call. 10,000 calls of `ActivityPresentation.time` on a remote Mac (`swift test`, debug): 1.504 s before, 0.019 s after (about 80x).

### Hub guard: sessions cut by process death, public hubs, hub blocks

The engine now counts sessions cut by the end of the process (reinstall, terminate, swipe-away,
background kill) at the next launch, pauses public hubs after 2 short sessions (local hosts after
4), waits 30 s after a launch or a return to the foreground before connecting to public hubs,
detects a hub that already blocks the network (two instant zero-byte closes) and leaves it alone
for 12 h, keeps this record across reinstalls (file plus keychain mirror), lets "Retry now" and a
change of the local network path give paused servers one careful attempt, and refuses public hubs
in simulator builds unless `RETICULUM_ALLOW_PUBLIC_HUBS=1`.

Bench (`tools/hubguard_bench.sh`, a remote Mac, local Python rnsd 1.6.2 with a `BackboneInterface`
at its defaults): 10 rapid process kills, each spawning `messengerctl` against the backbone and
killing it with SIGKILL after 3 s, 1 s apart.

| Build | Runs that connected | Flaps counted by the backbone | IP blocked |
|---|---|---|---|
| Before (6f083ce) | 10 | 6 (then 9 connections refused) | yes, at the 6th kill |
| After, local host (limit 4) | 4 | 4 | no |
| After, as a public hub, no launch delay (limit 2) | 2 | 2 | no |
| After, as a public hub, 30 s launch delay | 0 | 0 | no |

With the IP already blocked by another client on the same network (six 1 s sessions first), one
25 s run of the old engine made 4 more attempts that the backbone refused; the new engine made 2,
logged `SHORT SESSION 127.0.0.1 blocked by hub until …` and stopped for 12 h.
