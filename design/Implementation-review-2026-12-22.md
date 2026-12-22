# Implementation review · 22 December 2026

This handoff covers iPhone, iPad and Mac through `c89c698`. Use these decisions where a board drawn before the implementation differs. The iPhone Duo proposal is a separate review.

## Switches and selections

Apply the same two color roles to [Privacy](MagHop-macOS.html?screen=privacy&scheme=dark) and [Offline delivery](MagHop-macOS.html?screen=relay&scheme=dark). A white switch thumb needs a deeper fill than small text on a dark panel.

| Theme | Appearance | Enabled switch track · `switchOn` | Selection tick, link and informational text · `accent` |
| --- | --- | --- | --- |
| Pop | Light | `#0A32E5` | `#0A32E5` |
| Glass | Light | `#075AE9` | `#075AE9` |
| Pop | Dark | `#2777E9` | `#A8BAFF` |
| Glass | Dark | `#2777E9` | `#80AEFF` |

Resolve the tint on the shared switch, including the small control inside [Mac Settings](../Sources/MessengerUI/Mac/MacSettingsWindow.swift). Keep the selected row legible in the regular foreground with an accent checkmark. Preserve the position of the thumb, the selected trait and the switch value for VoiceOver. Keep native permission prompts and system accessibility overrides intact. Leave message bubbles, list selection, connection state and primary buttons unchanged.

## Mac voice notes

In [Voice transcript](MagHop-macOS.html?screen=transcript), use the order player → transcript → time and receipt. Allow **22 pt minimum** for the last line, 6 pt after the transcript and 8 pt of bottom inset. Align the time and receipt to the trailing edge. Omit an empty leading action when the text is visible. When an action is available, leave 8 pt between it and the receipt. Let the footer grow or stack when it wraps.

Apply the same Mac minimum to the footer container, leading action and timing button. A nested 44 pt minimum keeps the empty band even after the container shrinks. Keep 44 pt on iPhone and iPad. Leave the play, seek and speed controls unchanged.

## Retry copy

Both proposed strings are approved. Report the reason first and add one sentence from the scheduler. Keep the line secondary during the original 24-hour window. A pending attempt keeps its deadline across a relaunch.

| Condition | Example under the message |
| --- | --- |
| Direct only, recipient unreachable, next attempt scheduled | **Maya couldn’t be reached directly. Next attempt at 10:14.** |
| Transfer interrupted, server disconnected | **Transfer interrupted. Waiting for a connection to the server.** |
| Relay attempt failed, another attempt in progress | **No relay answered. Trying again now…** |
| No specific schedule or connection wait | **Home Relay isn’t responding. Retrying while the app is open.** |

Use **The recipient couldn’t be reached directly.** if there is no usable name. Reserve **No relay answered.** for an actual relay attempt. Do not infer the contact’s presence from a failed path lookup.

In [Message info](MagHop-iOS.html?screen=mvp-retryInfo#library), place **Next attempt** immediately under **Last attempt** only while scheduled. Use local time and include the day across midnight. Remove the row when the attempt starts, the schedule clears or the cycle ends. **Trying until** remains the delivery deadline. **Next check** belongs to the inbox.

## Mac inbox checks

Keep the [single connection line](macos/README.md#chats-sync-on-mac) and the position of the first conversation stable.

- On failure, tint refresh amber and expose a failure label to VoiceOver. A click opens the reason and **Try again**. Never open the popover automatically or move focus away from a draft. **⌘R** requests a check directly, even after a failure.
- After a manual check, overlay **Up to date** or **7 new messages in 2 chats** at the bottom of the list for 2.6 seconds. Use the actual counts and announce the result once.
- With no conversations, omit filters, refresh and its popover. Keep **⌘R** available when a check is possible. The connection status still opens **Connection**.

## Setup and connection

- Show **Connection** during the first connection attempt. On success iPhone stays there and iPad and Mac advance to **Chats**. On failure keep recovery actions on **Connection**. Skip **Choose a server** when a saved server remains after identity deletion.
- On Mac, center first-run content in the regular main window without an extra card. On iPad, center the panel only for **Choose a server** and **Connect to a server**. Keep the existing name, restore and import layouts. Allow 132 pt for the iPad port field including Clear and 91 pt on Mac.
- Keep **Add server** in **Connection**. Omit the extra **Manage servers** entry. Reorder directly in **Connection** on Mac. Escape cancels the drag on all three platforms without opening the row or saving a change.
- With Reduce Motion, move the outlined row between slots without continuous tracking. Skip the hint and preserve its eligibility. Mark it as seen only after the animation plays.

## Offline delivery

- **Off** clears the manual destination and stops previous-relay checks. Returning to **Manual** requires a new selection. If a complete handoff already occurred, wait for that relay’s answer. Resume other pending sends directly and remove stale relay warnings.
- Keep existing navigation on iPad and Mac. The earlier footer buttons illustrate destinations only. In **Details**, show **Last successful check** and **Last deposit** for the selected relay. Keep the informational note in the theme accent.

## Mac component inventory

Use the [interactive specimens](macos/Boards.html#system) and [native component index](macos/README.md#native-settings-components) for `ScreenActions`, `SettingsContactScreen`, `SettingsPaneScroll`, `SettingsPaneError`, `MacServerFields`, `MacRemoveServerSheet`, `MacSettingsSwitches` and `.dangerLink`. All eight are approved. Reuse the linked SwiftUI components.

The delivery path stays independent of the device’s offline inbox. Keep the tighter photo corners on iPhone and Mac, rounded photos on iPad and no caption strip for a photo alone.
