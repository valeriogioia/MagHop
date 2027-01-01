# App Store compliance

This page records two App Store compliance decisions: the privacy manifest (RM-066) and the encryption export declaration (RM-065). It explains what the repository declares, why, and what the owner must do in App Store Connect.

This is engineering guidance, not legal advice. The owner is responsible for the final export classification.

## Privacy manifest

The app declares its privacy behaviour in `App/MagHop/PrivacyInfo.xcprivacy`, which is bundled at the root of `MagHop.app` (in `Contents/Resources` on the Mac).

The Swift package targets compiled into the app (`RNSKit`, `MessengerCore`, `MessengerUI`) are static code inside the app binary, not separate frameworks or bundles. The app's manifest covers them, so they need no manifest of their own. The app has no third-party SDKs. `Phase0UI` and the command-line tools are not linked into the app.

If an app extension is added (for example a Notification Service Extension), it needs its own `PrivacyInfo.xcprivacy` covering the code it links.

### Required-reason APIs

The audit searched the app target and every package target linked into the app. It looked for each API in Apple's required-reason list.

| Category | Call sites | Reason | Why |
| --- | --- | --- | --- |
| User defaults | `MessengerCore/AppLock/AppLockController.swift` (`UserDefaults.standard`); `MessengerCore/Notifications/NotificationPreview.swift`; `MessengerCore/Store/AppearancePreferences.swift`; `MessengerUI/DesignSystem/MagHopDesignSystem.swift` (`@AppStorage`); `MessengerUI/Views/MessengerRootView.swift` (`@SceneStorage`); `MessengerUI/AppLock/AppLockGuard.swift`, `MessengerUI/Identity/IdentityImportViews.swift` and `MessengerUI/Support/NotificationPreviewEnvironment.swift` (`UserDefaults(suiteName:)` for local screenshot and test suites); `MessengerCore/Attachments/VoiceOpeningPause.swift`, `VoiceTranscription.swift` and `VoiceNoteExport.swift`, `MessengerCore/Backup/DeviceBackupPolicy.swift`, `MessengerCore/Store/ServerDisplayOrder.swift` and `MessengerUI/Views/DuoReading.swift` (`UserDefaults.standard`); `MessengerUI/Views/PrivacySettingsView.swift` (`@AppStorage`) | `CA92.1` | Settings that only the app reads and writes. No suite is an App Group. |
| File timestamp | `RNSKit/IdentityFile.swift` (`FileManager.attributesOfItem`, reads permission bits only); `MessengerCore/Attachments/AttachmentFileStore.swift` (`URL.resourceValues` for `.fileSizeKey`); `MessengerCore/Attachments/FileExport.swift` and `VoiceNoteExport.swift` and `MessengerCore/AppModel/MessengerModel+Transcripts.swift` (`attributesOfItem`, size and type of stored attachments) | `C617.1` | Metadata of files inside the app container. `attributesOfItem` returns timestamps along with the permissions, so it is declared to be safe. |
| System boot time | `RNSKit/TCPClientInterface.swift` and `MessengerCore/Engine/HubGuard.swift` (`DispatchTime.now().uptimeNanoseconds`); `MessengerCore/AppModel/DeliveryPathFinder.swift`, `MessengerCore/Activity/ActivityLogFeed.swift`, `MessengerCore/Engine/SendQueue.swift`, `MessengerCore/Video/MediaActivity.swift`, the two search models in `MessengerCore/Contacts` and `MessengerUI/Views/Servers/ServerReorderList.swift` (`ContinuousClock`) | `35F9.1` | Elapsed time between events inside the app (timeouts, write pacing). None of them calls `systemUptime` or `mach_absolute_time` directly, but these clocks are derived from them, so the category is declared to be safe. The value never leaves the device. |
| Disk space | `MessengerCore/Video/VideoPreparer.swift` (`URL.resourceValues` for `.volumeAvailableCapacityKey`) | `E174.1` | Before a chosen video is copied, the app checks that there is room for it and says so when there is not. The value never leaves the device. |
| Active keyboards | `MessengerUI/Views/ReactionViews.swift` (`UITextInputMode.activeInputModes` in `EmojiTextField`) | `54BD.1` | The custom reaction field opens the emoji keyboard when the device has one, so the visible behaviour depends on the active keyboards. |

