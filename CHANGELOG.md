# Changelog

## Unreleased

## 1.2.0 - 2027-01-01

- iPhone and iPad: **Instant notifications** tell you about a new message while MagHop is closed. MagHop’s
  server links your address to your device and asks Apple to show "New message". It sees when a message
  arrives for you and how large it is, and can’t read it. MagHop first shows **Get messages sooner**, which
  explains this, once after the setup or after the update. Nothing is sent before you tap **Continue**. Turn
  it off at any time in **Settings → Notifications**, and the server removes the link; so does deleting your
  identity. Receipts, reactions, profile photos and statuses don’t ring when the sender has Instant
  notifications on too. It works for messages that pass through MagHop’s server; others arrive as before.
- iPhone: a new first setup. It explains what your identity is, asks for a name, connects you to Prometheus
  One with one tap, and then helps you add a friend or show your code. If you close the app halfway, it
  goes on where you left. iPad, Mac and iPhone Duo keep the setup they had.
- Your personal status can be public. Choose **Everyone** in **Status privacy**, and anyone on the network
  can read it, including servers and people without MagHop. A public status isn’t encrypted. **My Contacts**,
  **Everyone I chat with** and **Nobody** work as before.
- A new identity starts with the public status "Hello! I’m using MagHop". The setup tells you before you
  continue, and you can change or clear it in **Edit profile**. If you already use MagHop, your status and
  who can see it stay as they are. An imported or restored identity starts without a status.
- **Edit profile** says who can see your status. The editor shows it next to the text, and a new choice
  applies only when you save, now also in the Settings window on the Mac. On iPad it opens in a small panel
  over **Settings**, where the profile has **Status privacy** as well, and what you typed stays when the
  window changes its size or the iPad turns. When you change or clear a public status, it tells you how
  long the old one may stay visible.
- With very large text, or with **Reduce Transparency**, the page no longer shows through behind the
  buttons at the bottom of **Connection**, the status editor and the first setup.
- When the first server does not answer, or local network access is off, the setup now has **Open chats**
  too. Before, you had to close the app and open it again to get to your chats. MagHop goes on trying to
  connect, and Chats says **Disconnected** until it works. On iPad and Mac the problem has a small panel of
  its own; on the Mac, closing the window does the same as **Open chats**. With very large text the
  buttons scroll with the page.
- Mac: **Offline delivery** at the end of the first setup opens its screen over your chats. Before, a click
  on it did nothing.
- Mac: VoiceOver can press the options of **Choose a server**, the contact's name above a chat, **Copy
  address**, the themes in **Appearance**, the choices of **Status privacy**, the files of a message and
  several other buttons and links. Before, the press did nothing.
- iPad and Mac: tap **Disconnected** in Chats to see why your server can’t be reached, and what you can do.
  The panel closes by itself once MagHop is connected.
- **Edit server** opens with the values of the server that failed, and **Back** returns to the problem.
  **Choose another server** offers Prometheus One or a server of your own in its place. Your other servers
  and your notification settings stay as they are.
- While local network access is off, MagHop stops trying that server after about two minutes. It tries once
  more each time you come back to the app, so it connects as soon as you turned the access on. Other
  servers are not interrupted.
- iPad: in a wide window, **Settings → Profile** shows your name and status with their values, and who can
  see your status and photo together under **Sharing**. A public name you are typing stays when the window
  changes its size or the iPad turns.
- Two people who write to each other for the first time no longer send their personal status twice while
  the first copy is still on its way.
- When someone shares a personal status publicly and also with you, the newer one shows. Before, the one
  shared with you stayed, however old it was. When both are the same, it says **Public**.
- While MagHop looks for a contact, the line below a message no longer changes for a moment to say that the
  attempt is over, just before the next one starts. It could happen when a search ended at the wrong
  moment, and again and again in the first minute after a change of the network, for example from Wi-Fi to
  mobile data.
- iPad: in a small window, the menu of the topmost message opens below the buttons of the window. Before,
  they covered a part of its first emoji.
- iPad: a chat keeps its place when the window becomes wider or narrower and the list of chats comes or
  goes. Before, reading older messages in a narrow window, the chat jumped to its end when the window
  became wider. When the width changed just as a chat opened, it could also land near its beginning.
- **Jump to latest message** no longer flashes when a chat opens, or when a message arrives or you send
  one at the end of a chat.
- On **iPhone Duo and iPad**, a search result no longer slips out of view when you open, close or fold the
  device, or change the width, just after the chat opened at it.

## 1.1.0 - 2026-12-31

- A contact without a photo has the same avatar color everywhere, the one it has in Chats. Before, in the
  Pop theme, Contacts, New chat, contact details, Connection and a few other screens used other colors,
  and on iPad the color changed while the chat was open beside the list.
- A line break in the message field no longer leaves an empty row below the text. Send stays beside the
  last line, as it does when a long text wraps by itself.
- On iPhone and iPad, the fifth line in the message field is no longer cut at the bottom.
- Touching and holding a message on a link opens only the message menu. Before, on iPhone and iPad, the
  link opened as well when you lifted the finger. A short tap still opens it. The same goes for email
  addresses, phone numbers, the quote of a reply, photos, videos, files and voice notes.
- Jump to latest message: when you scroll up in a chat, a round button with a down arrow above Send
  takes you back to its end. It works also when no message has arrived, and leaves your draft and the
  keyboard as they are. "2 new messages" still goes to the first new one, and no longer has an arrow.
- At large text sizes the words of **2 new messages** no longer touch the edge of the button when they take
  two lines.
- Messages that arrive in quick succession are followed when the chat is at its end, also while it
  opens. Before, the chat could stop and count them as new messages below.
- A chat that scrolls to its end, for a message you send or one that arrives, corrects itself when it lands
  too far down, with empty space above the message field, or a little to the side. Before, it corrected
  itself only when it stopped short of the end.
- On a very busy device a chat could reach its end without noticing. **Jump to latest message** then stayed
  on screen, and the next message was not followed until you scrolled. The chat now checks again.
- On a half-open iPhone Duo that is very busy, a chat at its end no longer goes back for a moment to an
  older place when the keyboard opens.
- A chat no longer opens with its last message behind the message field or the panel of a blocked contact.
  It could happen when the app started slowly, above all with large text.
- **Back to reply** and search results show the whole message when it is the first unread one. Before, the
  line "2 unread messages" took its place in the middle, and the end of a long message or of a photo
  stayed behind the message field.
- **My contact card** and the picture you share show your full LXMF address on one line. Where the screen
  is too narrow or the text large, the address takes two lines of 16 digits, or more, and never gets
  smaller or cut. The line above the address no longer touches its label.
- **Active peers**, in **Connection**, in a server's details and while you search, shows a person's status
  under the name, also of people who are not in your contacts. The time you last heard them then stands
  beside the name. The sheet of a person shows the status in full, with **Public** or **Shared privately**.
  Nothing is asked of the network for it, and a search still looks only at names and addresses.
- Mac: an open chat follows the messages that arrive while the display is asleep. Before, it stayed
  behind and no longer followed new messages after the display woke up.
- iPad and iPhone Duo, open: the menu of a held message opens at the message. Before, it opened at the edge
  of the window, on iPad over the list of chats.
- iPhone Duo, closed: a video in a chat stays inside its bubble. It was wider and ran under the buttons
  at the edge of the screen.
- Typing with large files attached is quicker: the size of the message is counted without packing the
  files at every keystroke. Median time for that with 20 MB attached, over 60 characters (debug build on
  a Mac): 3.9 ms before, 0.11 ms after.
- Long chats scroll more smoothly, above all with voice notes. Measured in the iPhone simulator, 300
  messages at 3000 points a second, work for each frame: with voice notes only 9.8 to 5.8 ms on average,
  and frames over 16.7 ms from 7.4 to 0.4 %; in a mixed chat 4.3 to 3.8 ms, and 1.1 to 0.3 %.
- A message is no longer shown twice to the recipient when it arrived, its confirmation got lost, and
  MagHop was closed and opened again before the next attempt. In that case it happened to about one
  message in fifty, and to any message if MagHop was ended within two seconds after Send. The
  correction applies to messages written from this version on.
- When MagHop comes back after a pause and its connection turns out to be dead, it announces you again as soon
  as it is reconnected. Before, an announce sent into the dead connection counted as sent, and the next one
  waited up to 15 minutes. The same goes for an announce lost while the network was out of reach.
- Setting the clock of the device back no longer delays your next announce by as much.
- Without a network, for example in airplane mode, a new message says **Queued** and goes out when the network
  is back. Before, it could say **Sent** at once although nothing had left the device, and MagHop still
  showed itself as connected.
- A message on its way to a relay goes on with the copy it already had after MagHop was in the
  background, and with **Try again**. Before, it started from the beginning: it tried the recipient
  directly once more, and the relay could keep the same message twice.

