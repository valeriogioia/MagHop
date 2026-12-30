# Sending attachments over radio · MH-012

Design proposal for an update after 1.0.0. [Try the decision](index.html) on iPhone, iPad, Mac or iPhone Duo. Choose a file, photo or video in the gallery controls. The examples simulate route changes and use local assets. No transmission, server lookup or radio is involved.

## Before transmission

- When the only viable path for a photo, video or file uses the radio, interrupt once for that outgoing message. Check the actual route, including its first hop. A Bluetooth or [Wi-Fi connection to an RNode](../radio/README.md) is a radio route. The system Wi-Fi icon and the presence of a TCP connection cannot establish a faster route. When the path is unknown, queue under the usual rules and check again before putting attachment bytes on air.
- Keep ordinary text, direct server traffic and existing hard size limits unchanged. Check the 25 MB app limit, privacy protections, the actual relay limit and direct-only choices independently. A radio choice cannot override any of them. A server may carry a direct transfer or reach an eligible relay. **Wait for server** never selects an inbox or changes settings.
- [Send by radio?](index.html?screen=warning) opens from [the draft](index.html?screen=draft). Show the full measured total when known. Use **Only a radio route is available. Sending this attachment may take minutes or hours.** if preparation is incomplete. Follow with **You can wait up to 24 hours for a server instead.** Avoid forecasts, rates, thresholds or radio models until measured behavior is available.
- **Wait for server** is the primary action and keyboard default. Queue the original message once, restricted to an eligible server path. [Waiting for server](index.html?screen=waiting) appears in the receipt in secondary text with a clock. Keep chat usable. Never silently switch to radio. The reference control **Server available** simulates a usable path.
- **Send by radio** allows the slow route for this message only. Start work with the same privacy and transport checks. An interruption retains the route choice and deadline. Show [byte progress](index.html?screen=sending) only for confirmed parts. Never present preparation as network progress, and never call a transfer delivered without delivery evidence.
- **Cancel** or Escape leaves the entire unsent draft and its attachments in place. If the route changes after Send or during [silent preparation](../Video-0.3.0.md#send-without-waiting), keep the pending item in its original position. Hold transmission and surface the same decision on that message before any unapproved radio attempt. Avoid interrupting another conversation. In that case dismissal leaves the pending item waiting for a server. A new decision does not extend an existing deadline.

## Retry window

- Recheck eligibility just before every transfer. If the engine cannot prove or enforce the selected server path, keep waiting. Treat route selection and persistence as an implementation prerequisite. Never infer them from the number of connected interfaces. Test both direct and relay paths on hardware.
- Persist the route permission with the outgoing identity, selected message, transfer state and original 24-hour deadline. Retry only while the app is open. Reopening does not restart the clock. [Message info](index.html?screen=info) shows the route, send time, exact deadline and actual last attempt or **No attempts yet**. After one elapsed hour show the deadline under the receipt too.
- **Stop sending** in Message info, the menu or VoiceOver actions cancels future attempts without deleting the message. Keep the existing stopped wording. If the full window elapsed waiting only for a server, show [Not delivered: No server route within 24 hours.](index.html?screen=expired) If a transfer failed, use the actual terminal reason. Keep **Try again** and **Delete message** beside the receipt.
- **Try again** rechecks the route. If radio is still the only option, ask again before starting a fresh 24-hour cycle for the same outgoing item. A cancelled retry leaves its prior failure in place. Use [the existing retry rules](../README.md#failed-message-actions) for acknowledgments, cancellation and confirmed local deletion.

## Devices and access

Use a native confirmation in the active conversation. On iPad and Mac keep the dialog over the reading pane and retain the sidebar selection. Mac uses keyboard navigation and a trailing default action. Keep the full task inside the cover’s safe column on Duo. In Book or Seated stay on the originating side of the fold. A fold never accepts the warning. Preserve the draft, pending decision and focus.

VoiceOver reads the title, attachment size if known, warning, actions and selected route. Announce a change of state once. Keep byte progress available on focus and avoid announcing each part. Return focus to the draft after cancellation and the receipt after a choice. At larger text sizes wrap the explanation and action labels, stack actions and scroll the confirmation as one unit. Reduce Motion uses static state transitions.

## Boards

Open any scene in [the gallery](index.html), change device, theme or appearance and choose **View PNG**. The six scenes per device are draft, warning, waiting, info, sending and expired. The file, photo and video picker changes the interactive sample. PNGs preserve the original illustrative item for each scene.

| Device | Pop Light | Pop Dark | Glass Light | Glass Dark |
| --- | --- | --- | --- | --- |
| iPhone | [Warning](boards/pop-light/iphone-warning.png) | [Warning](boards/pop-dark/iphone-warning.png) | [Warning](boards/glass-light/iphone-warning.png) | [Warning](boards/glass-dark/iphone-warning.png) |
| iPad | [Warning](boards/pop-light/ipad-warning.png) | [Warning](boards/pop-dark/ipad-warning.png) | [Warning](boards/glass-light/ipad-warning.png) | [Warning](boards/glass-dark/ipad-warning.png) |
| Mac | [Warning](boards/pop-light/mac-warning.png) | [Warning](boards/pop-dark/mac-warning.png) | [Warning](boards/glass-light/mac-warning.png) | [Warning](boards/glass-dark/mac-warning.png) |
| iPhone Duo | [Warning](boards/pop-light/duo-warning.png) | [Warning](boards/pop-dark/duo-warning.png) | [Warning](boards/glass-light/duo-warning.png) | [Warning](boards/glass-dark/duo-warning.png) |
