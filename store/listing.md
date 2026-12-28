# MagHop App Store listing

The texts for App Store Connect (RM-068), as entered on 2026-12-24. Character counts are in brackets. The iOS app (iPhone and iPad) and the Mac app share every text except the description. Screenshots are in `store/screenshots/` (RM-069).

## App information

| Field | Value |
| --- | --- |
| Name | MagHop |
| Subtitle | Private chats, no phone number [30] |
| Primary category | Social Networking |
| Secondary category | Utilities |
| Support URL | https://maghop.app/support/ |
| Marketing URL | https://maghop.app/ |
| Privacy policy URL | https://maghop.app/privacy/ |
| Copyright | 2026 Valerio Gioia |
| Release | Manual |
| Sign-in required | No |

**Category.** Social Networking is the better primary category: MagHop is a person-to-person messenger, and App Store users look for messengers there. Utilities fits as the secondary category for the network side (servers, relays, delivery paths), but as a primary category it would hide the app from people looking for a private chat app.

## Promotional text [146]

> Chat privately without a phone number, an email or an account. Your messages are end-to-end encrypted, so only you and your contact can read them.

## Description, iOS [1,738]

> MagHop is a private messenger for iPhone and iPad. No phone number, no email, no account: choose a name, share your address and start chatting. Your messages are end-to-end encrypted, so only you and your contact can read them.
>
> KEEP YOUR NUMBER TO YOURSELF
> MagHop creates an address on your device. Share it as a QR code or text with the people you want to hear from.
>
> ONLY YOU AND YOUR CONTACT CAN READ IT
> Messages are encrypted on your device and opened with your contact's private key. The servers that pass them along can see when a message travels and how large it is, but they can't decrypt it.
>
> EVERYDAY MESSAGING
> - Photos, videos, files and voice notes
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
> WHEN YOUR CONTACT IS OFFLINE
> If someone is out of reach, an available relay can hold your encrypted message until they reconnect. Each message shows where it is: Sent, Stored for delivery, Delivered. MagHop keeps trying for 24 hours, and checks the relay for messages that waited for you.
>
> NO SINGLE COMPANY IN THE MIDDLE
> MagHop runs on Reticulum, a decentralized network that people run themselves, over the internet, local networks and radio. Use the server MagHop suggests, your own, or one someone shares with you, and add more than one. If a local Reticulum server is linked to compatible radio equipment, your messages can travel even when the internet is down.

## Description, macOS [1,742]

> MagHop is a private messenger for the Mac. No phone number, no email, no account: choose a name, share your address and start chatting. Your messages are end-to-end encrypted, so only you and your contact can read them.
>
> KEEP YOUR NUMBER TO YOURSELF
> MagHop creates an address on your Mac. Share it as a QR code or text with the people you want to hear from.
>
> ONLY YOU AND YOUR CONTACT CAN READ IT
> Messages are encrypted on your Mac and opened with your contact's private key. The servers that pass them along can see when a message travels and how large it is, but they can't decrypt it.
>
> EVERYDAY MESSAGING
> - Photos, videos, files and voice notes
> - Replies and reactions
> - Profile photo and personal status, shared only with the people you choose
> - Delivery receipts, which you can turn off
> - Light and dark appearance
>
> YOU'RE IN CONTROL
> - App Lock with a PIN and Touch ID
> - Notification previews: name and message, name only, or no preview
> - Block an address, mute a chat, and report abuse from the app
> - Encrypted identity backup, saved where you choose
>
> WHEN YOUR CONTACT IS OFFLINE
> If someone is out of reach, an available relay can hold your encrypted message until they reconnect. Each message shows where it is: Sent, Stored for delivery, Delivered. MagHop keeps trying for 24 hours while it is open, and checks the relay for messages that waited for you.
>
> NO SINGLE COMPANY IN THE MIDDLE
> MagHop runs on Reticulum, a decentralized network that people run themselves, over the internet, local networks and radio. Use the server MagHop suggests, your own, or one someone shares with you, and add more than one. If a local Reticulum server is linked to compatible radio equipment, your messages can travel even when the internet is down.

Notes for both descriptions:

- **Source and license.** MagHop is distributed under the GNU General Public License with an additional permission for app stores (`LICENSE-EXCEPTION`). Its second condition asks that the app or its listing tells people prominently where the source is, and that it is offered under the GPL, version 3 or later. The listing does not say it, so the app must: **Settings → Licenses** (**Help → Licenses** on the Mac) starts with the license and the link to the source. Check that screen before each submission. If it ever goes, the description must name the source and the license again. See `docs/releasing.md`.
- **Reticulum** is in the description and in the keywords, so that people looking for a Reticulum messenger find MagHop.
- **The server MagHop suggests** is Prometheus One: the setup offers it first, and connects only after the user presses Connect.
- **"Checks the relay for messages that waited for you"** includes Background App Refresh on iPhone and iPad, which iOS schedules at its own pace. Don't promise instant background delivery: there are no push notifications. The Mac app keeps trying only while it is open.