### Share and remove contacts

- **Share contact** sends the card of a saved contact to another one. It is in the menu of a contact in
  **Contacts** and at the end of a saved contact's details. You see the card first: only the name the
  person announces and the LXMF address go out, never your own label, the photo, the status or a note
  about a block. You choose one recipient among your contacts, with those you wrote to last on top.
- A card you get shows the name and the address with **Add contact**, or **View contact** when you have
  that person already. Nothing is saved before you review the address and press **Save contact**; a label
  you chose and a block stay as they are. Until the signature of a card is verified you see only
  **Contact details hidden**, also in Message info, and a report can never include it. Chats shows
  **Contact ·** with the name. Other LXMF apps show the card as a text with the address.
- **Remove from Contacts** takes a person out of your address book, from the menu of a contact in
  **Contacts** (touch and hold, or a secondary click or Shift-F10 on the Mac) and at the end of a saved
  contact's details. Messages, media and blocks stay, and the person can still write to you. They no
  longer get the profile photo and the status you share only with contacts. When the change cannot be
  saved the contact stays, and you can try again. The same menu has **Message** and **Copy address**.
- An LXMF address inside a message has digits of the same width, also in Message info and in a report. It
  stays on one line, or takes two lines of 16 digits where the bubble is narrower, and more with the
  largest text. Before, iPhone broke it anywhere and added a hyphen that is not a part of it.
- Two people whose names look the same also show the end of their address in Chats when the names differ
  only in invisible characters, case or accents. Before, such a name could pass for somebody else's.

### Photos and videos go out at once

- You can send a photo or a video at once, also while MagHop still prepares it. The composer no longer
  shows a progress bar. If there is still work to do, the message says **Preparing video…** or
  **Preparing photo…** in the chat and goes out by itself when it is ready. You can write the next
  message meanwhile, and closing MagHop does not lose it: the preparation goes on at the next opening,
  within the 24 hours of the message.
- If such a message cannot go, it says why below its bubble and nothing is sent. **Try again** prepares
  the same message again. **Edit draft** brings the text, the video or photo and the files back into the
  composer, for example to shorten a video that is too large.
- If a video turns out to be larger than your relay takes, MagHop asks **Send directly?** on the message
  and waits for your answer.

### Short texts reach Offline delivery sooner

- When a contact does not answer, MagHop now gives a short text to **Offline delivery** after about 3
  seconds instead of 10, and keeps trying directly as before. Short means up to about 200 characters, or
  fewer with accents, emoji or a quoted message. Longer texts, photos, videos, files and voice notes
  still wait 10 seconds. If your contact usually takes longer to answer, MagHop waits longer too.
  In a simulated network, a short text to a contact who was away was on the relay after 4 seconds instead
  of 11 (medians of 100 texts each). Of 200 texts to a contact known to answer after 1 to 4 seconds, none
  was stored on the relay. The first texts over a very slow radio also go to the relay, until MagHop knows
  how long the answers take. Your contact sees each message once.

## 1.0.0 - 2026-12-28

- A search result and a tap on the quote of a reply now bring you to the message, however far it is. In a
  long chat the message was often not found, and the chat stayed where it was or opened at another
  place. On iPhone, iPad and Mac.
- On the Mac, a version of MagHop signed for the App Store keeps your identity when it replaces one you
  built yourself. It moves the identity and the app lock PIN to the Keychain, and never offers a new
  identity because it cannot read the old one. At the first launch macOS asks whether MagHop may use the
  data of the other version: choose Allow. Make an identity backup before.
- On the Mac, a chat at its end stays there when you add a photo, a video or a file or write several
  lines, and when a message arrives. Before, the composer grew over the last message, and a new message
  stayed below it. A chat you scrolled up still does not move.
- A message to a contact who is away goes to **Offline delivery** after 15 seconds at most, also when the
  last known path to the contact is long. A video of 1.8 MB to a contact 15 hops away waited 76 seconds
  on "Trying to reach" before; now it waits 15. Up to 4 hops it is 10 seconds, as before. A slow route on
  which the contact answered before still gets the time it needs.
- Videos recorded with the iPhone camera no longer stop with **Couldn’t prepare video** when **Remove
  metadata** is off. The camera’s notes about each moment, such as how you held the phone, start a
  little before the picture, and MagHop took that for lost metadata. Date, place and camera details are
  kept as before. If only such notes cannot be copied, the video is sent without them. Captions that
  would be lost still stop it. Shortened videos and videos with captions from other apps had the same
  problem.
- MagHop could close by itself, in rare cases, when a video was cancelled or failed while it was prepared.
  It no longer does.
- When a video cannot be prepared, the **Activity log** says which check stopped it, with a short code. It
  never has the name, the place or the content of the video.
- A contact who has been away for hours no longer shows as active or heard recently only because you
  wrote to them. A server can answer with an old announce of the contact, and MagHop now shows when
  the contact was really heard. Messages leave as fast as before.
- **Contact details** opened from an active peer, in **Connection** or in a server's details, now open
  **Delivery path** and **Shared in chat**. Before, a tap on them did nothing. The same goes for a
  contact you just saved or found with **Add contact**, and for a person you unblock from **New chat**.
- During the setup, **Offline delivery** in **Connection** now opens. Before, a tap on it did nothing.
- On iPhone and iPad the screen no longer locks by itself while MagHop sends a message, sends or receives
  a file, a photo, a video or a voice note, or downloads the messages that waited for you. As soon as
  that is done, or when nothing moves for two minutes, it locks as usual.
- On the Mac, ⌘F goes back to the search field of a chat after a sheet was opened and closed over it.
- On the Mac, Escape in the **Connection** sheet closes the sheet. It no longer disconnects.
- On the Mac, the search field in **Connection** no longer moves when the connection changes. One line
  under the status always has the number of connected servers, **Connect**, or **Retry now** with the
  time of the next attempt. A server that waits to retry while another one is connected says so in its
  own row. **Done** stays at the bottom.
- On the Mac, **Search in New chat** and **Review in New chat** open in the same window. **Back** or
  Escape returns to your search with the same words, the same text selected and the list where you left
  it, whatever you typed in New chat.
- The **Activity log** stays still while you read it, at the top too. New events only raise the number
  on **New events**; a tap shows them. With a full log and 10 new events a second, the open log used
  97% of a processor core before and 6% after (iPhone 17 simulator on a remote Mac, 30 seconds).
- In the activity log, a message downloaded from a relay now names that relay before the sender:
  `propagated via <relay> from <sender>`. Before, the line named only the sender, which could be taken
  for the relay. Searching the log for a relay also finds the messages it delivered.
- With VoiceOver, a tap on **New events** in the **Activity log** moves to the newest event. Before, the
  button disappeared and VoiceOver lost its place.
- When you drop photos and a video together on a chat, MagHop asks you to send them separately and leaves
  what you were writing as it was. Before, it took the video and left the photos out.
- On a half-open iPhone Duo no screen runs across the fold any more. **Settings** shows your profile and
  the rows above it and the appearance controls below; contact details, **My profile**, **Help**,
  **Licenses**, **Offline delivery**, **Delivery path** and the PIN keypad use both halves too. Forms and
  short screens, such as **Enter LXMF address** and **Review contact**, stay above the fold with their
  button. Closed and fully open, nothing changes.
- On iPhone Duo the title over the **Active peers** below the fold has the color of the other titles. Blue
  is only for what you can tap.

### Search the active peers

In **Connection** and in the details of a server you can now search the people heard in the last 30
minutes, with the field above **Active peers**.

- Type part of a name or of an address. Capital letters, accents and extra spaces make no difference.
  The heading shows how many people match, for example **Active peers · 2 of 34**.
- Contacts are also found by the name they announce. **Announced as** then says why they are in the
  list under the name you gave them. People with the same name still show their short address.
- If nobody matches, **Search in New chat** looks for the same words among everyone MagHop has heard on
  this device. For a complete address, **Review in New chat** shows it so that you can check it first.
- Searching happens on your device. It sends nothing, saves nobody and unblocks nobody.
- The list keeps following the network while you search. What you typed stays if the list becomes empty
  or the connection drops.
- On Mac and iPad, ⌘F goes to the field, the arrows move through the people, Return opens the actions
  and Escape clears the search. VoiceOver says how many people match when you stop typing.

New chat and Find by name now also ignore extra spaces, and accept an address written with spaces.

### Your saved contacts

**Contacts**, beside **All** and **Unread** in Chats, opens everybody you have saved, in one tap. It is
there before your first chat and works without a connection.

- The list has every saved contact: also people you never wrote to, who were never heard, or whom you
  blocked. It is in alphabetical order, following the language of your device.