Other calls that were checked and need no declaration: `ProcessInfo.activeProcessorCount`, `arguments`, `environment` and `operatingSystemVersion`, and `UIDevice.systemName` and `systemVersion` (shown in the activity-log export, which the user shares with the share sheet).

When code is added, update this table and the manifest together. If settings move into an App Group shared with an extension, add `1C8F.1` to the user defaults entry.

### Tracking and collected data

- `NSPrivacyTracking` is false, and `NSPrivacyTrackingDomains` is empty. The app has no analytics, advertising or third-party SDKs.
- Messages travel end-to-end encrypted over Reticulum. Relays may hold encrypted messages until delivery, but the developer cannot read them, so they are not "collected".
- Photos and videos sent in chats keep their metadata, the location included, unless **Settings → Privacy → Remove metadata** is on. Items added from Files on iPhone and iPad always keep it. It travels inside the encrypted message to the recipient only, so it is not collected and needs no Location entry. The app itself never asks for the location.

**Abuse reports.** Apple counts data as collected when it is sent off the device and kept longer than needed to serve the request in real time. An in-app report goes to `https://maghop.app/api/report`. The report relay emails it to the moderator inbox, where it is kept, so a report counts as collected. It contains:

| Report content | Apple data type | Linked to the user | Tracking | Purpose |
| --- | --- | --- | --- | --- |
| The messages the reporter selects, with their times | Emails or Text Messages | Yes | No | App Functionality |
| The reporter's MagHop address (identity public key) and the reported address | User ID | Yes | No | App Functionality |
| The reason and the optional note | Other User Content | Yes | No | App Functionality |

The data is linked because the report carries the reporter's identity, and moderators use it to reply. The purpose is App Functionality, because moderation and abuse prevention are security functions in Apple's definitions. The relay does not put the reporter's IP address in the email. It uses the IP address only for in-memory rate limiting, which is not collection.

**Instant notifications** (iPhone and iPad). MagHop's server links an address to a device only after the person saw the notice, pressed Continue with the switch on, and allowed notifications. Turning the switch off, deleting the identity or erasing the data removes the link. The server keeps the link, so it counts as collected:

| Kept by the service | Apple data type | Linked to the user | Tracking | Purpose |
| --- | --- | --- | --- | --- |
| The MagHop address | User ID (already declared for reports) | Yes | No | App Functionality |
| The device token from Apple | Device ID | Yes | No | App Functionality |
| When the last message with an alert arrived, when the app last renewed the link, and whether Apple took an alert | Other Usage Data | Yes | No | App Functionality |

Apple names neither push tokens nor message times in its list. These types are our choice, on the careful side. Not declared: the size of a message, which the service sees and does not keep, and the fingerprints of updates without an alert, which have no address, are kept for at most 54 hours and are linked to nobody.

**One manifest for both apps.** The Mac app has no Instant notifications, sends no device token and has no push entitlement, but it bundles the same file. That is right: the iPhone, iPad and Mac apps are one app in App Store Connect with one set of App Privacy answers for all platforms, and the manifest must agree with those. It says what the app may collect at most, so the Mac app collects less than it declares, never more. A manifest of its own would have to repeat the whole table of required-reason APIs, since both apps compile the same package, and could then drift apart. Split it only if Apple ever asks for answers per platform.

**Alternative.** Apple exempts "optional disclosure" from the label when all of these are true:

- the data is not used for tracking or advertising;
- collection is infrequent, optional and not part of the primary functionality;
- the user provides the data in a form that shows what is sent and their account name;
- the user chooses to send it each time.

The report review screen meets most of this: it lists every field and shows "Your MagHop address". So declaring nothing is arguable. The manifest takes the conservative route and declares the three types. None of this applies to Instant notifications, which are part of the primary functionality and on by default.