## Keywords [94]

```text
messenger,encrypted,secure,messaging,text,offline,mesh,decentralized,reticulum,lxmf,relay,e2ee
```

Don't repeat words from the name or the subtitle: "MagHop", "private", "chats", "phone" and "number" already count. No other app names.

## Age rating questionnaire

The answers as entered on 2026-12-24:

| Question | Answer | Why |
| --- | --- | --- |
| Parental controls | No | |
| Age verification | No | |
| Unrestricted web access | No | Links in messages open in the browser; the app has none. |
| User-generated content | Yes | People send messages, photos, files and voice notes. |
| Social media | No | |
| Social media disabled for users under 13 | No | |
| Messaging and chat | Yes | Anyone who knows an address can write, including strangers. |
| Shared location | No | |
| Advertising | No | |
| All other questions (parts 2 to 6) | None or No | MagHop ships no content of its own. |

**Rating: 13+.** App Store Connect calculated 4+ from these answers. The owner chose the higher rating 13+ on 2026-12-24, which matches the privacy policy. Strangers who know an address can write, and messages are end-to-end encrypted, so nobody can filter them on a server.

**Guideline 1.2 (user-generated content).** Apple asks for a way to report content, to block abusive users, a timely response to reports and published contact details. MagHop has in-app reports sent to the moderators, blocking (also by typing an address), and support at https://maghop.app/support/ and abuse@maghop.app. There is no content filter: say so plainly if App Review asks, and explain that end-to-end encryption means only the two devices can read a message; blocking takes effect on the device before a blocked sender's data is accepted.

## App Review notes (draft)

> MagHop is a messenger for Reticulum, an open, decentralized network. It has no accounts and no sign-in, so there is no demo account.
>
> HOW TO TEST
> 1. Launch MagHop and set up a new identity (not Restore from backup). The key is created on the device.
> 2. Enter any public name.
> 3. On "Choose a server", keep Prometheus One selected and press Connect. The status under "Chats" changes to Connected.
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

- **Server and demo contact for App Review.** The setup suggests the public server Prometheus One (`1.maghop.app:4242`), so App Review can connect without one of its own: keep it online during the review. Still missing is a demo contact that answers. Put its address in the review notes above.
- **Export compliance.** `Info.plist` sets `ITSAppUsesNonExemptEncryption` to true (since 0cea90e). In App Store Connect, answer that the app uses standard encryption algorithms only (CryptoKit, CommonCrypto, HTTPS); for France, file the ANSSI declaration or leave France out.
- **Privacy nutrition label.** "Data not collected" except for what the user sends in a report (their MagHop address, the reported address, the reason and selected messages): declare those as User Content and Identifiers, used for app functionality (moderation), not linked to tracking.

## Screenshots

Pop theme, light only, US English, without frames or captions. The folders are in `store/screenshots/`.

### iPhone and iPad

Eight opaque sRGB PNG files per size, the same scenes in the order of the store page, in portrait. Every size comes from a simulator of that size and is never scaled.

| Folder | Pixels | Simulator (iOS 27.2) | App Store Connect |
| --- | --- | --- | --- |
| `iphone-6.3/light/` | 1206 × 2622 | iPhone 17 Pro | iPhone with Dynamic Island, medium display: required |
| `iphone-6.9/light/` | 1320 × 2868 | iPhone 17 Pro Max | iPhone with Dynamic Island, large display: optional |
| `ipad-13/light/` | 2064 × 2752 | iPad Pro 13-inch (M5) | iPad 13-inch display: required for iPad |