- Search by name or by any part of the address. The count shows how many match, for example
  **2 of 12 contacts**. Two contacts with the same name always show their short address.
- Choosing somebody opens the contact details. Only **Message** opens the chat. Going back brings you to
  the same search and the same place in the list.
- A blocked contact shows initials, the short address and **Blocked**, without photo, status or Message.
  **Unblock…** asks first.
- **Add contact** in Contacts goes back to the list after **Save contact**, without starting a chat.
- On the Mac you can do everything from the keyboard: ⌘F for the search, the arrow keys and Return for
  the list, Escape for one step back.
- Looking through your contacts sends nothing and changes no chat, draft or unread count. MagHop does
  not ask for the contacts of your device.

### Remove the metadata from videos too

**Settings → Privacy → Photos and videos → Remove metadata** now removes the date, the location and the
camera details from the videos you send as well, not only from photos. If you had **Remove photo
metadata** on, it stays on and now covers videos too.

- It works at every quality, also with **Original** and after **Shorten**. Orientation, colors, sound
  and captions stay. Your own video, videos you receive and videos you save are not changed.
- Before you send, the draft says whether the video keeps its details or loses them.
- MagHop reads the finished video again and checks that nothing is left. If the details cannot be
  removed, it says so and does not send the video.
- Changing the switch while a video waits in a draft prepares the video again.
- On iPhone and iPad a photo or video added from **Files** is sent exactly as it is, with its details,
  and the draft says so. It has no quality and no **Shorten**. On the Mac every photo and video follows
  the switch.
- With **Original** the video is copied, not compressed again: a one-minute video of 4.4 MB took 0.04
  seconds instead of none. **Small** took as long as before, 4.7 seconds (on a remote Mac).

## 0.3.0 - 2026-12-24

### Videos in chats

You can now send a video in a chat, with sound. Choose it from Photos or Files, record it with the
camera, or drop or paste it on iPad and Mac.

- Before sending you see the length and the size. You can shorten the video, choose Small, Medium or
  Original, and cancel while MagHop prepares it.
- MagHop makes the video smaller on your device and keeps its metadata, including the date and the
  location if they were recorded. **Remove photo metadata** is for photos and does not change videos.
- A message carries one video, and at most 25 MB with everything in it. A relay may take less, and so
  may the contact's app. Other LXMF apps receive the video as a file.
- The sound plays when you press Play, never by itself. A video plays in the bubble or on the whole
  screen. On the Mac it opens in its own window, which closes when App Lock locks MagHop.
- MagHop checks a received video before it shows anything about it. One that your device cannot play
  can still be saved and shared.
- Photos in Shared in chat is now Media, with All, Photos and Videos.
- Message info shows the video, with Save and Remove video….

### iPhone Duo: chats beside the conversation

On iPhone Duo, opening the device shows **Chats** beside the conversation you were reading, and
closing it keeps that conversation on the cover display. Partly folded like a book, the two
columns meet at the fold. Other iPhones and the Mac are unchanged.

Half open on a table, the conversation stays above the fold, and the latest message and the field to
write in are below it. While you type, both move above the keyboard, and a photo with a caption shows
small beside it, to leave room for the messages. The actions of a message always open above the fold.
In **Chats** no row stops on the fold, and Settings and your code are at the bottom of the inner
display. A video shows its picture above the fold and its controls below it, and it keeps its place
and sound when you change the position of the device.

Opening, closing or folding the device keeps your place in the conversation, the count of new
messages, what you were typing and its selection, the reply, the attachments, a voice recording or
playback, and the search. Settings, contact details and every other screen also stay open as they
were, with what you typed in them. It never sends anything, and messages you can't see stay unread. Going
back finds **Chats** with the same search, filter and position.

On iPad, a window that changes between one and two columns now also keeps the exact place in the
conversation, not only the message, and the search, filter and position in **Chats**.

On iPhone Duo, Pop draws your messages in cobalt with white text in Light too, and the conversation
header has the color of the page. The selected chat is solid blue with white text, and the actions
of Chats and of a conversation are standard toolbar items that the system can place beside the
camera. At the largest text sizes the time and the unread count move under the message, so names
and previews have the whole width.

### Where to find the source code

**Settings › Licenses** now starts with the license of MagHop and a **Source code** link to
github.com/valeriogioia/MagHop. The address is written out, so you can read it without a connection.
On the Mac, choose **Help › Licenses**.

### Message or add the people a server hears

Tap a person under **Active peers**, on a server's screen or in Connection, to choose what to do:
**Message**, **Add contact**, **Contact details** for somebody you saved, or **Unblock…** for somebody
you blocked. The choice shows the full address, because anybody can announce any name or photo. Before,
the people on a server's screen could not be opened, and those in Connection opened the chat at once.

- The rows mark your contacts and the people you blocked, and show a short address when somebody has
  no name or a name that another person uses too.
- Opening the choice, adding or unblocking somebody sends nothing. **Save contact** keeps the name on
  this device only. The choice stays open when the person leaves the list or the connection drops.
- On iPad and Mac the arrow keys move between people, and Return, Space or Shift-F10 opens the choice.
- On the Mac a server's details now list its active peers instead of only counting them.
- A chat without messages with somebody who isn't a contact offers **Add contact**.
- On iPhone Duo **Connection** uses the whole opened display, with the people on one side and the one you
  chose on the other. Half open, the person stands above the fold and the list below it.

### Photos keep their metadata, unless you remove it

**Photos you send in Small and Medium now show recipients where and when they were taken**, and with
which camera, when the photo holds these details. Versions 0.1.0 and 0.2.0 removed them from Small
and Medium, and kept them only in Original. Small is what MagHop uses unless you choose another size.

To send photos without these details, turn on **Remove photo metadata** in **Settings › Privacy**,
under **Photos**. It is off by default. When it is on, no size carries them, Original included. The
switch counts at the moment you press Send, also for a photo already in a draft; messages already
sent do not change.

- Small and Medium photos are a few KB larger with their details; the size shown counts them.
- With the switch on, an Original JPEG or PNG keeps exactly the same picture, and other formats are
  saved again at high quality. The extra HDR brightness of a photo is not kept.
- Photos taken with the camera in MagHop hold the date and the camera, never the place.
- A message carries one photo. When you add several pictures at once, by dropping them on iPad or Mac
  or with **Attach…** on the Mac, the others are sent as files, and the switch holds for them too.
  Photos you add with **Files** on iPhone and iPad are never changed, nor are documents and drawings
  such as SVG.
- An SVG drawing dropped first on iPad is now sent as a file. MagHop used to say that it could not be
  read.
- If MagHop cannot remove the details from a picture, for example because it is damaged, it does not
  send the message and tells you. It names the picture when the picture has a name.
- Profile photos never carry these details, whatever the switch says.
- A PNG photo saved with a rotation is no longer sent sideways in Small and Medium.
- On a Mac, a photo you paste is now sent as it was copied. MagHop used to take a converted copy.

### Back online faster after a pause

When your device had closed the connection while MagHop was in the background or asleep, MagHop
waited about a second before connecting to the MagHop server again. It now connects as soon as it
notices. In a test with a local server, the new connection was ready 0.005 seconds after coming back
to the app; before, 1.0 to 1.2 seconds. The same applies to a server on your local network.

### Announce now works again after a pause

**Announce now** could stay grey after you came back to MagHop, although a server was connected. It is
now available as soon as a server is connected.

### Coming back quickly no longer leaves MagHop offline

When you came back, or tapped Connect, while MagHop was still closing a connection that had stalled,
the end of the old connection could also close the new one, and MagHop stayed offline. The new
connection now stays, and a stalled server delays closing by half a second at most.

### Messages arrive as soon as your contact is back

A text sent while a contact is away for a moment, for example because their iPhone put MagHop in the
background, now arrives about a second after they open MagHop again. MagHop repeats a short text every
2 seconds for the first minute, and while no relay has it, every 3 seconds until 2.5 minutes and every
10 seconds until 5 minutes. It used to wait for its next attempt, up to 30 seconds later. The contact
sees the message once.

- MagHop does this only on a route on which this contact answered within a second before. A route with
  slow answers keeps its usual attempts, so a slow radio link stays free.
- When the contact just changed networks, for example when they leave home, MagHop does not know yet
  whether the new route is fast. It then sends a short text only twice more, after 5 and 12 seconds.
  From the first fast answer on, it repeats as usual there too.
- One message causes at most 120 packets, on two servers at most.
- A photo, file or long text needs a direct connection first. MagHop now asks for that connection as
  often as it repeats a short text, and on the same routes, instead of waiting up to 18 seconds for an
  answer. On a new route it asks once and waits. A connection from before the absence is given up
  after 1 or 2 seconds without a sign of life. A transfer that is running is never cut.