**What the owner must do.** In App Store Connect, under App Privacy, answer "Yes, we collect data". Select these five types, each linked to the user, not used for tracking, with the purpose App Functionality: Emails or Text Messages, User ID, Other User Content, Device ID and Other Usage Data. The last two are new with Instant notifications: publish them when the first version with that feature is released, not before, because the answers count at once and for every version. The privacy policy changes on the same day (see [releasing.md](releasing.md#the-release-with-instant-notifications)). Keep the label, the manifest and the privacy policy (`https://maghop.app/privacy/`, in the website repository) consistent.

## Encryption export compliance

### What the app does

MagHop uses encryption for confidentiality, not only for authentication. It implements the Reticulum and LXMF protocols for end-to-end encrypted messaging:

- X25519 key exchange
- Ed25519 signatures
- HKDF
- AES-256-CBC with HMAC-SHA256 tokens
- SHA-256

The primitives come from CryptoKit and CommonCrypto. The protocol around them is the app's own code. HTTPS through `URLSession` is used for reports. Identity backups are encrypted with a password. MagHop makes no device backups itself; chats enter iCloud or computer backups made by iOS only when the owner turns on *Include chats in device backups* (see TECHNICAL.md, Device backups).

All the algorithms are standards published by NIST and the IETF (FIPS 197, RFC 7748, RFC 8032, RFC 5869, RFC 2104, FIPS 180-4). None is proprietary. Apple's question is about the algorithms, not the protocol, so the protocol being Reticulum's does not make the encryption "proprietary".

### US EAR classification

- An end-to-end messaging app does not qualify for the "primary function is not information security" exclusion (Note 4 to Category 5 Part 2). That note excludes items whose primary function is communications.
- The app is mass-market software: it is sold to the public through the App Store, the user cannot change the cryptography, and the user installs it without support. Under Note 3 to Category 5 Part 2 and License Exception ENC § 740.17(b)(1), it classifies as **5D992.c**. It can be exported without a licence to every destination except embargoed countries and prohibited end users.
- **No annual self-classification report is needed.** The BIS rule of March 2021 removed the report for mass-market end-user items. The report is still required for mass-market components, chipsets and their executable software, and for items with non-standard cryptography. A finished messaging app using standard algorithms is none of these.
- No CCATS is needed, because the algorithms are standard.

### Info.plist key

`ITSAppUsesNonExemptEncryption` is **not set**, so App Store Connect asks the encryption questions for every build.

- `true` is refused at upload: "Invalid Export Compliance Code" (seen on 2026-12-28 with 1.0.0). With `true`, the build also needs `ITSEncryptionExportComplianceCode`, and Apple gives that code only for approved documentation. MagHop has none, because it needs none outside France.
- `false` would say that the app uses no encryption or only exempt encryption. MagHop has its own end-to-end encryption with standard algorithms ("industry standard algorithm, not provided within the Apple operating system"), so don't set it without checking Apple's current definition first. The developer is liable for a wrong claim.

### What the owner must do in App Store Connect

1. After each upload, App Store Connect asks about encryption (**Manage** next to the build). Answer:
   - Does the app use encryption: **Yes**.
   - Algorithm type: **Standard encryption algorithms instead of, or in addition to, using or accessing the encryption within Apple's operating system**. Do not choose proprietary, and do not choose "None of the algorithms mentioned above".
   - Available on the App Store in France: answer according to the choice in step 2.
2. **France.** Choose one:
   - **Distribute in France:** file a declaration of supply of a cryptology means with ANSSI (the French national cybersecurity agency). The legal basis is article 30 of law 2004-575 (LCEN) and decree 2007-663. The form is on the ANSSI site, under the cryptology regulatory controls. ANSSI acknowledges a complete file, and supply may start one month after filing unless ANSSI objects. Upload the declaration or ANSSI's acknowledgement in App Store Connect (App Information, App Encryption Documentation).
   - **Do not distribute in France yet:** remove France from availability under Pricing and Availability, and answer "No" to the France question.
3. Answer the questions again for each build. If documentation is filed one day (for example for France) and Apple approves it, Apple gives an export compliance code: then set `ITSAppUsesNonExemptEncryption` to `true` and `ITSEncryptionExportComplianceCode` to that code in `App/project.yml`, and later builds skip the questions. TestFlight builds stay in "Missing Compliance" until the questions are answered.
4. No US filing is needed (no CCATS and no annual report). Keep this page as the internal classification record (5D992.c, § 740.17(b)(1) mass market).
5. The developer is in the EU. The EU dual-use regulation (2021/821) releases mass-market cryptography through the Cryptography Note (Note 3 to Category 5 Part 2), so EU distribution needs no export authorisation.

Review this page if the app adds a non-standard algorithm, sells to governments, or ships the cryptography as a separate SDK.
