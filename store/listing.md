# MagHop App Store listing (draft)

Draft for App Store Connect (RM-068). Character counts are in brackets. Every claim below is checked against `TECHNICAL.md` and the app as of commit 595238e. Screenshots are in `store/screenshots/6.9/` (RM-069).

## App information

| Field | Value |
| --- | --- |
| Name | MagHop |
| Subtitle | Private chats over Reticulum [28] |
| Primary category | Social Networking |
| Secondary category | Utilities |
| Support URL | https://maghop.app/contact/ |
| Marketing URL | https://maghop.app/ |
| Privacy policy URL | https://maghop.app/privacy/ |

**Category.** Social Networking is the better primary category: MagHop is a person-to-person messenger, and App Store users look for messengers there. Utilities fits as the secondary category for the network side (servers, relays, delivery paths), but as a primary category it would hide the app from people looking for a private chat app.

## Promotional text [164]

> End-to-end encrypted messages with no phone number. MagHop runs on Reticulum, a decentralized network, and a relay can hold your message until your contact is back.

## Description [about 2,000]

> MagHop is a private messenger for iOS. It sends end-to-end encrypted messages over Reticulum, a decentralized network that people run themselves, over the internet, local networks and radio.
>
> YOU CAN LEAVE YOUR NUMBER OUT OF IT
> MagHop creates an address on your device. There is no account, no phone number and no email. Choose a public name, connect to a Reticulum server, then share your address as a QR code or text with the people you want to hear from.
>
> ONLY YOU AND YOUR CONTACT CAN READ IT
> Messages are encrypted on your device and opened with your contact's private key. Servers and relays can see when a message travels and how large it is, but they can't decrypt it.
>
> WHEN YOUR CONTACT IS OFFLINE
> If someone is out of reach, an available relay can hold your encrypted message until they reconnect. Each message shows where it is: Sent, Stored for delivery, Delivered. MagHop keeps trying for 24 hours, and checks the relay for messages that waited for you.
>
> MORE THAN ONE ROUTE
> No single server controls Reticulum. See the delivery path to each contact, choose your relay or let MagHop pick one, and add more than one server. If a local Reticulum server is linked to compatible radio equipment, your messages can travel even when the internet is down.
>
> EVERYDAY MESSAGING
> - Photos, files and voice notes
> - Replies and reactions
> - Profile photo and personal status, shared only with the people you choose
> - Delivery receipts, which you can turn off
> - Light and dark appearance
>
> YOU'RE IN CONTROL
> - App Lock with a PIN and Face ID
> - Notification previews: name and message, name only, or no preview
> - Block an address, mute a chat, and report abuse from the app
> - Encrypted identity backup, saved where you choose
>
> GOOD TO KNOW
> MagHop needs a Reticulum server to connect to: one you run, or one someone shares with you. A phone alone can't create a radio route. Your identity key, contacts and chats are stored on your device. MagHop collects no data apart from the reports you choose to send.

Notes for the description:

- **Source and license (required).** MagHop is distributed under the GNU General Public License with an additional permission for app stores (`LICENSE-EXCEPTION`). That permission requires the listing to tell users where to get the source. Before submitting, add a closing block to the description with the address of the public source repository, for example: "OPEN SOURCE: MagHop is free software under the GNU General Public License. Source code: <public repository address>". See `docs/releasing.md`.
- "Voice notes": recording and playback are in the app (`Sources/MessengerUI/Attachments`). Drop the word if voice notes are not in the first release.
- "Checks the relay for messages that waited for you" includes Background App Refresh, which iOS schedules at its own pace. Don't promise instant background delivery: there are no push notifications.

## Keywords [99]

```text
messenger,encrypted,private,chat,reticulum,lxmf,mesh,offline,relay,secure,no phone number,decentral
```

Don't repeat words from the name or the subtitle ("MagHop", "chats", "private" and "Reticulum" already count, so "private" and "reticulum" can give way to other terms if space is needed). No other app names.

## Age rating questionnaire (suggested answers)

| Question | Answer | Why |
| --- | --- | --- |
| Violence, sexual content, profanity, horror, drugs, gambling themes, mature themes | None | MagHop ships no content of its own. |
| Medical or treatment information | None | |
| Simulated gambling, contests | None | |
| Unrestricted web access | No | Links in messages open in Safari; the app has no browser. |
| User-generated content | Yes | People send messages, photos, files and voice notes. |
| Messaging and chat | Yes | Anyone who knows an address can write, including strangers. |
| In-app controls (reporting, blocking) | Yes | Block an address (also by typing it), mute a chat, report a message from the chat or the contact details, first-contact banner on chats with unsaved senders. |
| Age assurance or parental controls | No | |
| Advertising | No | |