- When several texts wait for a contact, only the oldest is repeated. The others follow as soon as
  the contact answers. MagHop does this for five contacts at a time at most.
- On a slow radio route, texts sent together are not sent again just because the answers come one after
  the other.
- MagHop also sends a waiting message again as soon as it hears a new announce of the contact, even
  when the usual three attempts are used up.
- When a contact left one of your servers and you share another one, the second attempt goes through
  that one after 5 seconds instead of 30.
- A photo, file or long text that closing MagHop interrupted goes on as soon as the server finds the
  contact, instead of a minute after its last attempt.
- When you come back to MagHop, it checks your relay for messages sooner: 15 seconds after the last
  check are enough, instead of a minute. A check that comes too soon is no longer left out, but runs
  when that time is over.
- The same now applies when you lose the Wi-Fi with MagHop open, for example when you leave home. The
  old connection can look open for up to half a minute, and MagHop took that time for a normal
  connection: it could wait up to a minute to check your relay, or with two servers not check at all.
  It now checks as soon as it is connected again. When this happens twice within a minute, the second
  check comes when a minute has passed since the first.
- When your device has left a network and lost its address there, MagHop closes the old connection
  after 3 seconds and connects again, instead of waiting up to half a minute. A Wi-Fi that drops for
  a moment and comes back with the same address keeps its connection.

In a test with a local server, a text to a contact who was away for 5 seconds arrived 0.9 to 2.2
seconds after they were back, instead of 24 to 25. After 20 seconds away it took 0.1 to 1.2 seconds
instead of 8 to 11, and after 45 seconds less than 0.1 instead of 5 to 14. After 2 minutes it took
1.3 to 3.2 seconds; before, three of four texts had not arrived 200 seconds later. With a relay it
took 0.8 to 2.0 seconds instead of 4 to 11 after 20 seconds away, up to 1.5 instead of 4 to 5 after
45 seconds, and 0.6 to 1.6 instead of 4 to 5 after 2 minutes (3 or 4 texts each). The price is more
small packets while the contact is away, instead of 2 or 3: 11 (2.5 KB) in 20 seconds, 23 (5 KB) in
45 seconds, and without a relay 48 (11 KB) in 2 minutes. A text to a contact who changed servers
arrived after 6 seconds instead of 31.

When the connection went silent for 20 seconds with MagHop open, a text that waited on the relay arrived
0.7 to 1.4 seconds after the new connection, instead of 34. With two servers that both went silent it
took the same 0.7 to 1.4 seconds; before, it had not arrived 200 seconds later (3 texts each, with local
servers). When it happened again within a minute with two servers, the text took 33 seconds (1 text).

When the contact had just changed networks and was then away for 5 seconds, a text arrived 0.2 to 6.5
seconds after they were back, instead of 25 (3 texts each, without a relay). After 20 seconds away it
still takes about 10 seconds, as before.

A text of 2,000 characters, without a relay, arrived in under 2 seconds in every case (3 texts each).
Sent while the contact was away for 3 seconds, it used to arrive 6 to 16 seconds after they were back.
After 20 seconds away, five of six had not arrived 90 seconds later. Sent just after the return over a
connection that was lost, it used to take 9 to 10 seconds.

### Paths to your recent contacts are ready sooner

Contacts often showed **No known path** after you came back to MagHop, because a path counts only for
the present connection. MagHop now asks your server for the paths to up to five contacts after each
connection: the people you wrote to most recently and most often in the last 7 days. When you open a
conversation without a known path, it asks for that contact at once.

- MagHop asks about each contact once per connection, one after the other, and never in the
  background. Checking for messages, and anything you send, goes first.
- Your server sees which addresses MagHop asks about. After each connection it can learn up to five of
  the people you write to, and those whose conversations you open. MagHop never asks on its own about
  people you blocked, or about somebody you never wrote to.
- On a slow connection, such as a radio link, MagHop asks only for the conversation you open. The same
  holds for a server until MagHop has measured how fast it answers, which the check for messages
  usually does right after connecting.
- A known path means that the network has a route to the contact, not that they are online.

In a test with local servers, the path to the most recent contact was known 3.5 to 4.4 seconds after the
new connection, and the paths to all five after 7.5 to 12.5 seconds. Before, none was known 18 seconds
after it (6 connections each). **The first message is not faster when the old route still works**: it
took 0.01 seconds with and without this change. When the contact had to be reached another way than
before, it took 0.01 seconds instead of 2.2. Sent only 4 seconds after the new connection, it took 0.01
seconds in six of eight cases, and 2 in the others as before. The price is at most five small
packets per connection, 425 bytes in all, and about 1 KB of answers.

### A text no longer stays queued when a server drops

When a server dropped at the very moment you sent a text, MagHop sent it through your other server,
but could then take it for unsent. It stayed queued without another attempt, also not through a relay,
until a server connected again or you restarted MagHop. It now goes on as usual.

### A file that keeps failing no longer fills a slow connection

When a file or photo kept failing on a slow connection, each message from your contact started it again
from the beginning. On a connection measured as slow, MagHop now waits before it does that: 1 minute at
first, then longer, up to 15 minutes. It starts at once when the last try got farther than those before,
or when the way to your contact changed. On fast connections files start at once as before, and short
texts go as fast as before.

- When your contact turns out to have a text already, MagHop also stops sending it to the relay.
- When a contact on a slow connection returns and writes several messages, MagHop no longer sends each
  text that waits for them again with every message. It first gives the answers time to arrive.

### A relay that stops answering no longer holds up the check for messages

When a relay accepted the connection but never sent the list of your messages, MagHop asked the
same relay again and again and showed "checking for messages" for 3 minutes. Now it waits about
12 seconds, longer on slow radio routes, then checks the next relay. The silent relay is tried
again a little later, as with any relay that does not answer.

### A relay that restarted is found again sooner

After a relay restarted, a server could go on without a route to it, and MagHop's attempts to connect
failed until something else refreshed the route. MagHop now asks for a new route as soon as a relay
does not answer, and tries that relay once more when the route arrives. Meanwhile your messages and
the check go on with the next relay, so nothing waits longer when the relay is really away.

### A message left on another relay also reaches the MagHop inbox

When the MagHop inbox was away for a moment, MagHop left your message on another relay. The app of
the person you wrote to checks the MagHop inbox first, and no other relay while it answers, so the
message could wait there unseen. With **Prefer MagHop inboxes** on, MagHop now leaves the same
message on the MagHop inbox too as soon as it answers again, within 7 days and also after you
reopened MagHop, unless the message was delivered or deleted meanwhile. The person sees it once.

- Messages above 256 KB, such as large files, are not sent a second time.
- A relay you chose yourself under **Manual** keeps the only copy.

### Another relay is tried when one does not take a message

When a relay did not take a message and the only other relay had failed shortly before, MagHop waited
a minute instead of trying that other relay at once.

### Stop sending also stops a file on its way

**Stop sending** now ends the upload of a file, a photo or a voice note at once, both to a contact
and to a relay. Before, the rest of it still went out, held up the next messages, and the contact
could receive it after all. Your other messages go on over the same connection. If the contact is
receiving the file with MagHop, it disappears from their conversation; a file cut off by a lost
connection still shows **Download interrupted**, with **Ask to resend**.

### Open a file from its details

Tap a file to see **File details**: its name, what kind of file it really is, its size, who sent it
and when. From there you can now **Open** it, save it or share it, in a chat and in **Shared in
chat**. Text, PDF and audio still show right there.

- On iPhone and iPad, **Open** shows the file in Quick Look. On the Mac it opens in the default app,
  and Space shows it in Quick Look.
- MagHop asks **Open this file?** before it first opens a file from someone who is not in your
  contacts or whom you blocked, and before it opens a script, an app, an installer, a disk image or a configuration
  profile from anyone. It looks at the content as well as the name. It asks again if the file changes, and it
  shows no preview of a file from someone you do not know until you agree.
- MagHop never runs or installs a file. On the Mac, every file it opens, saves or shares keeps the
  mark that makes macOS check it first.
- A message with several files now has one **Files…** entry in its menu instead of two for each file.
  It lists them in order, also when two have the same name.
- When a file is no longer on the device, or its copy is damaged, its details say so and show only
  its name, size, sender and time. This also holds when the file goes away while its details are
  open. It keeps its place in the list, and neither the menu nor VoiceOver offers to save or share it.
- The name under an audio player opens its details.
- A file, photo or voice note you share stays available to AirDrop, Mail and other apps after you
  leave the screen. MagHop used to delete its copy at once; it now does so at the next share or the
  next start.

### Messages to a sleeping device reach the relay sooner

When a contact does not answer, for example because their iPhone is locked, MagHop now gives the
message to a relay after about 10 seconds instead of 90, so it waits there when they come back.
MagHop keeps trying directly at the same time, as often as before, and the contact sees the message
once even if both copies arrive.

