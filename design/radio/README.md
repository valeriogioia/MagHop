# Radio connection · MH-012 and MH-033

The [radio problems](#radio-problems) design is for the update after 1.1.0. Verify transport support, settings and readiness on the test RNode. These local screens simulate the radio and server independently. The reference sends no traffic and asks for no device access.

[Start on iPhone](index.html?device=iphone) · [iPad](index.html?device=ipad) · [Mac](index.html?device=mac) · [iPhone Duo](index.html?device=duo) · [Original combined view](../README.md#tcp-servers-and-a-bluetooth-radio)

## Connection

- [Add radio](index.html?screen=connection) opens [two methods](index.html?screen=choose) for a supported external RNode. Bluetooth LE uses discovery and system pairing. Wi-Fi uses the radio or bridge address. Both carry messages over LoRa. Hide a method when the build or platform lacks support for it. Never infer support from Wi-Fi alone.
- iPhone, iPad and Duo keep the radio directly beneath **TCP servers**. Mac keeps servers inline, with the separate radio group below. Keep server reordering, retry backoff, manual disconnect and relay selection independent. Leave existing peer, log and inbox actions in place. The proposal isolates the radio flow and a sample server.
- With radio support, [first setup](#first-setup-with-a-radio) can save a radio alone. A radio can also be the only working route when all saved servers are disconnected. These states differ. [Server management](#managing-the-last-connection) uses the number of saved servers, independent of reachability.
- A Wi-Fi bridge can use TCP locally. Keep it out of the **TCP servers** total and never treat it as a faster server route. Preserve the combined status, peer deduplication and separate reconnect controls from [Connection](../README.md#tcp-servers-and-a-bluetooth-radio).
- Pass the active RNode’s confirmed bandwidth, spreading factor and coding rate to the [radio attachment preview](../radio-send/README.md#before-transmission). Check [whether the file can travel by radio](../radio-send/README.md#file-too-large-for-radio) before asking **Send by radio?**
- Use `antenna.radiowaves.left.and.right` for [Add radio](index.html?screen=connection) and a [Bluetooth LE radio](index.html?screen=bluetooth). Keep the Wi-Fi glyph for a [Wi-Fi radio](index.html?screen=connected). Always name the method in the row. When a Wi-Fi radio has no name, show the saved host or IP address as its title and keep the port in the details. Preserve long addresses and let them wrap.

## First setup with a radio

MH-033 applies to the first radio release after 1.1.0. It supersedes the earlier requirement to keep a TCP server. After deleting an identity, restoring a backup or importing an identity, finish the identity and name steps as usual. Skip the connection choice whenever either a saved server or a saved radio remains. This includes an unavailable radio and a radio in listen-only mode. Resume at the actual connection result. Never infer successful connectivity from saved settings.

**iPhone.** In [guided setup](../onboarding/README.md), choose [Connect to MagHop](../onboarding/index.html?step=3) → [Other ways to connect](../onboarding/index.html?sheet=connection) → **LoRa radio** to open [Bluetooth LE or Wi-Fi](index.html?device=iphone&screen=first-method). [Hide radio when unavailable](../onboarding/index.html?sheet=connection&radio=0). The iPhone `first-choice` and `first-radio` boards and their standalone Back navigation are historical. The radio flow from `first-method` onward still applies.

**iPad, Mac and iPhone Duo.** Keep `first-choice`, `first-radio` and the table below on [iPad](index.html?device=ipad&screen=first-choice), [Mac](index.html?device=mac&screen=first-choice) and [Duo](index.html?device=duo&screen=first-choice). Use the two-option [Choose a server](index.html?device=duo&screen=first-choice&radio=0) when radio is unavailable. **Choose a connection** keeps **If you’re not sure, use Prometheus One.** Select Prometheus One by default. Moving the selection, including with arrow keys, saves nothing and starts no network activity. Preserve the selection and entered values on Back.

| Selection | Subtitle | Action |
| --- | --- | --- |
| Prometheus One | 1.maghop.app:4242 | **Connect** uses this server. |
| Custom server | Use your own address and port. | **Continue** opens the server form. |
| [LoRa radio](index.html?device=ipad&screen=first-radio) | Use an RNode over Bluetooth or Wi-Fi. | **Continue** opens [Add radio](index.html?device=ipad&screen=first-method). |

**All four platforms.** Only the LoRa selection adds **Large files may not send. Offline delivery needs a relay your radio can reach.** A radio choice never saves, contacts or silently adds a TCP server. A Wi-Fi bridge still counts as a radio. Follow [the radio attachment rules](../radio-send/README.md) with no **Wait for server** action when the saved server list is empty.

- [Bluetooth LE or Wi-Fi](index.html?screen=first-method) → **Radio settings** → **Review your radio** → **Connect** → **Connection**. Use the existing discovery, permissions, field guidance and review from [Add radio](#adding-and-removing-a-radio). Back keeps the method, host, port and modem draft. Keep a single setup panel on wide iPad, 528 pt, and center the 482 pt content in the Mac window without another sheet. Keep the Duo rail clear. Use the same order in compact layouts.
- Keep the chosen radio and editable draft on a failed **Connect**. Distinguish the saved target from settings confirmed by the hardware. Retain the identity and any eligible retry when leaving setup. Do not send on an unconfirmed interface. Keep removal available after leaving setup. When the radio is unreachable, offer the recovery action for its cause. Editing modem settings cannot restore access. Wait for a successful connection before presenting it as ready.
- [Connected](index.html?screen=first-connected) ends on **Connection** with the usable route and **Open chats**. Do not skip straight to Chats. If a previously selected radio is unavailable and a server connects, show both states independently.
- [First attempt failed](index.html?screen=first-failed) shows **Couldn’t connect to the radio. Check that it’s on and within range.** Follow it with **Try again**, **Choose a server**, then quiet **Open chats** in reading and focus order. For a known cause, replace the first action and copy with the [specific recovery](#radio-problems). Without a direct action, start with **Choose a server**. Use **Reconnect** only after a previously established link fails. [Bluetooth off](index.html?screen=first-failed&problem=bt-off) resumes once Bluetooth returns. [Access denied](index.html?screen=first-failed&problem=bt-denied) offers **Open Settings**.
- [Listen only](index.html?screen=first-listen) permits finishing setup. With no other usable route explain **You can receive messages, but you can’t send on this frequency.** Order the actions **Edit radio settings**, **Choose a server**, **Open chats**. Keep removal in normal management. Do not enable transmission until a valid configuration is confirmed or another send route connects.
- **Open chats** completes setup once. Show **Connected**, **Listen only** or **Disconnected** according to actual readiness. Select that status to reopen normal Connection. Keep the affected radio’s feedback and action, omit the setup exits, and allow Back to return to Chats. In this focused reference the empty Chats screen demonstrates that round trip.
- In the gallery, **Show radio** simulates discovery. On the first review use **Simulate failure**, or enter 868.650 MHz before review for the listen-only sample. Links from the native-style galleries use `screen=first-method&origin=setup` to return to their saved draft with Back. Duo uses `screen=first-choice&origin=duo-name` for Back to its name step. A standalone [first method](index.html?screen=first-method) returns to the LoRa selection. From there, Back opens the corresponding name screen in the same theme and appearance. On iPhone and Duo the primary action stays at the bottom when the note appears. On iPad and Mac place Back beside the primary action.

## Managing the last connection

- [Radio only](index.html?screen=no-servers) shows **TCP servers** with **None saved**. Open the [empty list](index.html?screen=empty-servers) for **No servers saved**, **Add a TCP server to connect over the internet or a local network.** and **Add server**. Enter the address, port and optional name, then **Add server**. Leave an existing radio intact.
- [One server without a saved radio](index.html?screen=only-server) keeps the removal guard. Show **This is your only server. You can disconnect it, but you can’t remove it.** A saved radio lifts the guard even if disconnected or limited to reception.
- [Remove last server?](index.html?screen=remove-last) names the actual server or host. Start with **Without Prometheus One, MagHop will rely on your radio.** Follow it with the applicable consequence below. **Cancel** retains the route. **Remove** forgets this server and stops its pending retries. The gallery control cycles through the three radio states.

| Saved radio | Consequence |
| --- | --- |
| Ready | If it disconnects, you’ll be offline. |
| Unavailable | Your radio is disconnected. You’ll be offline until it reconnects or you add a server. |
| Receive only | Your radio is set to listen only. You won’t be able to send messages. |

- [Remove radio?](index.html?screen=remove-only-radio) with no server left uses **MagHop will have no connection until you add a radio or a server. Your chats and contacts stay on this device.** Use **Cancel** and destructive **Remove**. Keep focus on Cancel and allow Escape. Remove only the local radio configuration, preserving system pairing.
- [No saved routes](index.html?screen=no-routes) shows **Disconnected**, **Add radio** and **Add server**. Do not restart onboarding or add Prometheus One. Back leads to Chats. Do not offer a connection-dependent action as ready while offline.

## Adding and removing a radio

- **Bluetooth LE** starts [Searching for radios…](index.html?screen=search). Show an activity indicator with a persistent label. With Reduce Motion, leave the label and a static indicator. In the example, choose **Show radio** to simulate a [nearby result](index.html?screen=scan). Select the RNode to continue.
- If [Bluetooth is off during discovery](index.html?screen=bt-first-off), show **Bluetooth is off. Turn it on to find nearby radios.** Resume discovery once Bluetooth is on while this screen is open. Use **Bluetooth on** to simulate it. Reserve the reconnect instruction for a previously connected device.
- [Wi-Fi details](index.html?screen=wifi) starts with a blank **Host or IP address** and editable **Port**. Retain the earlier bridge example of 7633 when omitted. This is a value to verify with the bridge, separate from the server port of 4242. **Use example** in the reference fills 192.168.1.50 and 7633. Accept a local name, IPv4, IPv6 or pasted endpoint. Split an optional tcp:// prefix and host:port into the two fields. A combined IPv6 address and port uses brackets. Validate the host and a port from 1 to 65535 before connecting. Keep invalid text editable.
- **Continue** validates the Wi-Fi fields and opens [Radio settings](index.html?screen=setup). Both methods show **Frequency**, **Bandwidth**, **Spreading factor**, **Coding rate** and **TX power**. Offer the supported values directly. A named LoRa profile is optional for a future release. Retain the [earlier preset study](../MagHop-iOS.html?screen=settings#library) as a reference only.
- **Continue** opens [Review your radio](index.html?screen=review). Check the radio, method, Wi-Fi endpoint when applicable and the chosen values. For a receive-only channel, show the listen-only explanation and omit transmit power here. **Back** preserves all entries. **Connect** starts the attempt. Save the choice and replace a previous method only when the radio confirms success. Keep one route per RNode.
- Request local network access through the system only when needed. For a confirmed [Wi-Fi denial](index.html?screen=wifi-denied), show **Allow MagHop to use the local network to connect to this radio.** under the affected endpoint. Offer **Open Settings**, keep all fields and check once on return. **Allow access** simulates success. Avoid retry loops. A host ending in .invalid simulates an [unreachable radio](index.html?screen=error). **Try again** repeats that attempt. Editing the endpoint restores **Continue** and a fresh review.
- Wait for a usable radio interface before displaying [Wi-Fi · SF9](index.html?screen=connected) or [Bluetooth LE · SF9](index.html?screen=bluetooth). Use the confirmed spreading factor. Select the radio row to inspect the endpoint, edit the settings with **Apply** or change method.
- With a saved TCP server, **Remove radio…** opens [Remove radio?](index.html?screen=remove), matching the server alert. Use the actual name or saved address in **MagHop will stop using RNode Alba. Your chats and contacts stay on this device.** Put focus on **Cancel**. Cancel or Escape returns to the intact draft. **Remove** is destructive. Stop this radio’s local connection and retries and remove only its saved configuration from MagHop on this device. Leave Bluetooth pairing, the hardware, chats, contacts and TCP servers intact. Return focus to **Add radio**.

## Radio problems

In **Connection**, keep **Disconnected** on the affected radio. Place one short explanation immediately under its row, followed by at most one action. On iPad and Mac the action sits beside the explanation when space permits. While setting up a new radio, put the same feedback under the selected device or endpoint. Leave any previously working route intact until a replacement succeeds.

Keep the header **Connected** whenever another route works. Preserve TCP servers, peers and their controls. With no usable route, the header follows the normal connection state. Omit the spreading factor on an unavailable radio. Clear the explanation only when the condition clears, the reason changes or the radio is removed.

| Condition | Text under the radio | Action |
| --- | --- | --- |
| [Bluetooth off](index.html?screen=bt-off) | Bluetooth is off. Turn it on to reconnect. | None. Resume when the system reports that Bluetooth is on. |
| [Access denied](index.html?screen=bt-denied) | Allow MagHop to use Bluetooth to connect to this radio. | **Open Settings** for a confirmed denial. Recheck access on return. |
| [Pairing failed](index.html?screen=pairing) | Couldn’t pair with the radio. Check the code and try again. | **Try again** starts system pairing for this device. |
| [Pairing forgotten](index.html?screen=forgotten) | The radio forgot this device. In Settings → Bluetooth, forget this radio. Then add it again in MagHop. | **Add radio** opens setup after the user removes the old pairing. On [Mac](index.html?device=mac&screen=forgotten) use **System Settings → Bluetooth**. |
| [Incompatible device](index.html?screen=not-rnode) | This device isn’t an RNode. Choose a different radio. | **Choose radio** opens the radio picker. |
| [Old firmware](index.html?screen=firmware) | MagHop needs newer radio firmware. Update the radio, then reconnect. | **Reconnect** checks again after an external update. |
| [Settings rejected](index.html?screen=rejected) | The radio rejected these settings. Review them and try again. | **Review settings** opens the editable draft. **Apply** requests confirmation again. |
| [No confirmation](index.html?screen=unconfirmed) | The radio didn’t confirm the settings. | **Try again** repeats the settings check. Keep the last confirmed values. |
| [Hardware error](index.html?screen=hardware) | The radio reported a hardware error. Restart it before reconnecting. | **Reconnect** checks the radio after the restart. Keep the error if it persists. |
| [Stopped responding](index.html?screen=unresponsive) | The radio stopped responding. Check that it’s on and within range. | **Reconnect** retries this radio alone. |

- Only use the incompatible-device text for a definite `.notARadio` response. For `.notDetected` during discovery show **MagHop couldn’t detect an RNode.** with **Try again**. A previously working radio may be off, restarting or out of range. Avoid guessing the cause.
- Reserve **Open Settings** for a confirmed permission denial with a supported destination. If unavailable, give the steps in text. Removing a pairing always requires the user to open Bluetooth settings manually. **Add radio** cannot remove the system pairing or jump to its removal screen.
- When `.settingsNotConfirmed`, `.silent`, `.restarted` or `.bluetoothOff` has a scheduled `retryAt`, keep a single attempt. A manual retry advances that attempt and disables the button while it runs. Wait for Bluetooth to be on and access granted. Respect manual disconnection. Never retry a rejected configuration automatically.
- Keep any unconfirmed settings as a draft. Use the [power adjustment](#confirmed-transmit-power) only after an explicit success. If an earlier configuration still works, keep that connection active and put the reason by **Apply** in Radio settings.
- In the gallery, **Bluetooth on** and **Allow access** simulate external changes. **Open Settings** shows a preview only. Retry examples assume that the external cause has been resolved.

## Frequency and power

In **Radio settings**, put the response under the field that triggered it. Use local number validation and the engine’s responses for that radio. Recheck a channel when the frequency or bandwidth changes. Keep **Apply** enabled for a valid change. Do not add a confirmation dialog. While editing, the radio summary shows the last confirmed settings. Announce a change in guidance once through VoiceOver and keep focus on the field. Wrap the text at large sizes.

| Engine result | Location and text | Effect |
| --- | --- | --- |
| [Invalid or missing number](index.html?screen=invalid-frequency) | **Enter a frequency in MHz, for example 867.200.** | Keep the current configuration. |
| [Unsupported frequency](index.html?screen=unsupported-frequency) | **This radio doesn’t support that frequency. Choose another.** | Keep the current configuration. |
| [Restricted frequency](index.html?screen=listen-only) or [channel crosses the band edge](index.html?screen=band-edge) | Under **Frequency**, show **Listen only. MagHop won’t transmit on this frequency.** Disable and dim **TX power**, preserving its value. | Keep reception active. Show **Listen only** in the radio summary and on that radio in Connection. Leave the explanation visible in settings. |
| [Possible excess power](index.html?screen=power-warning) | Under **TX power**, show **This power may exceed the limit for this frequency in Europe. Check local rules and your antenna gain.** Keep the field editable. | Apply once. Recheck the confirmed value, including any [power adjustment](#confirmed-transmit-power), and retain the advice while it applies. |

- Keep an invalid field editable with its original text, decimal separator and insertion point. Use a red outline, an information icon and linked guidance beneath the field. Disable **Apply** or **Continue** until corrected. Suppress channel and power advice while the value is invalid. Parse the user’s decimal separator and pasted dots. Use the radio’s capabilities to distinguish an unsupported value from a supported channel limited to reception.
- If listen-only and power advice would both apply, show only **Listen only**. Changing to another frequency immediately re-enables **TX power** and rechecks the draft. Changing a draft never unlocks the active radio. Wait for successful confirmation before changing its capabilities.
- Block every transmission on a listen-only radio, including queued messages, retries, automatic acknowledgments, announcements and forwarding. Do not show a countdown, a send estimate or an automatic restart. Keep other routes independent. With TCP connected, the header stays **Connected** and **Announce now** can use TCP. With only this radio, use **Listen only** in the header and disable **Announce now**.
- The gallery simulates a restricted frequency at 868.650 MHz and a channel crossing a band edge at 869.900 MHz with a bandwidth of 250 kHz. Choose **Band edge** to compare them. In that example, changing the bandwidth to 125 kHz clears the restriction. Use 867.200 MHz at 20 dBm for the advisory. These examples illustrate the UI only. Use engine signals for the actual radio configuration. MagHop cannot infer the applicable rules or antenna gain from the controls. Absence of a warning never certifies compliance.
- To compare, open [Power warning](index.html?screen=power-warning), switch to 868.650 MHz, then back to 867.200 MHz. The stored 20 dBm choice and its warning return. Select 14 dBm to see the other simulated response. In [Listen only](index.html?screen=listen-only), choose **Apply**, then **Back** to inspect Connection.

## Confirmed transmit power

Open [Radio settings after Apply](index.html?screen=power) or choose a connected radio. The example offers 0–22 dBm, requests 20 dBm and receives a successful confirmation of 17 dBm. All values are illustrative. Use the connected radio’s supported settings and applicable operating limits in the app.

- Use the confirmed value in **TX power**, the radio summary and saved settings. Use these values after any manual change and for future presets that set power. While editing, keep the last confirmed value in the summary.
- If the radio accepts less power than requested, show **The radio reduced transmit power from 20 to 17 dBm.** immediately below the field. Substitute the two actual values. Keep the normal connected state. Skip dialogs, error styling and a second Apply.
- Announce the adjustment once through VoiceOver. Associate the note with the field, let it wrap and keep the note visible until the next edit or exit. Reopening shows the confirmed value alone. A matching confirmation needs no note.
- Require the radio driver to report a successful adjustment. A missing reply, rejection or unexplained mismatch follows the existing failure flow. Do not silently treat an arbitrary mismatch as a successful connection.

In the interactive example, try 14 dBm and choose **Apply** for a matching confirmation. Then try 20 dBm for the adjusted one. **Back** and reopening the RNode preserve the confirmed value.

## Radio send limit

Open [Connection at the limit](index.html?screen=limit) or [without a reliable time](index.html?screen=limit&resume=unknown). Use **View message** to compare the [waiting message](../radio-send/index.html?screen=limit). **Hide time** and **Show time** in the reference simulate the two cases.

- Keep **Connected** in the header and on the RNode row. Only transmission through that radio is paused. Receiving, TCP servers and other usable routes stay available. Keep the clock and a single neutral note directly under that radio, regardless of how many messages are waiting.
- When the engine reports only that the limit has been reached, show **Radio send limit reached. Sending resumes automatically.** This is the default with a Boolean signal alone. Never infer a reset on the hour or derive a time from the attachment estimate.
- With a reliable next transmission opportunity, show **Radio send limit reached. Sending resumes automatically at 10:15.** Use the same local time as the message and include the day if it changes. The time describes radio availability. Individual messages may wait longer in the queue.
- Sending resumes automatically while the app is open. Recheck availability when the app returns to the foreground. Drop an outdated time immediately. Remove the note as soon as the limit clears. Do not require a retry, reconnection or settings change. Announce the transition once with VoiceOver, allow the text to wrap, and leave the user’s focus and reading position intact.

## Access and layout

Use a button per route. VoiceOver reads the radio name, method, spreading factor, connection state and available action. Announce status transitions once. Return focus to the radio row on success. Identify an error beside the form and focus the affected field. Wrap labels and stack values with large text. Keep both fields and the action scrollable above the keyboard. In a narrow window, push one page at a time. iPad uses an inset sheet, Mac a compact window. Keep the folded Duo system rail clear. For other Duo positions use the [Connection fold rules](../duo/README.md#tcp-servers-and-a-bluetooth-radio), preserving the draft and connection attempt across the fold.

## Boards

Open any scene in the [interactive reference](index.html). Change device, theme or appearance and select **View PNG**. Each folder contains 42 examples per device, including twelve [first setup](#first-setup-with-a-radio) and [route management](#managing-the-last-connection) screens. The device name precedes the scene key, including [setup and removal](#adding-and-removing-a-radio), ten [radio problems](#radio-problems) and five [frequency and power checks](#frequency-and-power). For example, [iPhone · Listen only](boards/pop-light/iphone-listen-only.png), [iPad · Power warning](boards/glass-dark/ipad-power-warning.png), [iPhone · Pairing failed](boards/pop-light/iphone-pairing.png) and [Mac · Pairing forgotten](boards/glass-dark/mac-forgotten.png).

| Device | Pop Light | Pop Dark | Glass Light | Glass Dark |
| --- | --- | --- | --- | --- |
| iPhone | [Connection](boards/pop-light/iphone-connected.png) | [Connection](boards/pop-dark/iphone-connected.png) | [Connection](boards/glass-light/iphone-connected.png) | [Connection](boards/glass-dark/iphone-connected.png) |
| iPad | [Connection](boards/pop-light/ipad-connected.png) | [Connection](boards/pop-dark/ipad-connected.png) | [Connection](boards/glass-light/ipad-connected.png) | [Connection](boards/glass-dark/ipad-connected.png) |
| Mac | [Connection](boards/pop-light/mac-connected.png) | [Connection](boards/pop-dark/mac-connected.png) | [Connection](boards/glass-light/mac-connected.png) | [Connection](boards/glass-dark/mac-connected.png) |
| iPhone Duo | [Connection](boards/pop-light/duo-connected.png) | [Connection](boards/pop-dark/duo-connected.png) | [Connection](boards/glass-light/duo-connected.png) | [Connection](boards/glass-dark/duo-connected.png) |
| [iPhone · TX power](index.html?device=iphone&screen=power) | [Power](boards/pop-light/iphone-power.png) | [Power](boards/pop-dark/iphone-power.png) | [Power](boards/glass-light/iphone-power.png) | [Power](boards/glass-dark/iphone-power.png) |
| [iPad · TX power](index.html?device=ipad&screen=power) | [Power](boards/pop-light/ipad-power.png) | [Power](boards/pop-dark/ipad-power.png) | [Power](boards/glass-light/ipad-power.png) | [Power](boards/glass-dark/ipad-power.png) |
| [Mac · TX power](index.html?device=mac&screen=power) | [Power](boards/pop-light/mac-power.png) | [Power](boards/pop-dark/mac-power.png) | [Power](boards/glass-light/mac-power.png) | [Power](boards/glass-dark/mac-power.png) |
| [iPhone Duo · TX power](index.html?device=duo&screen=power) | [Power](boards/pop-light/duo-power.png) | [Power](boards/pop-dark/duo-power.png) | [Power](boards/glass-light/duo-power.png) | [Power](boards/glass-dark/duo-power.png) |
| [iPhone · Radio send limit](index.html?device=iphone&screen=limit) | [Limit](boards/pop-light/iphone-limit.png) | [Limit](boards/pop-dark/iphone-limit.png) | [Limit](boards/glass-light/iphone-limit.png) | [Limit](boards/glass-dark/iphone-limit.png) |
| [iPad · Radio send limit](index.html?device=ipad&screen=limit) | [Limit](boards/pop-light/ipad-limit.png) | [Limit](boards/pop-dark/ipad-limit.png) | [Limit](boards/glass-light/ipad-limit.png) | [Limit](boards/glass-dark/ipad-limit.png) |
| [Mac · Radio send limit](index.html?device=mac&screen=limit) | [Limit](boards/pop-light/mac-limit.png) | [Limit](boards/pop-dark/mac-limit.png) | [Limit](boards/glass-light/mac-limit.png) | [Limit](boards/glass-dark/mac-limit.png) |
| [iPhone Duo · Radio send limit](index.html?device=duo&screen=limit) | [Limit](boards/pop-light/duo-limit.png) | [Limit](boards/pop-dark/duo-limit.png) | [Limit](boards/glass-light/duo-limit.png) | [Limit](boards/glass-dark/duo-limit.png) |
