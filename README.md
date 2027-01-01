<p align="center"><img src="design/mockups/mvp-app-icon.png" width="92" alt=""></p>

# MagHop

**Private messaging without accounts or phone numbers.**

MagHop is a messenger for iPhone, iPad and Mac on the [Reticulum](https://reticulum.network/) network, built on [LXMF](https://github.com/markqvist/LXMF). It is free software under the GNU General Public License, version 3 or later, with an additional permission for app stores.

[App Store](https://apps.apple.com/app/id6851643540) · [Website](https://maghop.app/) · [Technical guide](TECHNICAL.md) · [Changelog](CHANGELOG.md) · [Releasing](docs/releasing.md) · [Design reference](design/README.md)

## Screenshots

| Chats | Conversation | App Lock |
| :---: | :---: | :---: |
| <img src="store/screenshots/iphone-6.9/light/02-chats.png" alt="The conversation list with sample contacts" width="250"> | <img src="store/screenshots/iphone-6.9/light/01-conversation.png" alt="A conversation with sample messages" width="250"> | <img src="store/screenshots/iphone-6.9/light/05-app-lock.png" alt="The App Lock screen" width="250"> |

Captured in the iOS Simulator with sample conversations.

## Features

- **Messaging**: one-to-one LXMF messages with delivery status. You can see whether a message was sent, stored for delivery, or delivered to the other device.
- **Offline delivery through relays**: when a contact is away, a propagation node (relay) holds the encrypted message until they reconnect. MagHop picks a relay automatically, the MagHop inbox first if you like, or you can choose one or turn relays off.
- **Voice notes**, with **transcription on this device**: record and play voice notes, and turn them into text without sending audio or text anywhere.
- **Photos, videos and files**: send and receive them in messages of up to 25 MB, shorten a video before you send it, and paste an image into the composer. Other apps may refuse messages over 1 MB.
- **Shared in chat**: browse and search the photos, videos, files, voice notes and links of a conversation.
- **Replies and reactions** to individual messages.
- **Contacts by QR code or address** (on the Mac, the code is read from an image), a shareable contact card, and an encrypted identity backup.
- **Instant notifications** on iPhone and iPad: an alert for a new message while the app is closed. MagHop's server sees when a message arrives for you, not what it says, and you can turn it off.
- **App Lock**: protect the app with its own PIN, and optionally Face ID or Touch ID.
- **Privacy controls**: notification previews, sending photos without their metadata, blocking, and abuse reports.

Not yet: calls, group chats, direct radio interfaces and Tor.

## Status

MagHop is on the [App Store](https://apps.apple.com/app/id6851643540) for iPhone and iPad with iOS 26 or later. The native Mac app for macOS 26 or later is waiting for Apple's review; until then, you can build it from source.

## How it works

Reticulum is a networking stack for building decentralized, encrypted networks. Anyone can run a node, and nodes can connect over the internet, a local network or other links. Every destination is addressed by a cryptographic hash, not by a server or a phone number.

LXMF is the messaging format that runs on top of Reticulum. Messages are signed and encrypted to the recipient, delivered directly when both sides are reachable, or stored on a propagation node until the recipient collects them. MagHop implements both protocols in Swift and stays wire-compatible with the Python reference implementations, so it can talk to other Reticulum and LXMF software.

## Getting started

Build and run the app from source with Xcode. The [technical guide](TECHNICAL.md) covers the [requirements](TECHNICAL.md#requirements), [building and testing the package](TECHNICAL.md#build-and-test), [running the iPhone and iPad app](TECHNICAL.md#ios-app-mvp) in the simulator or on a device, and [running the Mac app](TECHNICAL.md#mac-app). It also documents the [command-line tools](TECHNICAL.md#tools).

## Connecting to a node

MagHop reaches the Reticulum network through a node: a computer running Reticulum (for example the Python `rnsd`) with a TCP server interface that accepts connections. You enter its address and port when you set up the app, and you can add more than one.

On first launch, MagHop suggests the public server Prometheus One (`1.maghop.app:4242`). Nothing connects until you press **Connect**. To use another server, choose **Custom server**: a node shared by your community, or your own on a computer at home or on a server. A node on your local network works too.

## Privacy

- **End-to-end encryption.** Messages are encrypted to the recipient. Nodes and relays along the way can forward or store them but cannot read them.
- **No accounts.** Your identity is a key pair created on your device. There is no sign-up, phone number or email address.
- **No analytics.** The app contains no analytics or tracking.
- **On your device.** Voice note transcription runs on the device. Chats, contacts, settings and transcripts stay in the app's storage; your identity key is kept in the Keychain.
- **Reports.** When you report abuse, the app sends only what you reviewed (the reported address, the reason, an optional note and the messages you selected) to the MagHop report relay. The [report API](docs/report-api.md) describes exactly what is sent.

Your public name and address help others find you, and anyone with your address can send you messages. The node you connect to can see your IP address, and network participants may see when traffic passes and how large it is.

## Project layout

| Path | Contents |
| --- | --- |
| `Sources/RNSKit` | The Reticulum and LXMF protocol library, with no UI dependencies. |
| `Sources/MessengerCore` | The messaging engine, the store, and the app model. No UI framework. |
| `Sources/MessengerUI` | The SwiftUI screens. |
| `App/` | The iPhone and iPad app and the Mac app: an Xcode project whose targets host the `MessengerUI` screens. |
| `Tests/` | Unit tests and test vectors generated from the Python reference implementations. |
| `tools/` | Helper and test-vector scripts. |
| `design/` | The design system, mockups and SwiftUI kit. |

## Contributing

Contributions are welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md) before opening an issue or a pull request.

## Security

Please report security issues privately, as described in [SECURITY.md](SECURITY.md).

## License

MagHop is released under the [GNU General Public License, version 3 or (at your option) any later version](LICENSE), with an [additional permission](LICENSE-EXCEPTION) that allows distribution through the Apple App Store and comparable app stores. You may use, change and redistribute MagHop, also commercially, as long as you publish the source of what you distribute under the same license.

See [NOTICE](NOTICE) for the protocols it implements and third-party credits.
In the app, open **Settings → Licenses** to read all three documents offline.