- On a route with many hops, or to a contact whose answers take longer, MagHop waits longer.
- For 2 minutes after a contact did not answer, the next messages to them wait about 4 seconds. The
  first answer ends that.
- A message that is stored on a relay can still arrive directly, and then says **Delivered**.
- Nothing changes with offline delivery off, for a message you send directly only, or without a
  relay that can take it.

In a test with a local server and relay, a text to a sleeping recipient was stored after 11 seconds;
before, it took 91. With a recipient that answered after 0.2, 2 or 6 seconds, none of 30 messages
went to the relay, as before.

### See what happens to a message while it is being sent

A message no longer says **Queued** while MagHop is already looking for the recipient. It now says
**Trying to reach Maya…**, with an antenna, for as long as MagHop looks for a path or opens a direct
connection, and **Trying to reach the recipient…** when the contact has no name. **Queued** is kept
for a message with which nothing happens yet, for example without a connection, and **Waiting for
path** for the time between two attempts. When MagHop already has as many connections open as it
may, the message says **Waiting for link**. Message info shows the same status. **Sending to
relay…** now has a paper plane. The 24 hours a message is tried for and **Stop sending** are as
before.

### See how much of a large message has arrived

While a large message arrives from a relay, a ring now shows how much of it is here, although the
count still says **receiving 0 of 1**. On iPhone it follows the count under **Chats**; on iPad and
Mac it is in the refresh button, as before. It starts again with each message, and goes away when
the progress is not known. It used to follow the number of messages too, so it could stand still.
VoiceOver reads the percent when you select the status, and stays silent while it changes.

### Attach menu in line

The four choices of the Attach menu now start at the same place.

### Message menu at the largest text sizes

At the largest text sizes, long actions such as **Message info** and **Report message** ran into each
other in the menu that opens when you hold a message on iPhone and iPad. Each action is now as tall as
its whole label. When the actions do not fit, only they scroll; the reactions and the message stay in
place. The message above the actions now shows a file with its symbol, name and size.

### Chats at the largest text sizes

On iPhone, the title **Chats** stays on one line at the largest text size. Before, its last letter moved to a
second line.

### Large files transfer much faster

Files, photos and long voice notes now travel several times faster through servers that can carry
larger packets, both to a contact and to and from your relay. When a server, a node on the way or
the other app cannot, MagHop uses the small packets of before. Short messages still get through in
a moment while a file is on its way.

Measured on a remote Mac against the reference implementation (RNS 1.6.2, LXMF 1.3.2) with a
16 MB file, 80 ms of round trip (`netrate transfer`):

| | before | now (3 runs) |
|---|---|---|
| to the relay | 53.2 s, 301 KB/s | 9.9 to 10.2 s, 1,570 to 1,612 KB/s |
| to a contact | 54.2 s, 295 KB/s | 10.3 to 10.7 s, 1,499 to 1,548 KB/s |
| from the relay | 54.0 s, 296 KB/s | 7.2 to 7.5 s, 2,120 to 2,223 KB/s |
| from a contact | 53.2 s, 301 KB/s | 7.0 to 7.3 s, 2,201 to 2,290 KB/s |

On a connection limited to 1 Mbit/s, with a short message every 2 s in each direction meanwhile:

| | before | now |
|---|---|---|
| to a contact | 184.3 s, first minute 80 KB/s, then 90 KB/s | 136.5 s, first minute 115 KB/s, then 119 KB/s |
| proof of a short message, median / longest | 0.19 s / 0.39 s | 0.30 s / 0.41 s |
| from a contact | 182.0 s, first minute 83 KB/s, then 90 KB/s | 154.1 s, first minute 99 KB/s, then 107 KB/s |
| proof of a short message, median / longest | 0.19 s / 0.38 s | 0.29 s / 0.61 s |

At 256 kbit/s (3 MB file) the file is about 6 to 14 % faster; the slowest proof of a short message
took 1.7 s, against 1.2 s before.

MagHop asks for the largest packets through every server, whatever its software, and uses exactly the
size the two ends and the nodes between them agree on. With a 5 MB file to a contact and 80 ms of
round trip:

| packets agreed on | 3 runs |
|---|---|
| 500 bytes | 20.8 to 21.1 s, 238 to 241 KB/s |
| 1,064 bytes, as small radio nodes with Wi-Fi carry | 12.6 to 12.7 s, 394 to 395 KB/s |
| 16,384 bytes | 3.6 to 3.7 s, 1,361 to 1,377 KB/s |

- A small radio node on a home network agreed on 1,064 bytes, but was not faster with them: 1 MB took
  123 to 147 s, against 129 to 142 s with 500 bytes. The node itself is the limit there.
- When a node agrees to large packets and then loses them, the file goes on in small ones after 8 s.
  When the server closes the connection instead, it goes on after about 1.3 s, over one new connection.
  MagHop remembers such a server for an hour, also when you open the app again.

### Large files take the fastest of your servers

When you are connected to more than one server and a contact can be reached through several of them,
photos and files of 128 KB or more now go through the one that is really the fastest. MagHop
remembers how fast earlier files with that contact travelled. Before it knows, it goes by the packet
size the servers agree on and by how quickly the contact answers. It never sends anything just to
measure. Short messages work as before.

Measured with two local servers: one near and limited to 50 KB/s, which would have carried the file
before, and one farther away (80 ms) without a limit:

| | through the ordinary server | now |
|---|---|---|
| 1 MB | 21.3 to 22.1 s | 0.7 to 1.3 s |
| 5 MB | 120 to 121 s | 2.4 to 4.0 s |
| 16 MB | 342.7 s | 11.2 s |

These times are from a computer with little else to do. While it was busy with other work, 5 MB took
7 to 18 s.

- A wrong first choice corrects itself: the first 1 MB file took 34.5 s through a server that turned
  out to be slow, the next three 0.9 to 1.8 s through the other one.
- When the chosen server does not answer, the file leaves on the ordinary route after 1 second at
  most: 12.5 s instead of 11.4 s in the test. That server is then left out for 10 minutes. When it goes
  away in the middle of a file, or the contact closes the connection there, the file starts again on
  the ordinary route at once.
- The speeds stay on your device for up to 14 days, and go when you delete the chat or the contact.

### Files arrive faster behind small radio nodes

A small radio node can hold only a few kilobytes for your device and drops what does not fit. MagHop
asked for more and more until something was lost, waited about two seconds, and started over. It now
learns from the losses how much arrives best and stays there, and it notices a loss from the rhythm of
the parts instead of after a fixed time. This works for everything you receive: photos and files from
contacts, and messages from your relay. On connections without losses nothing changes.

Measured on a remote Mac against the reference implementation (RNS 1.6.2), before and after, with a
local server that drops packets as such a node does, with a fast one (80 ms round trip), and with a
fast one that stops for 0.1 to 0.2 s now and then:

| Received | Before | After |
|---|---|---|
| 1 MB, server that drops packets (3 runs) | 333 to 343 s | 122 to 126 s |
| 5 MB, server that drops packets (3 runs) | not finished after 22 minutes, at about 78% | 616 to 646 s |
| 1 MB from the relay, server that drops packets (1 run) | 337 s | 127 s |
| 1 MB, fast server (6 runs) | 0.9 s | 0.9 s |
| 5 MB, fast server (6 runs) | 2.4 to 2.5 s | 2.4 to 2.5 s |
| Parts sent twice, fast server with pauses (18 files) | 1 | 1 |

### No accidental Disconnect after Connect

In a server's details, **Disconnect** takes the place of **Connect**, and on the Mac also that of
**Connecting…** after **Retry now**. A second tap or click in the first second no longer disconnects.

## 0.2.0 - 2026-12-23

### Connects at once to the MagHop server

When you opened MagHop, or came back to it, it could wait up to 20 seconds on purpose before
connecting to **Prometheus One**, to protect your network address. That wait is made for other public
servers, which block an address for hours after a few short connections. MagHop now connects at once
to every server under `maghop.app`, also when you close and open it several times within a few
minutes. In a test with a local server and one earlier short connection, the time from opening
MagHop to the connection went from 20.0 to 0.02 seconds. Only when 6 connections in a short
time were cut within seconds does MagHop wait for a minute or two. Other public servers work as
before.

### Messages reach you right after you open MagHop

After you closed and opened MagHop, or your device slept, the server could forget how to reach
you for up to 15 minutes, or longer when it limits how often you announce: you could send, but
messages to you got no answer and arrived only through a relay. MagHop now tells its server where
you are each time it connects, without an announce to the whole network. In a test with a local
server, a text to someone who had just reopened MagHop arrived in 0.4 seconds; before, three
attempts in 92 seconds failed.