**Likely result.** The content questions are all "None", so the rating comes from the capabilities: unrestricted messaging with strangers plus user-generated content. Expect App Store Connect to propose **13+**, and consider choosing **16+**, because messages are end-to-end encrypted and nobody can filter them on a server. Check the exact tier when filling in the form: Apple's current questionnaire decides it.

**Guideline 1.2 (user-generated content).** Apple asks for a way to report content, to block abusive users, a timely response to reports and published contact details. MagHop has in-app reports sent to the moderators, blocking, and support at https://maghop.app/support/ and abuse@maghop.app. There is no content filter: say so plainly if App Review asks, and explain that end-to-end encryption means only the two devices can read a message; blocking takes effect on the device before a blocked sender's data is accepted.

## App Review notes (draft)

> MagHop is a messenger for Reticulum, an open, decentralized network. It has no accounts and no sign-in, so there is no demo account.
>
> HOW TO TEST
> 1. Launch MagHop and set up a new identity (not Restore from backup). The key is created on the device.
> 2. Enter any public name.
> 3. On "Connect to a server", enter host [PUBLIC SERVER HOST] and port [PORT], then Continue. The status under "Chats" changes to Connected.
> 4. Tap the plus button, Add contact, Enter LXMF address, and paste [DEMO CONTACT ADDRESS], our test contact. Send it a message: it answers within a minute.
> 5. Settings → Show my code shows your own address as a QR code. Settings → Privacy holds App Lock (PIN and Face ID), Notification previews, Blocked contacts and Remove photo metadata.
> 6. To see offline delivery, send a message to a contact that is not connected: the receipt changes to "Stored for delivery" when a relay holds it. Settings → Offline delivery shows the relay in use.
> 7. To report or block, open a chat, tap the contact's name at the top, then Report or Block.
>
> BACKGROUND MODES
> UIBackgroundModes contains only "fetch". MagHop uses Background App Refresh (BGAppRefreshTask "com.valeriogioia.maghop.refresh") to reconnect briefly to the user's server, collect messages that waited on a relay, retry messages still inside their 24-hour delivery window, and show a local notification. Each run stops within 25 seconds. MagHop does not use the audio, VoIP, location or remote-notification modes: voice notes play only while the app is open.
>
> ENCRYPTION
> MagHop encrypts messages end to end with the published Reticulum and LXMF protocols, using only standard algorithms from Apple's CryptoKit and CommonCrypto (X25519, Ed25519, AES, HMAC-SHA256, SHA-256), and HTTPS for in-app reports. It contains no proprietary or non-standard cryptography.
>
> PERMISSIONS
> Local network: to reach a Reticulum server on the user's network. Camera: to scan a contact's QR code or take a photo. Microphone: to record a voice note. Face ID: App Lock. Photo library (add only): to save a received photo.

Open items before submission:

- **No server App Review can reach.** The first launch suggests the public server Prometheus One (`1.maghop.app:4242`), and connects only after the user presses Connect. Before submitting, run a public Reticulum node that stays online during review, and give its host and port, plus a demo echo contact, in the review notes below.
- **Export compliance.** `Info.plist` sets `ITSAppUsesNonExemptEncryption` to true (since 0cea90e). In App Store Connect, answer that the app uses standard encryption algorithms only (CryptoKit, CommonCrypto, HTTPS); for France, file the ANSSI declaration or leave France out.
- **Privacy nutrition label.** "Data not collected" except for what the user sends in a report (their MagHop address, the reported address, the reason and selected messages): declare those as User Content and Identifiers, used for app functionality (moderation), not linked to tracking.

## Screenshots (6.9", 1320 × 2868)

Pop theme, light and dark, from the Debug build with the mock engine and its demo network, so there are no real addresses or people. They have no frames or captions. The status bar is set with `xcrun simctl status_bar override`. Each one was taken with `tools/sim-launch.sh <device> --reset-data --no-notification-prompt --display-name 'Sam Rivera'` plus the arguments below.

| File | Scene | Arguments |
| --- | --- | --- |
| `01-chats.png` | Chats with unread counts and "12 new messages in 3 chats" from the relay | `--mock-scenario off-done` |
| `02-conversation.png` | A conversation with replies, reactions and a photo | `--screen reference-photo` |
| `03-stored-for-delivery.png` | A message stored on a relay for an offline contact | `--mock-scenario off-stored` |
| `04-contact-delivery-path.png` | Contact details with personal status and Delivery path | `--screen path-contact` |
| `05-choose-relay.png` | Choose a relay for offline delivery | `--mock-scenario off-relays --screen choose-relay` |
| `06-my-contact-card.png` | My contact card with the QR code | `--screen my-card` |
| `07-app-lock.png` | App Lock with Face ID | `--screen app-lock-locked` |
| `08-notification-previews.png` | Notification previews in Settings → Privacy | `--screen notification-previews` |