The sizes were checked on 2026-12-28 against [Apple's specifications](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/), which take up to ten pictures per size. From April 2027 apps built with the iOS 27.1 SDK or later also need iPhone Duo pictures (1398 × 2034 and 2007 × 2853); there are none yet.

| File | Scene | Arguments |
| --- | --- | --- |
| `01-conversation.png` | A conversation: photo, reply and reactions | `--open-chat <Maya>` |
| `02-chats.png` | Chats with unread messages, and the way to Contacts | `--screen refresh-up-to-date`; on iPad `--open-chat <Noor>` |
| `03-video.png` | A video sent in a chat | `--screen video-sent` |
| `04-my-contact-card.png` | My contact card with the QR code | `--screen my-card` |
| `05-app-lock.png` | App Lock with Face ID | `--screen app-lock-locked` |
| `06-contacts.png` | Contacts | `--screen contacts-empty` |
| `07-stored-for-delivery.png` | Messages stored for a contact who is offline | `--open-chat <Sofia>` |
| `08-notification-previews.png` | Notification previews in Settings → Privacy | `--screen notification-previews` |

Every scene also has `--mock-engine --mock-scenario quiet --display-name 'Sam Rivera' --no-notification-prompt`.

They come from `tools/ios-store-shots/shots.sh <device> design/shared/chat/cabin.jpg <folder>` with the Debug app on a new simulator in light appearance and US English, then `tools/ios-store-shots/clean.py <folder> store/screenshots/<size>/light`:

- The conversations are those of the Mac pictures, from `tools/mac-store-shots/seed.py`: people, addresses and texts are invented, and the mock engine never connects. `03-video.png` has its own conversation with Maya (`SEED_CHAT=video`) and the clip the app draws; `02-chats.png` on iPad has a longer one with Noor (`SEED_CHAT=chats`). The cabin photo is the designer's, see Mac below.
- `contacts-empty` is the Contacts board that adds nobody, so the list shows the people of `seed.py`. The demo network still writes to Chats there; `SEED_CHAT=contacts` keeps its people out through the block list.
- The app runs in a time zone in which it is 9:41. The status bar is set with `xcrun simctl status_bar <device> override --time 09:41 --dataNetwork wifi --wifiMode active --wifiBars 3 --cellularMode active --cellularBars 4 --operatorName "" --batteryState discharging --batteryLevel 100` (with a full date iPad shows the wrong weekday).
- `clean.py` removes the alpha channel and compresses the files without loss. It also paints over two marks of the simulator with the plain color around them: a dot of one point in the top left corner and, on iPad, the window resize handle in the bottom right corner.

### Mac (2880 × 1800)

In `store/screenshots/mac/light/`: eight opaque sRGB PNG files, in the order of the store page. Pop theme, light only, US English, no captions. App Store Connect takes up to ten Mac pictures of 1280 × 800, 1440 × 900, 2560 × 1600 or 2880 × 1800 (checked on 2026-12-28).

| File | Scene | Arguments |
| --- | --- | --- |
| `01-chat.png` | Chats with an open conversation: photo, reply and reactions | `--open-chat <Maya>` |
| `02-contact-details.png` | Contact details beside the chat, with a personal status | `--open-chat <Maya> --screen contact` |
| `03-contacts.png` | Contacts with its search field | `--open-chat <Maya> --screen mac-sheet-contacts` |
| `04-video-draft.png` | A video ready to send, with its metadata removed | `--screen video-draft-private` |
| `05-connection.png` | Connection with Prometheus One | `--open-chat <Maya> --screen mac-sheet-connection` |
| `06-offline-delivery.png` | Messages stored for a contact who is offline | `--open-chat <Sofia>` |
| `07-notification-previews.png` | Settings → Notifications with Name only | `--open-chat <Maya> --screen mac-settings-notifications` |
| `08-app-lock.png` | App Lock asks for the PIN | `--open-chat <Maya> --screen app-lock-pin` |

Every scene also has `--mock-engine --mock-scenario quiet --display-name 'Sam Rivera' --no-notification-prompt` and `--window-size 1280x824` (`1280x804` for Contact details, `960x640` for App Lock).

They come from `tools/mac-store-shots/shots.sh design/macos/lake.jpg`, run between 09:41 and 11:30 on a Mac with a Retina display and a logged-in user (the screen may be locked). It builds the Debug app with its own bundle identifier and takes every scene in light (`SCHEMES="light dark"` also makes the dark ones):

- `seed.py` writes the conversations into the mock store. People, addresses and texts are invented, and the mock engine never connects, not even to Prometheus One. Maya's known path comes from the `quiet` scenario of the mock engine. The portraits are the drawn ones of the demo network.
- The cabin photo was made by the designer with an image generator on 2026-12-14 for MagHop's mockups; it has no stock source.
- `capture.m` is loaded into the app for the run and is not part of it. The app takes the picture of its own windows with their shadows, pixel for pixel at 2x, centred on a plain background (`#DFE3F6` light, `#262938` dark). Nothing is scaled, and it needs no screen recording permission.
- `capture.m` also draws the windows as active and makes Settings show notifications as On, because the Mac that takes the pictures is locked and never gave that permission.