- When the first attempt of a text gets no answer, MagHop also asks the network for a new route.
- After you change server, MagHop announces on the new one at once, within the usual limit, so that
  contacts on other servers find you there too.
- With several servers, MagHop announces on all of them at once. When one of them stays out of reach
  for about 30 seconds, for example because you left home, MagHop announces again on the others, so
  that messages no longer go to the server you lost.
- An announce that could not be sent because the connection was gone no longer counts as sent.

### No false relay problem after your device sleeps

When your iPhone, iPad or Mac slept while MagHop was connecting to a relay, the relay could show as
not responding and stay unused for 5 minutes. MagHop now connects to it again as soon as the
device wakes, and the check for messages goes on. A sleep no longer uses up one of the attempts of a
message on its way to a contact either. A relay that really does not answer is still set aside.

### No relay named when none was tried

When a relay does not take a message, for example because of its size, and no other relay is left,
the message no longer says that no relay answered: nothing had been sent to one.

### Choose a server at first launch

After your public name, MagHop now shows **Choose a server** with **Prometheus One**
(`1.maghop.app:4242`) selected: press **Connect** if you're not sure. **Custom server** opens the
form for your own address and port. Nothing is saved or connected before **Connect**, and going
back keeps your name, your choice and what you typed. On iPad and Mac the setup now ends in Chats
as soon as the server is connected. Servers you already saved are not changed, also when you set
up a new identity after deleting the previous one.

### No extra step for a server on your local network

On iPhone and iPad, MagHop no longer explains local network access on a screen of its own: it
connects at once, and the system asks for permission when it needs to. If access is off, the
connection shows **Local access off**, also for a server set by IP address, and MagHop tries again
as soon as you come back to the app. The Mac keeps its explanation before the first local server.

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
  found, also during a background refresh. The switch is also on after an update from 0.1.0, so
  with Automatic your offline messages may move to the MagHop inbox. If the inbox does not answer,
  MagHop uses another relay and tries it again after about 1 minute, then 2, then every 4 to 5, and
  sooner when the connection comes back. A check you ask for always tries it first. A server that
  connects later than the others no longer counts as a failure of the inbox. Until the inbox
  answers a check, messages go to the other relay.
- **Manual** is what **Specific relay** was. A relay you had chosen stays chosen.

The choice belongs to the identity on this device, and the switch keeps its value in every mode.

A message you chose to **Send directly** now goes directly on **Try again** too. It could reach a
relay before.

On the Mac, the **Offline delivery** pane shows the relay in use with its full address under
**Details**, then the three choices with what each does. With **Off**, **Conversation › Check for
Messages** (⌘R) is unavailable and the refresh button of the sidebar is hidden.

### Chats stays still during a check for messages

On iPhone and iPad, a check for messages no longer adds a line above the chats. The status under
**Chats** shows it instead: **Connected, checking for messages…**, then **Connected, receiving 4 of
7** when the number is known, then **Connected** again. With large text or in a narrow window it
says **Checking for messages…** or **Receiving 4 of 7**; VoiceOver always reads the whole status.
Search, filters, chats and scroll position keep their place.

- A check you ask for shows at once, an automatic one only if it lasts longer than 0.4 seconds.
- What arrived (**12 new messages in 3 chats**), or **Up to date** after your own check, shows for a
  moment over the end of the list, without blocking it.
- On iPad, the refresh button fills a ring while messages arrive, and it is unavailable while
  MagHop is not connected.
- When a check fails, the reason and **Try again** stay in place while the next check runs. They
  are hidden without a connection, when there is nothing to try.

### Clearer switches, selections and retry notes

- Every switch has the same blue when it is on, also in **App Lock**, **Privacy**, **Offline
  delivery** and the small switches of Mac Settings. In Dark it is a deeper blue, so the white
  thumb stands out.
- The selected choice in **Offline delivery** and **Transcription language** keeps its name in the
  normal text color, with a checkmark in the accent color. In Glass Dark, checkmarks, links and
  notes use a lighter blue that is easier to read.
- In Glass Dark, the selected filter in Chats, **All** or **Unread**, is white on a deep blue.
- On iPhone in Light, previews, times, receipts and notes in Chats and in a conversation are darker
  and easier to read, in both themes.
- The note under a message that is still being tried mentions a relay only when one was tried.
  Otherwise it says, for example, **Maya couldn’t be reached directly. Next attempt at 10:14.**
- When that note is too long for one line, **Next attempt at 10:14.** moves to the next line as a
  whole, instead of leaving the time alone there.
- The short hint that servers can be reordered counts as seen only once it has played to its end.

### New chat shows when a peer was last heard

On iPhone, iPad and Mac, each row of **New chat** and of the search by name shows the time since
the peer's last announce or message, such as **45 min ago**, **Just now** or **Not heard yet**,
instead of **Active**. A peer who wrote to you in the last 30 minutes is now under **Active** also
when its last announce is older. The header of a chat and contact details still say **Active** for
two hours.

### Smaller fixes on iPhone and iPad

- In **Add contact**, **Block by address** and **Relay address**, the address you type or paste stays
  on one line that scrolls sideways with the cursor, so no hyphen or line break shows inside it. An
  address copied with line breaks is pasted as one.
- Hold a message to save or share any file you received or sent, not only audio files: **Save to
  Files** and **Share…** are in its menu, also for files without a preview, such as ZIP, GPX and
  MP4. When a message has several attachments, each action names its file, also on the Mac.
- Text you type or items you add while a message with attachments is being sent stay in the
  composer for the next message, and a file added while a photo quality is prepared stays too.
- On devices with Touch ID, the lock screen says **Touch ID is unavailable** instead of naming
  Face ID.
- **Save to Files** and **Share** on a file whose local copy is gone say **This file isn’t
  available.** instead of doing nothing.
- On iPad, an open chat stays read after **Show in chat**: its new messages no longer count as
  unread while you look at it.
- The corners of a photo no longer stick out of its message bubble. On iPhone the bubble of a
  photo has tighter corners around the whole picture; on iPad the picture itself is rounded. A photo
  without a caption has the same narrow edge on all sides, with no empty strip below.
- On iPhone, the search button of a chat with voice notes is white in the Pop theme, like the
  other header buttons, instead of blue on blue.
- When MagHop opens again in the chat you left, a short chat starts right below the header,
  without an empty strip above it, and the caption of a new photo no longer hides behind the
  message field.
- **1 new message** also appears when you had scrolled up only a little: before, a message that
  arrived just below the screen counted as seen. A chat of about one screen, scrolled up, no
  longer jumps to the end when a message arrives.
- In the Pop theme, the initials in the header of a chat have the same colours as in Chats instead
  of the dark ones, and **Restore from backup** has the theme's blue.
- The Back arrow in the PIN steps, **Lock after**, **Report** and **Import identity** is black (white
  in Dark), like every other Back arrow, instead of blue.
- Coming back to a chat from contact details keeps the place where you were reading, instead of
  going to the latest message; **1 new message** shows what arrived meanwhile. At the end of the
  chat you still see the newest message.

### MagHop for Mac

A native Mac app for macOS 26, built from the designer's Mac handoff, with its own app icon: one
window with a resizable chats list, the selected conversation in a centered reading column and an
optional contact details inspector, plus a separate Settings window with Profile first. Return
sends and Shift-Return breaks the line, pasted images go to the attachment review, and the menus
carry the keyboard shortcuts (New Chat, Find, Search Chats, Contact Details, Check for
Messages). Closing the window keeps MagHop receiving, and it reconnects after the Mac wakes.

- Before the first connection to a server on your local network, MagHop explains the permission
  and shows the server's name and address; macOS asks for access when you continue.
- The chat on screen is marked read. Messages that arrive while you use another app stay unread
  until you come back to MagHop.
- Enable notifications asks macOS for permission, and new messages show alerts and the Dock badge
  while you use another app. Clicking an alert opens its chat. When notifications are off,
  Settings opens System Settings → Notifications → MagHop.
- Clicking a photo opens it fitted in a dark sheet sized to it, with the sender and time, Share
  and Save…. Save… opens the save panel so you choose the folder, and keeps the original file
  and format. Files and voice notes use the same Save….

### Mac: windows, messages and keyboard

- A message longer than about five lines no longer makes MagHop quit while you write or paste it,
  and with always-visible scroll bars the message field keeps the height of its text.
- The chat list on the Mac opens 310 pt wide and stays between 260 and 400 pt, so names are no
  longer cut on a new installation. Dragging its edge far to the left hides it.
- In a Mac conversation the message field, the attachments and the reply above it, the voice
  recorder and Search in chat line up with the messages at every window width: one centered
  column of up to 820 pt, with side margins that grow with the window. The attachments and the
  reply start at the message field. The More button of the conversation has the size of Search
  and Contact details beside it.
