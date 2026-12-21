# MagHop for Mac · Desktop interaction review

21 December 2026 · Mac source `cfc4409` · design `b482cd0` · merged into `macos-app` at `e473f00`

[Visual comparison](UI-review.html) · [Colors and installed build](UI-review-2026-12-21.md) · [Mac specifications](README.md) · [51 screens in four appearances](Boards.html)

**Decision.** Keep the Mac window, native editor and system services. Fix the points where a shared screen assumes one phone-sized navigation stack, direct touch input or an iOS service. The main risks are actions with no visible result, focus going to the wrong field, loss of a draft or reading position and an incomplete Settings scene.

## What to build first

| Batch | Owner and scope | Ready when |
| --- | --- | --- |
| 1 | Composer and media · [04–07](#composer-and-media) | One click opens the Mac file panel. Every enabled Save and Share action has a destination. A subsequent draft survives. |
| 2 | Window state · [01–03](#windows-and-commands) and [17](#settings-and-identity) | Commands follow the active surface. Settings and notification clicks target the intended window. App Lock has one owner. |
| 3 | Conversation and search · [08–11](#messages-and-search) | Keyboard, secondary click and VoiceOver can reach the same actions. Repeated matches and Show in chat reach the exact message. |
| 4 | Contacts and networking · [12–16](#contacts-collections-and-network) | QR import, address paste, Connection, logs and permissions work without mobile-only services. |
| 5 | Settings and polish · [18–21](#settings-and-identity) | Recovery, backup language, onboarding, confirmation sheets and help are Mac-specific. |

The approved **Attach File…** decision applies immediately, independent of recording support. Keep the existing iPhone and iPad source menus. The [Mac kit](MagHopMacKit.swift) demonstrates `NSOpenPanel`. The **Save…** and **Share…** commands remain separate.

## Evidence and scope

- **Live** identifies something observed in the installed 0.1.0 (2) session. Its exact source revision is unknown. The [first report](UI-review-2026-12-21.md) records the four-appearance coverage. A live observation in one state is not a pass for all states.
- **Source** identifies a reachable route or implementation in `macos-app` at `cfc4409`. **Verify** describes a risk or untested outcome. The static pass covered the Mac target, all 45 `MainRoute` cases, the five main-window sheet types, all eight Settings panes, the shared controls, and their Mac-specific service calls. Some routes have no Mac entry point.
- The release-configuration scan covered 115 MessengerUI Swift files, 145 MessengerCore files and the Mac app entry. It excluded iOS, simulator, UIKit-only and debug branches and retained Mac, AppKit, Speech and Core Image code. I traced candidate strings, gestures, keyboard handlers and presenters back to the Mac scenes. A common SwiftUI view or a mobile term in an inactive branch alone is insufficient evidence.
- All source paths below start at `Sources/MessengerUI/` unless noted. Use `git show cfc4409:Sources/MessengerUI/Mac/MacScenes.swift` from any branch. The design merge at `e473f00` did not change `App/` or `Sources/`.

## Windows and commands

### 01 · P1 · Scope shortcuts to the active window

**Source.** `Mac/MacScenes.swift:39–96` opens the main window before dispatching commands. `Mac/MacAppState.swift:29–51` knows about onboarding, a main sheet and selection. `Mac/MacHomeView.swift:82–87,106–112` sets the sheet flag for its own five sheets. A nested photo, search, sharing, reporting or recording surface can own focus independently. Shared files also bind ⌘F in `SharedInChat/SharedInChatView.swift:240`.

**Change.** Route local commands through the focused scene and current presentation. Reserve explicit **Window → MagHop** for raising the main window. Disable unavailable chat commands in Settings, during setup, under a lock or over an unrelated sheet. Give the topmost surface first chance at Escape. Use **Hide Sidebar** while the list is visible and **Show Sidebar** while hidden. Keep the existing ⌃⌘S shortcut.

**Verify.** With Settings active, press ⌘F, ⌘I and ⇧⌘A. They must never edit the hidden thread. In Shared files, ⌘F searches the collection. Esc clears the current transient layer before closing its parent. After closing, restore the initiating control.

### 02 · P1 · Restore the destination window and preserve unread state

**Source.** `Mac/MacScenes.swift:141–188` handles app activity and notification clicks. `Support/MessengerSession.swift:67–83` and `Mac/MacSettingsWindow.swift:118–121` forward a destination. `Mac/MacHomeView.swift:88–93` selects it when a view is present. The forwarding code does not explicitly reopen or unminimize the conversation window. `MessengerCore/AppModel/MessengerModel.swift:2070–2088,2204` uses app foreground state for visibility and notifications.

**Verify.** Use a demo identity. Compare the selected conversation frontmost, minimized, closed with Settings open, hidden behind a sheet, locked, and visible after wake. A notification click or **Message** from Settings should bring the right thread forward exactly once after access is available. App activation through Settings alone must never mark an unseen message read. Preserve pending items and the 24-hour deadline across sleep. Retain the wake handling at `Mac/MacScenes.swift:125–132`.

### 03 · P2 · Give each task a desktop-sized surface

**Live + source.** `Mac/MacConversationPane.swift:84–134` assigns one size to all three contact tasks, another to both network tasks and a generic **Done** toolbar. `Contacts/ContactComponents.swift:28–60,447–460` also draws its own large heading. The result is a repeated title in New chat and Add contact. A shared stack can also replace the whole reading column with Message info.

Use one title. Start at the [New chat](../MagHop-macOS.html?screen=new) and [Add contact](../MagHop-macOS.html?screen=add) 440 pt designs. Reserve 594 pt for Connection and 812 pt for Activity log where space allows. A small display requires a fitting sheet and internal scrolling. Give Message info a compact panel or inspector. Use the existing native split, 260–400 pt sidebar and 282 pt inspector. Test both sides of the 745 and 1,025 pt breakpoints, the 540 × 500 minimum and a large window. With Reduce Motion, replace the slide in `Mac/MacHomeView.swift:236–255` with an immediate change.

## Composer and media

### 04 · P1 · Open the file chooser directly

**Live + source.** The installed Attach sheet offers **Photo library**, **Camera** and **Files**. The paperclip and ⇧⌘A enter the source menu through `Views/ChatView.swift:453,825,2870–2877`. `Views/AttachmentComposer.swift:18–32,559–564,598–608,629–637` includes a camera route whose actual presenter is iOS-only.

**Required.** Paperclip, **File → Attach File…** and ⇧⌘A open one `NSOpenPanel` attached to the invoking window. Include ordinary files, photos and audio. No intermediate picker, Photos access, capture action or microphone request. Disable folders. Cancel retains the insertion point, text, reply and staged items. Selection opens [attachment review](../MagHop-macOS.html?screen=attachment). Only **Send** enqueues. Keep standalone recording on the microphone. Use the spoken label **Attach file**. See [Attach on Mac](README.md#attaching-files-on-mac).

### 05 · P1 · Keep input responsive and preserve the next draft

**Source.** `Views/ChatView.swift:484–489` accepts dropped URLs. `Views/AttachmentComposer.swift:586–596,765–779` loads data synchronously. An unreadable first image can disappear. `Views/ChatView.swift:871–901` clears the attachment draft after awaiting the send, while text-only send clears before acceptance. `MessengerCore/AppModel/MessengerModel+Attachments.swift:102–110` can suspend before returning.

Use the same validation for drop, paste and selection. Accept readable local files. Keep file access valid during loading, read and resize off the UI thread, surface failures per item and preserve the other items. Compare the destination and draft revision when accepting an async result. Clear only the accepted snapshot. **Verify** by sending an attachment through the mock engine, typing the next sentence immediately, then switching chats. Simulate a delayed acceptance, failure and cancellation. The new text and previous unsent content must remain recoverable.

### 06 · P1 · Separate voice playback from recording

**Live + source.** The mic is missing. `Support/MessengerAppDelegate.swift:5,60` installs the voice module on iOS. `Attachments/VoiceNotes.swift:21–27` normally registers both slots. Without registration, `Views/VoiceNoteSlots.swift:29–38` leaves them empty. `Views/AttachmentBubbles.swift:129–143` falls back to an export row and `SharedInChat/SharedInChatView.swift:612–617` can show unavailable for a locally stored note. `Attachments/VoiceCapture.swift:29–54` has no Mac capture path.

Register supported playback independently. Use the [idle mic and emoji](../MagHop-macOS.html?screen=chat), [recording controls](../MagHop-macOS.html?screen=record) and [inline player](../MagHop-macOS.html?screen=audio). Check a missing input device, denial, stop, cancel, review, send and keyboard operation with the user's explicit recording action. Keep playable named audio under **Files**. The inactive phone recorder’s “this iPhone” wording must be replaced before enabling it on Mac.

### 07 · P1 · Complete Save and Share for each object

| Object | Finding | Required result |
| --- | --- | --- |
| Chat photo | **Keep.** `Views/PhotoViewer.swift:116–126,368–445` has a separate Mac bar. | Esc, ⌘S, system Share and **Save…** remain. The Mac viewer correctly bypasses the iOS **Save to Photos** action. |
| Recording | **Keep.** `Attachments/VoiceNoteExporter.swift:217–233` and `Mac/MacFileSaver.swift:26–63` use Mac save and sharing services. | Reuse these services for available recordings, including in the shared collection. |
| Ordinary file | `Views/AttachmentBubbles.swift:124–127` opens preview. `SharedInChat/FilePreviewViews.swift:310–331` provides Done. `Views/ChatView.swift:1919–1944` limits export actions to voice and named audio. | Add **Save…** and **Share…** for complete files, including ZIP and GPX, without expanding preview eligibility. |
| Named audio | `Views/AttachmentBubbles.swift:513–525,573–579` stages Share data but presentation is iOS-only. `SharedInChat/FilePreviewViews.swift:173–176` and `SharedInChat/SharedInChatView.swift:547–552` have empty save callbacks in fallback paths. | Supply a real destination, clean up after completion or cancel, and expose an error or disable unavailable actions. |
| Contact card | `Identity/MyContactCardView.swift:246–252,277–287` uses the clipboard for Share on Mac. | Present a native share picker with the initials-only export and text. Only **Copy** changes the clipboard. |
| Activity log | `ActivityLog/ActivityExportReview.swift:104,114–126,186–195` stages a text file. Only iOS presents the sheet. | Share the reviewed file using a native service or **Save…**. Preserve anonymization, preview and cancellation. |

Use **Save…** for the menu and **Save [filename]** for speech. Remove **to Files** from `Views/ChatView.swift:2654` and `Attachments/AudioFileBubbleContent.swift:199` on Mac. Verify success, cancellation, write failure, repeated save and an unavailable source. Never silently substitute clipboard copy for Share.

## Messages and search

### 08 · P1 · Replace the touch menu and its timing guard

**Live.** Opening the menu dims the conversation and lifts the message. **Source.** `Mac/MacSecondaryClick.swift:39–55` already recognizes secondary click and Control-click. `Views/ChatView.swift:1804–1827,1847–1866` still installs a 0.4 s primary hold. `Views/ReactionViews.swift:213–265,274–303` lays out a touch overlay. The shared 0.8 s post-open guard in `Views/ChatView.swift:238–245,905–926` also sits on the callbacks used by Message info and some file commands at 1891–1944 and 2151–2152.

Use a contextual menu anchored at the pointer or focused bubble. Add Reply and More on hover and keyboard focus, with Shift-F10 as the keyboard equivalent. Preserve standard text selection and its Copy menu. Suppress only the initiating pointer release. **Verify** Message info and audio Save/Share immediately after opening and again after one second. Both choices must work once. Leave the real horizontal reply gesture on touch platforms as already gated in `Views/ReplyViews.swift:346–352`.

### 09 · P1 · Give Find one keyboard owner

**Live.** ⌘F opens search while Message retains focus. **Source.** `Mac/MacComposerField.swift:59–71,109–123` requests first responder on updates and sets focus when editing begins. `Views/ChatView.swift:328–345` and `Views/ChatSearchViews.swift:35–45,83–86` introduce a competing field.

Clear editor focus on resign. Request it once on an intentional transition. Return advances results in Find. Escape returns to Message and restores selection. Keep the existing AppKit text view, Undo, Shift-Return, marked-text confirmation and explicit image paste. Verify with a draft and with a composition input method. A search term must never reach Send.

### 10 · P1 · Navigate to a message, including inside the current chat

**Source.** `Mac/MacChatsSidebar.swift:295–315,357–390,509–526` checks that the query matches the displayed results when drawing them. Return can still use prior hits during debounce. Arrow navigation covers chats only. `Mac/MacHomeView.swift:180–182,224–235,273–278` keeps the same conversation identity. `Views/ChatView.swift:354–356,527–537,1154–1176` handles initial positioning. `Mac/MacRouteView.swift:31–33,110–116` drops the exact message ID for **Show in chat**. A same-address selection can do nothing.

Use one result list with one selected item for pointer, arrows and Return. Reject stale hits. Forward a destination, message ID and request sequence on every selection. Dismiss the collection, scroll to the exact source and highlight it once. Keep the draft and per-chat reading anchor. Check two hits in one thread, the same hit twice, query replacement before results arrive, deleted source, unrelated chat and a late delivery.

### 11 · P2 · Keep bubble actions available without a touch gesture

- **Late arrivals.** `Views/ChatView.swift:2200–2202,2471,2494–2506,2710–2716` can turn the whole late bubble into Message info. Bind details to the timing line. Allow selection, links, opening attachments and playback inside the message. Preserve arrival order and date separators.
- **VoiceOver.** Keep state-specific actions at `Views/ChatView.swift:2625–2660`. Where child elements are ignored, expose **Open photo**, **Open file** and playback when eligible. Check tab order and keyboard-only operation with a mixed message and an invalid signature.
- **Reactions.** `Views/ReactionViews.swift:593,663,690–698,765–774` has **Tap to remove** and an emoji field that clears non-emoji input. Use **Remove reaction**. Offer the system Character Viewer or implement actual filtering before promising search. Preserve the existing restrictions on reply and reaction eligibility.
- **Delivery.** Compare `Views/ChatView.swift:764–769,2042–2053,2274–2288` with `MessengerCore/AppModel/MessagePresentation.swift:363–375` and `MessengerCore/AppModel/MessengerModel+Attachments.swift:143–146`. Offer **Edit message** for an unchanged oversized attachment. Disable inapplicable retries for missing data or blocked destinations. Keep receipts, context menu, Message info and accessible actions consistent. Explain **MagHop retries while it’s running.** Closing the window and quitting are different.

## Contacts, collections and network

### 12 · P1 · Fit the collection to its actual host

**Live + source.** Esc left Files open. `Contacts/ContactDetailView.swift:93–98` links to `SharedInChat/SharedInChatView.swift:91,185–216` inside `Mac/MacConversationPane.swift:72–75`. A collection pushed into a 282 pt inspector cannot reach its 660 pt category sidebar. The wide samples in the [gallery](UI-review.html?screen=shared-files&mode=pop-dark) show the standalone content, not this presentation.

Open a resizable collection sheet on the conversation window. Keep the underlying selection and use a top selector below 660 pt. Escape unwinds preview, detail, search and collection one step at a time. Restore focus to **Shared in chat**. Keep the existing photo arrows, local PDFKit preview, link copy and inline checked audio. Reuse 07 and 10 for export and **Show in chat**. Provide empty, missing-file and unsupported states with no inert commands.

### 13 · P1 · Replace camera-only QR flows and repair paste

**Source.** `Contacts/AddContactView.swift:30–37`, `Contacts/NewChatView.swift:142–150`, `Contacts/FindByNameView.swift:88` and `Views/OfflineDeliveryViews.swift:491–500` expose scanning. The Mac branch of `Contacts/QRScanner.swift:24–47` cannot scan. The relay paste handler at `Views/OfflineDeliveryViews.swift:551–557` only acts under UIKit.

Offer **Open QR Image…** in contact and relay flows through file selection. Preserve the decoded address review. Allow name search, address input and explicit **Paste address** through `Support/Clipboard.swift:19–39`. With no image reader available, omit the unavailable camera choice. Test empty, malformed and valid samples. Check the QR links in empty search results too. Use a Mac or neutral device glyph for the local step in `Contacts/DeliveryPathView.swift:490`. A route is independent of presence.

### 14 · P2 · Finish desktop contact and safety actions

Keep the personal note beneath the name in `Contacts/ContactDetailView.swift:291–302` and omit its age. Retain the native sidebar context actions in `Mac/MacChatsSidebar.swift:337–348`. Check the profile editor separately from chat attachments. `Profile/MyProfileView.swift:148–162` already uses sheets on Mac and `Profile/ProfilePhotoCropView.swift:177–225` provides fine adjustments. Keep crop and replacement keyboard operable.

`Safety/SafetySheets.swift:230–251,365–371` and `Safety/ReportFlowView.swift:65–90,521–551` retain a phone-style heading, upper Back and Cancel, and stacked footer. Use a single title and trailing action group. Close safely with Esc. Retain review of addresses, evidence, reason and the block choice. Preserve backend submission, retry and prior consent. Test with simulated submissions only.

### 15 · P1 · Make Connection and system recovery actionable

**Source.** `Mac/MacRouteView.swift:131–137` maps **Open chats** to clearing a navigation path. At the root of a Connection sheet this leaves the same sheet visible. Close the owning presentation. From Settings, activate the main conversation window. Route a selected peer through that same window action.

Replace **iOS Settings** in `Views/Servers/ServerDetailView.swift:118–119` and `MessengerCore/AppModel/ConnectionPhase.swift:172–173` on Mac. `Views/ConnectionView.swift:339–354`, `Views/VoiceNoteSettingsView.swift:125–131,193–199` and `AppLock/AppLockSettingsView.swift:151,268–274` have platform-specific settings handlers. Where recovery is supported, use **Open System Settings…** and a working destination. Otherwise give actionable instructions. Test denial and restricted access separately. Follow the Mac pattern already used in `Support/NotificationPreviewEnvironment.swift:188–200`.

### 16 · P2 · Give background work visible desktop feedback

Keep **Check for Messages** (⌘R), the sidebar refresh control and **Announce now** on the connection context menu. `Mac/MacHomeView.swift:320–321` starts a check. `Mac/MacChatsSidebar.swift:236–260` gives little feedback while it runs. Add the compact progress line below the filters, without moving the selected row. Use a count only when known. Show a short result or a retryable failure. Keep one working server connected when another pauses. Use **Activity Log** for diagnostics. Keep quick filtering, accessible severity, export privacy review and clear confirmation. No mobile pull gesture is required on Mac.

## Settings and identity

### 17 · P1 · Share the App Lock controller between scenes

**Source risk, not a reproduced crash.** `Mac/MacScenes.swift:19–31` creates separate main and Settings scenes. `Views/MessengerRootView.swift:109` and `AppLock/AppLockGuard.swift:211` supply the lock environment to the main scene. `Mac/MacSettingsWindow.swift:22–40` draws a cover, but there is no corresponding environment injection there. `AppLock/AppLockSettingsView.swift:13–17,44,62` uses an optional status reader and a required destination dependency. `Identity/IdentityImportViews.swift:493–495,599,628–638` also depends on the shared controller.

Supply the same controller to Settings and its child presentations. Keep existing system sheets covered as appropriate. Confirm consistent status, PIN checks, safe cancellation, and restoration from a locked state using a disposable identity. Check main-to-Settings focus changes separately from leaving the app, sleep and screen lock. The timer distinguishes inactive and background phases at `AppLock/AppLockGuard.swift:233–249` and `MessengerCore/AppLock/AppLockController.swift:212–221`. A foreground window change within MagHop should not interrupt setup.

### 18 · P1 · Complete biometric recovery and desktop copy

`AppLock/AppLockScreen.swift:76,194–196` displays and announces a hard-coded Face ID failure. Use **Touch ID is unavailable. Use your PIN.** when appropriate, or **Use your PIN.** without biometric hardware. `AppLock/AppLockSettingsView.swift:111,180,487` describes a phone app switcher. Describe the actual covered windows and unlock deadline. Keep notification previews independent.

The recovery action at `AppLock/AppLockScreen.swift:84–90` requests identity backup. The consumer at `Views/MessengerRootView.swift:442–446` belongs to the alternate home view. Handle it once on Mac by opening Settings → Identity → Back up identity after access is granted. Test with sample credentials only.

### 19 · P2 · Use Mac language for setup and backups

`Views/MessengerRootView.swift:91–100` can open identity setup before the centered wrapper in `Mac/MacHomeView.swift:389–398`. Apply the same centered, bounded first-run panel to each entry. Use compact footer actions, one Back action and one primary action. Retain the editable port, optional server name, local access explanation, file importers and encrypted export. Compare [setup](../MagHop-macOS.html?screen=setup) and [lock](../MagHop-macOS.html?screen=locked).

Replace the iCloud Backup and computer-backup wording in `Views/DeviceBackupViews.swift:12–23,199–214` and `Identity/IdentityBackupViews.swift:202` with the [Mac backups flow](README.md#mac-backups). Use **Include chats in Mac backups**. Preserve prior consent and distinguish local chat data from encrypted identity export. Check activation, exclusion confirmation, cancel and write failure.

### 20 · P2 · Keep desktop Settings navigation and complete Help

Keep the separate Settings window, eight sidebar rows, profile first and retained pane paths in `Mac/MacSettingsWindow.swift:44–114`. Use the existing Mac language in `Views/NotificationSettingsViews.swift:100–107,137–141`. Check all three preview levels and the denied state independently of App Lock. Use the palette and metrics in the [visual review](UI-review-2026-12-21.md#7-color-and-layout-review-across-appearances).

`Mac/MacRouteView.swift:79–89` defines Help, licenses and reporting screens. `Views/SettingsView.swift:104–109` links them from phone Settings. I found no equivalent connection in the Mac Settings list or custom commands. Verify the actual Help and About menus. Wire support and licenses there if absent. Replace touch-only reporting instructions before reusing the shared help text.

### 21 · P2 · Finish the keyboard and accessibility pass

Preserve Control-click, text selection, tab traversal, focus rings, labels for icon buttons and accessible alternatives to hover. Align the pending and unavailable verification states with the [signature specification](../README.md#incoming-signatures). Do not expose hidden bodies through previews. Use labels in addition to color. Verify large text, darker contrast, reduced transparency and reduced motion on the actual Mac. Review the four theme combinations and repeat with the main window inactive.

## Screen index

Use the [gallery](Boards.html) to select a theme and appearance. These groups cover the 51 current Mac screens. A board can illustrate multiple findings. The checks above also cover unboarded routes.

| Board IDs | Interaction checks |
| --- | --- |
| `chat`, `compact`, `empty`, `offline`, `unread` | 01–03, 09–10, 16, 21 |
| `search`, `reply`, `menu`, `info`, `delivery`, `invalid` | 03, 08–11, 21 |
| `attachment`, `file-menu`, `voice-menu`, `photo`, `record`, `audio`, `transcript` | 04–08, 11 |
| `contact`, `contact-public`, `new`, `add`, `safety`, `blocked`, `card` | 03, 07, 12–14 |
| `shared-files`, `shared-links`, `shared-photos`, `shared-voice` | 06–07, 09–12 |
| `connection`, `retry`, `relay`, `activity`, `diagnostics` | 02–03, 07, 13, 15–16 |
| `onboarding`, `setup`, `lan`, `import`, `restore` | 01–03, 15, 17–19 |
| `appLock`, `locked`, `privacy`, `identity`, `backup`, `deleteIdentity`, `chat-backups`, `chat-backup-confirm` | 01–02, 17–20 |
| `profile`, `appearance`, `voice`, `notifications` | 02, 06, 14–15, 20–21 |

## Sign-off checklist

| Run | Pass criteria |
| --- | --- |
| Window and menu | Open, close, minimize, reopen from Dock and notification. Test Settings as the only window. Exactly one surface handles each command. |
| Keyboard only | Tab through Chats, search, a bubble, inspector and composer. Verify Return, Shift-Return, marked text, Esc, Shift-F10, ⌘F, ⇧⌘F, ⌘I, ⇧⌘A and ⌘R. |
| Media | Drop and paste sample files. Cancel a picker. Preview, save, share, cancel and retry with image, text, PDF, audio and a non-previewable file. Keep the next draft intact. |
| Network | Use a mock server, LAN denial, relay failure, pause and recovery. Confirm log preview, anonymized export and no inactive buttons. |
| Identity and lock | On a disposable profile only, verify setup, import, restore, backup, cancellation, biometric fallback, windows after sleep and independent notification previews. |
| Accessibility | Repeat the critical path with VoiceOver and keyboard. Check attachment actions, receipt details, focus restoration, scaling and active selection on both themes and schemes. |

**Verification limits.** The source review is complete for the stated snapshot. The Mac branch built on the remote Mac. Its 13 MessengerUI tests passed, covering license content, save-panel names and iPad layout. These tests do not exercise all Mac controls. The 22 browser checks cover the design prototypes, including direct attachment selection and cancellation in all four appearances. Native recording, actual sharing, account changes, sleep, system permission changes and full VoiceOver operation still require a test account and a windowed Mac run. No messages, reports or live exports were sent.
