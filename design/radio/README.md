# Add a radio over Wi-Fi · MH-012

Design proposal for an update after 1.0.0. Verify supported transport modes, radio settings and readiness on the test RNode before implementation. These local screens simulate the radio and server independently. The reference sends no traffic and asks for no device access.

[Start on iPhone](index.html?device=iphone) · [iPad](index.html?device=ipad) · [Mac](index.html?device=mac) · [iPhone Duo](index.html?device=duo) · [Original combined view](../README.md#tcp-servers-and-a-bluetooth-radio)

## Connection

- [Add radio](index.html?screen=connection) opens [two methods](index.html?screen=choose) for a supported external RNode. Bluetooth LE uses discovery and system pairing. Wi-Fi uses the radio or bridge address. Both carry messages over LoRa. Hide a method when the build or platform lacks support for it. Never infer support from Wi-Fi alone.
- iPhone, iPad and Duo keep the radio directly beneath **TCP servers**. Mac keeps servers inline, with the separate radio group below. Keep server reordering, retry backoff, manual disconnect and relay selection independent. Leave existing peer, log and inbox actions in place. The proposal isolates the radio flow and a sample server.
- [Wi-Fi details](index.html?screen=wifi) starts with a blank **Host or IP address** and editable **Port**. Retain the earlier bridge example of 7633 when omitted. This is a value to verify with the bridge, separate from the server port of 4242. **Use example** in the reference fills 192.168.1.50 and 7633. Accept a local name, IPv4, IPv6 or pasted endpoint. Split an optional tcp:// prefix and host:port into the two fields. A combined IPv6 address and port uses brackets. Validate the host and a port from 1 to 65535 before connecting. Keep invalid text editable.
- **Connect** attempts this endpoint only. Use platform permission handling if needed, without a separate MagHop permission screen. A trusted local network, hotspot or reachable private connection may be used. The prototype simulates an [unreachable radio](index.html?screen=error) with a host ending in .invalid. Preserve fields and let **Try again** repeat the radio action. Do not retry a denied permission in a loop. Provide **Open Settings** only for a known denial.
- Wait for a usable radio interface before displaying [Wi-Fi · SF9](index.html?screen=connected) or [Bluetooth LE · SF9](index.html?screen=bluetooth). Use the actual profile value. Tap the radio row to inspect the endpoint or change method. Reuse [Radio settings](../MagHop-iOS.html?screen=settings#library) for all parameters. The prototype demonstrates changing the profile. Keep the saved radio until a replacement succeeds. Make a single route per RNode so a method change cannot double-count it.
- A Wi-Fi bridge can use TCP locally. Keep it out of the **TCP servers** total and never treat it as a faster server route. Preserve the combined status, peer deduplication and separate reconnect controls from [Connection](../README.md#tcp-servers-and-a-bluetooth-radio).
- Pass the active RNode’s confirmed bandwidth, spreading factor and coding rate to the [radio attachment preview](../radio-send/README.md#before-transmission). With no saved TCP server, [Send by radio?](../radio-send/index.html?screen=radio-only) offers only **Send by radio** and **Cancel**.

## Access and layout

Use a button per route. VoiceOver reads the radio name, method, spreading factor, connection state and available action. Announce status transitions once. Return focus to the radio row on success. Identify an error beside the form and focus the affected field. Wrap labels and stack values with large text. Keep both fields and the action scrollable above the keyboard. In a narrow window, push one page at a time. iPad uses an inset sheet, Mac a compact window. Keep the folded Duo system rail clear. For other Duo positions use the [Connection fold rules](../duo/README.md#tcp-servers-and-a-bluetooth-radio), preserving the draft and connection attempt across the fold.

## Boards

Open any scene in the [interactive reference](index.html). Change device, theme or appearance and select **View PNG**. Each folder contains six examples per device, with the device name followed by connection, choose, wifi, connected, error or bluetooth.

| Device | Pop Light | Pop Dark | Glass Light | Glass Dark |
| --- | --- | --- | --- | --- |
| iPhone | [Connection](boards/pop-light/iphone-connected.png) | [Connection](boards/pop-dark/iphone-connected.png) | [Connection](boards/glass-light/iphone-connected.png) | [Connection](boards/glass-dark/iphone-connected.png) |
| iPad | [Connection](boards/pop-light/ipad-connected.png) | [Connection](boards/pop-dark/ipad-connected.png) | [Connection](boards/glass-light/ipad-connected.png) | [Connection](boards/glass-dark/ipad-connected.png) |
| Mac | [Connection](boards/pop-light/mac-connected.png) | [Connection](boards/pop-dark/mac-connected.png) | [Connection](boards/glass-light/mac-connected.png) | [Connection](boards/glass-dark/mac-connected.png) |
| iPhone Duo | [Connection](boards/pop-light/duo-connected.png) | [Connection](boards/pop-dark/duo-connected.png) | [Connection](boards/glass-light/duo-connected.png) | [Connection](boards/glass-dark/duo-connected.png) |