- The chat list on the Mac stays in place during a check for messages. The connection status
  under Chats says "Connected, checking for messages..." and then "Connected, receiving 4 of 7"
  with a progress ring in the refresh button. A check you start shows at once and ends with a
  short note over the list; an automatic one that ends within 400 ms shows nothing. After a
  failed check the refresh button turns amber and opens the reason, the next check and Try
  again. In a narrow list the + stays beside the title. When new messages arrive, the chats
  you are looking at further down the list stay in place.
- Connection on the Mac, in Settings and in its own window, uses the compact Mac layout: the
  state with Announce now beside it, a problem's notice with its recovery (Retry now, Edit
  server, Open System Settings…) right below, each server's status on the trailing edge,
  then Offline delivery and the activity log, and the active peers. In Settings it ends with
  Disconnect and Open chats, which shows the main window; in its own window, Disconnect sits
  beside Done.
- The Connection window of the Mac is as tall as its content and scrolls only when the display
  has no more room; it grows as peers appear. My contact card, Help, Licenses and Report a
  problem do the same, and the Activity log opens taller.
- Server details on the Mac count the active peers and put Remove server…, Edit server,
  Disconnect and Retry now on one line; Remove server? asks in a Mac panel. Add server and
  Edit server have the port beside the address, and Return saves.
- Offline delivery on the Mac leads with the relay in use, keeps a relay's problem next to its
  Try again or Choose another relay, and shows Off, Automatic and Manual in one group. Its
  steps end with compact buttons, and a relay address is typed or pasted.
- The activity log on the Mac has Clear log…, Copy all and Share log… at the end of the page,
  smaller rows and filters, and a review that ends with Cancel and Save…. Block by address,
  the report steps, Report a problem and Couldn't delete identity have compact buttons too.
- Lock after on the Mac says that MagHop hides your chats when you switch apps, instead of
  naming the iPhone app switcher; a voice note that is too short asks to click Record again,
  and the microphone access opens with Open System Settings….
- Forgot PIN? in Settings → App Lock on the Mac shows Mac buttons on the trailing edge below
  the explanation (Unlock with Touch ID, Try again, then the red Erase local data…) instead of
  the full-width iPhone buttons.
- New chat has a Close button. A click outside also closes it, as well as My contact card,
  Help, Licenses, Connection and the Activity log, unless a form or details are open in them.
- New messages show a notification while MagHop is active but its main window is out of sight,
  for example with Settings in front, minimized or closed.
- A notification click, or Message in Settings, opens the main window again when it was
  closed, restores it from the Dock when it was minimized and shows the chat. Activating
  MagHop through Settings, or with the main window minimized or closed, leaves new messages in
  the open chat unread.
- Files dropped on a chat or chosen in the file panel are read without holding up typing. An
  image that cannot be read as a photo is kept as a file, and an item that cannot be added
  (a folder, an unreadable file, one over the file limit) is named while the others stay.
- Files that are still loading when you switch chats join the draft of the chat you dropped
  them on, not the chat you opened. If that chat already has a photo
  and is no longer on screen, the new image joins as a file instead of replacing it.
- VoiceOver on the Mac says Save voice note and Saves a copy, without Files.
- A message's actions open as a menu beside the bubble, with the quick reactions on top,
  without dimming the chat or lifting the message. Reply and More show while the pointer is
  over a message or the keyboard focus is on it, right beside its bubble also when the receipt
  below is wider or the message has a reaction, Shift-F10 opens the menu of the focused message,
  and the arrow keys, Return and Esc work in it.
- Search Chats is one list: the arrow keys move from the chats into the message results and
  open each at its message, also twice in a row or in the open chat, and Return never opens
  a result of words you already replaced.
- On the Mac only the timing line of a late message opens Message info, so its text stays
  selectable. More reactions has Emoji & Symbols next to its field. A message refused for its
  size offers Edit message in its menu instead of Try again, and Try again is not offered
  when the attachments are gone or the contact is blocked. Message info explains that MagHop
  retries while it runs, also with the window closed, and not after quitting.
- Block, Unblock and Delete chat confirmations on the Mac have one title and Cancel with the
  change as a trailing pair; Esc cancels. The report sheet shows each step's title once,
  with Back in the footer and Cancel beside the step's action.
- Help on the Mac explains reporting a message with Control-click or Shift-F10 and says links
  open in your browser; Help, Licenses, Report a problem and My contact card show their
  title once.
- With Reduce Motion the Mac contact inspector appears and closes without sliding.

### Mac: Add contact

- Add contact is one 440 × 346 pt panel: Find a peer by name (matches show under the field),
  LXMF address and Open QR image…, with Cancel and Review in the footer. Review turns on for
  a valid address, an invalid entry stays editable with the reason below it, and every route
  shows Review contact before saving. The panel grows with the matches and the review.
- Review contact on the Mac is a panel of the same sheet: one title, the full address with
  Copy address, the announced name, an optional contact name, and Cancel and Save in the
  footer. Cancel goes back to Add contact with your entry; Save keeps the contact and opens
  the chat. An address you already saved shows Already in contacts with Open chat.

### Mac: New chat

- New chat is one 440 × 560 pt panel with a single title: a search for a name or an LXMF
  address, one scrolling Contacts and known peers list (saved contacts, then peers heard
  recently and earlier) with the personal note, short address and time last heard, and Show my code
  and Add contact in the footer. A complete address that isn't listed opens its chat from the
  first row, and Return opens the first result.

### Mac: voice notes

- The Mac records voice notes: an empty composer shows the microphone next to Emoji, and
  text or an attachment brings Send back in its place. Recording replaces the field with one
  row (Discard, Recording…, the live level, the time and Stop); Stop opens the same review as
  on iPhone, and only Add to message puts the note in the draft, which still waits for Send.
- Microphone access is asked only on the first recording. When it is off, the row reads
  Microphone access is off with Cancel and Open System Settings… (Privacy & Security →
  Microphone), and access is checked again when MagHop becomes active. Escape discards the
  take and keeps the draft.
- Review after Stop is one compact row in the composer's place, like recording: Discard,
  Play, Review voice note, the waveform (click to seek), the position, Record again and Add
  to message. Return adds the note, Esc discards it, and a take with its opening pause cut
  shows the notice and Keep original under the row. A failed take shows Cancel and Record
  again in the same row.
- A voice note or an audio file in a chat is 320 pt wide at most instead of as wide as the
  longest text, and the time sits close under the transcript, with no empty band around it.
  Transcribe has its waveform symbol.

### Mac conversation type and shapes

- The Mac thread uses the designed type: 17 pt contact name and 12 pt activity in the header,
  15 pt message text and 11.5 pt times and receipts.
- Bubbles have 17 pt corners with the 5 pt corner toward the sender in both themes; a photo,
  with or without a caption, sits in a 12/5 pt picture frame with a 4 pt inset and 3 pt image
  corners, and is up to 310 pt wide. A photo without a caption has no empty strip below, also
  when it answers a message; the same goes for iPhone and iPad.
- A photo with a file shares one compact 330 pt bubble with a line between the two, and a file
  alone is as wide as its name; a long name wraps. Both were as wide as the longest text.
- The composer matches the boards: 39 pt paperclip, 44 pt field, 34 pt Send, an inline emoji
  button (Emoji & Symbols) and 21 pt below the field.

### Mac: Settings grid

- The Settings window uses one desktop grid: a 202 pt navigation column on its own surface
  with the kit's tile colors, 22 pt pane titles, 21/27 pt content insets and 14 pt groups in
  Profile, Appearance, Notifications, Privacy, Voice notes and Identity. Switches sit on the
  trailing edge of full-width rows, pane titles stay put when switching panes, and
  Notifications keeps Enable notifications under the permission status.

### Mac: Settings panes

- Profile shows a horizontal identity row: a 64 pt portrait beside your public name with one
  Add Photo… or Edit Photo… action; Edit Photo… is a menu with Choose New Photo…, Adjust
  Crop… and Remove Photo….
- Profile follows the Mac board: Public name and Personal status show their values on the
  trailing edge, a Sharing group picks who sees your profile photo and your personal status
  from two menus, with the photo's audience explained below, and Show my code has its own row.
- Appearance previews each theme as a miniature Mac window with sidebar, toolbar and chat,
  chooses the color scheme with a compact segmented control, and shows one sample thread.
- Voice notes picks the Transcription language from a menu on the trailing edge of its row.
- Rows in Profile, Appearance, Voice notes, Notifications and Privacy, and the screens they
  open, drop their leading symbols, as on the Mac boards; Show my code, Identity and the
  network panes keep theirs.
- Voice notes titles its first group Recording and playback, like Transcription below it.
- Notifications shows the permission and the action of its state in one group (Enable
  notifications, or Open or Manage in System Settings…), then Name and message, Name only
  and No preview as inline choices above a sample alert, without opening another screen.
- Privacy shows the Blocked contacts count and the Notification previews choice on the
  trailing edge, like App Lock.
- Settings rows are at least 43 pt with 13 pt titles and values, group headings are 13 pt
  bold and notes 12 pt.
- On the Mac the App Lock PIN is typed on the keyboard, without an on-screen keypad: the
  mark or lock tile, the title, six slots, the inline error and compact links in one centered
  column. After unlocking, each window gets its keyboard focus back, so a draft or search
  field keeps the cursor.
- Privacy follows the Mac board: Mac backups joins App Lock, Blocked contacts and
  Notification previews with its value (Chats excluded or Chats included) and opens its own
  screen with the switch, what it covers, when it applies and Back up identity…; Notification
  previews opens the Notifications pane; Profile photo is an inline menu with who sees your
  photo below it.
- Identity follows the Mac board: the pane title, your avatar and public name with the
  copyable address, Show my code, Manage identity with Back up identity and Import identity…,
  and Delete identity…, which asks in a Mac panel with Cancel, Back up first and Delete
  identity.
- Voice notes ends with the board's plain notes: how Skip pause at the start treats new
  recordings and received files, what Automatic transcription does, and that transcripts stay
  on this device, without a separate On this device heading.
- Profile → Public name opens a Mac panel titled Public name with one field, what the name is
  for, and Cancel and Save, instead of the iPhone Display name screen.
- Profile → Personal status opens a Mac panel too: one field, Available, Busy, Away, Back
  later and Clear, the byte counter from 40 bytes or how many characters to remove over 50,
  and Cancel and Save. Who sees the status stays in Sharing.
- Screens opened from a Settings pane lead their title with a round Back button (also ⌘[)
  instead of the window toolbar's.
- The App Lock PIN steps in Settings (Create PIN, Confirm PIN, Enter current PIN, Lock after
  and Forgot PIN?), also before Import identity…, use the same round Back button at the top
  of the pane instead of a toolbar Back. Back from Confirm PIN still returns to the new PIN.
- Identity → Import identity… follows the Mac Settings panes: the Import identity heading with
  the round Back (which steps back through the import), the step's symbol beside its title,
  and Mac buttons on the trailing edge, such as Cancel and Review address, or Cancel, Back up
  first and Replace identity… in red. Replace identity? asks in a Mac panel. The import's
  problems (Invalid key file, Couldn’t read key, Identity already in use, Encrypted backup,
  Couldn’t import identity) use the pane's 12 pt note and one gap before their actions.
- The later steps of Back up identity follow the same panes: Backup password with Password and
  Confirm password rows, Cancel and Choose location…, then Backup saved with Done, or
  Couldn’t save backup with Cancel and Try again, under the Back up identity heading. Back up
  first in Replace your identity? now ends at Identity backed up, whose Select new key starts
  the import again, as on iPhone and iPad.
- Turn off App Lock? and Keep chats out of Mac backups? ask in Mac panels like Delete this
  identity?: the title, what changes, then Cancel and Turn Off (red) or Exclude chats. Esc
  cancels and Return never confirms.
- App Lock, Back up identity, Blocked contacts and My contact card follow their Mac boards in
  Settings: a symbol beside what the screen is for, full-width rows (Turn on App Lock…, Lock
  after, Change PIN…, Turn off App Lock…, Lock now), Included and File type with Cancel and
  Create backup…, Unblock… beside each blocked contact, and a compact card with the QR code,
  the copyable address and Share…. Lock after and Use Touch ID still ask for your PIN first.

### Mac: inspector, sheets and App Lock

- The contact inspector uses its full width: one 15 pt side inset, an 82 pt portrait with a
  21 pt name, and Last heard, Last announce, Delivery path and the latest message signature in
  one Network panel.
- The lock screen centers its content and actions together in the window, and a window turning
  active keeps sheets covered while another window still covers them.

### Mac: attach, save, share and Find

- The paperclip and File > Attach File… (⇧⌘A) open the file panel at once; the chosen files
  wait in the draft for Send, and Cancel keeps what you typed.
- Every complete file (ZIP and GPX included) and every audio file has Save… and Share… in its
  menu; Shared in chat saves audio too; Share of your contact card opens the share menu with
  the card picture and text; the reviewed activity log is saved where you choose.
- Find in chat (⌘F) takes the keyboard from Message, and Escape gives it back, so a search
  term never ends up in a sent message.
- Menu shortcuts act only on the main window: with Settings or a sheet in front, ⌘F, ⌘I and
  ⇧⌘A do not reach the hidden chat; View shows Hide Sidebar or Show Sidebar.
- Shared in chat opens in its own resizable sheet, up to 810 × 690 pt, with the category
  sidebar; Escape goes back one step, and Show in chat jumps to the exact message, also in the
  chat already open.
- Connection and the Activity log open in wider sheets.
- App Lock settings in the Settings window use the same lock as the main window.
- Voice notes play in their bubble on the Mac.
- Contacts: Open QR image reads a code from a picture or screenshot; Paste address works for
  relays too.
- Mac wording: Open System Settings… for Local Network, speech and Touch ID, and the unlock
  screen names Touch ID (or just asks for the PIN).
- Messages open their menu with a secondary click or Control-click; a normal press acts
  at once, and Message info and Save… work right after the menu opens.

### Mac colours and controls

The Mac app follows the designer's review of all four appearances: the Pop chats list and
contact details stand on white (dark grey in Dark) beside the reading canvas, selections use
one opaque fill that stays readable in every look (Shared in chat in Pop Dark included), Glass
bubbles and Send match the Appearance preview, and the chat rows, filters, header, inspector
title and Settings sections match the Mac component kit.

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

### Put your servers in your own order

With two or more servers, hold a row in **Connection** or **Servers** and drag it where you want
it. A short tap still opens the server. The first time, the first row lifts briefly to show that
rows move. With a pointer, a secondary click offers **Move up** and **Move down**; VoiceOver has
the same actions, and **⌥↑** and **⌥↓** move the focused row on a hardware keyboard. **Escape**
puts a lifted row back where it was. On the Mac too, letting go afterwards does not open the
server, however long you hold. The order is kept on this device and is only for display: MagHop
still uses every server that is on, and connections, routes and retry times do not change.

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

The server address field of **Custom server** in setup and of Add a server now shows
`node.example` as its placeholder. The address still starts empty and the port at 4242.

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
keeps the plain row with its details.

### Name the server during setup

The **Custom server** form of setup now has an optional Name field after the address and port,
as when you add a server later. The name is saved with the server, and an empty name shows the
host as before. On the Mac, the local network step shows the name with the address and port
below it.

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
restarts: MagHop keeps a copy of at most 200 of them (30 MB in all, the oldest dropped first)
with the chat data, so they still get verified when the sender announces days later. After a
restart it asks the network once more for each sender. The copies are deleted as soon as the
message is checked, when it expires, when you block the sender or delete the chat, and with
the identity, and they follow your choice about chats in device backups.

A message that can no longer be verified, because it arrived before this change or its copy
expired, reads **Couldn’t verify message**, as described above.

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

### Mac app in the background and App Nap

With its window closed or another app in front, the Mac app keeps its connection and receives
messages live, and macOS may still put it to sleep (App Nap) to save energy. While a message or
attachment is being sent or received, the relay inbox is being checked, or the connection is
being opened again, MagHop now asks macOS to keep it awake, for at most two minutes per task
without progress, and never keeps the Mac itself from sleeping. Its periodic timers allow a
little delay so macOS can group them. When MagHop becomes the active app again, a dropped
connection reconnects and a due inbox check runs, also with the window closed.

Measured on a remote Mac (Debug build launched hidden with `open -j` in the logged-in GUI
session, local lxmd and Python LXMF peer on 127.0.0.1 only; runs cut short by the schedule).
Before: 29 min hidden, 25 min of messages. After: 28 min hidden, 25 min of messages. App Nap
was applied in both (scheduling priority 4 instead of 46 while hidden):

| | before | after |
|---|---|---|
| direct messages received | 6 of 6 | 6 of 6 |
| direct latency, median / max | 0.0 s / 0.3 s | 0.0 s / 0.1 s |
| relay message (300 s inbox check) | 1 of 1, 76.5 s | not measured: the test relay never announced in the second run |
| periodic inbox check interval | 300 to 301 s | 301 s |
| connection drops | 0 | 0 |
| CPU time while hidden, 25 min | 17.9 s | 9.4 s |

App Nap did not delay live messages or the inbox check before the change either; the change
keeps that, and holds the activity only while work runs (in the second run only the 13 ms of
the first connect). The CPU figure is one run each on a shared, loaded Mac and the second run
had no relay to check, so it is indicative only.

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
