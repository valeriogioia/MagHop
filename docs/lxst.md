# LXST audio calls: protocol study (RM-052, phase 1)

Status: phase 1 study. No app or engine code. Sections marked **TODO** are unfinished.

Sources (read, never built or run except the reference package in a venv on a remote Mac, loopback only):

- LXST 0.6.2 wheel from PyPI (`lxst-0.6.2-py3-none-any.whl`). The GitHub repo (markqvist/LXST, 6a329bf, 0.6.0) is frozen; development moved to Reticulum/rngit. Paths below are inside the wheel (`LXST/...`).
- A desktop LXMF client with LXST calls, revision 709a5c8 (its `voice.py`, `core.py` and `ui/voice.py`).
- RNS 1.6.2 (`RNS/Link.py`, `RNS/Transport.py`).

## 0. Licence: blocking risk

- LXST is **CC BY-NC-ND 4.0** (`LICENSE`, README "Project Status & License"): non-commercial use only, and "no derivatives are allowed without an explicit license". The README warns that unlicensed reimplementations are considered infringing.
- Whether an independent Swift implementation of the wire protocol is a "derivative" is a legal question (protocol facts are often not copyrightable), but the author asserts it is. **Before phase 2 we must ask for an explicit licence (license@unsigned.io) or get legal advice.** This document records protocol facts needed for interoperability and does not copy code.

## 1. Discovery

- Destination: `lxst.telephony`, SINGLE, IN, same identity as the user's LXMF identity (`Primitives/Telephony.py:19,193-196`, `__init__.py:3`). Proof strategy PROVE_NONE (`:196`). So `telephony_hash = Destination.hash(identity, "lxst", "telephony")`, distinct from `lxmf.delivery`, derivable from the same public key.
- Announce: plain `destination.announce()`, **no app data** (`Telephony.py:263-265`). Periodic every 3 h (`ANNOUNCE_INTERVAL`, min 5 min, `:174-175,361-365`). That desktop client announces it with its LXMF announce at start and on interface changes (`core.py:3766-3770,3466,3543`).
- No capability flag in the LXMF announce (desktop client `core.py:4405` TODO). **The only evidence that a peer supports calls is an `lxst.telephony` announce (or path) for that identity.** RNS 1.6 `wants_destination_type` (`Telephony.py:193`) only matters for local announce filtering (`Transport.py:2123-2130`).
- Dialing is by identity hash; the callee destination is derived (`rnphone.py:289`, desktop client `voice.py:179`, `ui/voice.py:234`).

## 2. Call setup and signalling

Transport: one RNS Link from caller to callee's `lxst.telephony`. Every LXST payload is a link DATA packet (context NONE), no receipts (`Network.py:32,68`), msgpack map:

- `{0x00: [signal, ...]}` signalling (`FIELD_SIGNALLING`), a scalar is also accepted on receive (`Network.py:12,27-46`).
- `{0x01: frame}` or `{0x01: [frame, ...]}` media (`FIELD_FRAMES`, `Network.py:66-67,119-121`). Both keys may coexist.

Signal values (`Telephony.py:154-165`): BUSY 0x00, REJECTED 0x01, CALLING 0x02 (local only), AVAILABLE 0x03, RINGING 0x04, CONNECTING 0x05, ESTABLISHED 0x06. `PREFERRED_MODE + mode` (0xF0 + 1 FDX / 2 HDX) and `PREFERRED_PROFILE + profile` (0xFF + profile, so 0x10F..0x19F, a msgpack uint16). Receivers classify `>= 0xFF` as profile, `>= 0xF0` as mode (`:941-948`).

Sequence (caller C, callee E), from `Telephony.py`:

1. C: path request if needed (`:865-870`), then `RNS.Link` (`:873`).
2. E link established: if E has an active call or is busy, send BUSY and tear down **before identification** (`:413-416`); else send AVAILABLE (`:421`).
3. C on AVAILABLE: `link.identify(identity)` (LINKIDENTIFY, context 0xFB, pubkey + signature over link_id|pubkey; `:913-916`, `RNS/Link.py:566-582`).
4. E on identified: busy again -> BUSY + teardown; caller not allowed -> **BUSY** + teardown (`:423-433`); else RINGING, ring tone, ringing callback, ring timer (`:436-450`).
5. C on RINGING: sends `[PREFERRED_PROFILE+profile, PREFERRED_MODE+mode]` (default 0x40 / FDX if none given, `:917-923,658-664`) and plays a dial tone. E applies them before answering (`:901,941-948`); E ignores other codes until answered.
6. E answers: sends CONNECTING then ESTABLISHED and starts audio (`:504-524,803,832`).
7. C on CONNECTING opens pipelines (and itself sends ESTABLISHED, ignored by E); on ESTABLISHED starts audio, established callback (`:924-940`).

End and failure:

- Decline: E hangs up while RINGING -> REJECTED then link teardown (`:532-536`). C: `rejected` callback (`:908-912`).
- Ring timeout at E (`RING_TIME` 60 s; desktop client 30 s): teardown **without** a signal (`:375-383,533`). C sees only link close while in RINGING.
- C timers: `CONNECT_TIME` 5 s from `call()` until RINGING (`:170,394-401,863`; note it starts before the path wait), `WAIT_TIME` 70 s until ESTABLISHED (desktop client 60 s, `voice.py:22-24`) (`:385-392`).
- Hang-up: either side tears down the link; the other side sees link closed (`:452-455`). There is no "bye" signal.
- Link loss: only RNS link stale/timeout (`RNS/Link.py:856-878`; keepalive `clamp(rtt*360/1.75, 5, 360)` s, stale after 2 keepalives). No LXST-level recovery or resume; a new link is a new call. RNS `teardown_reason` distinguishes TIMEOUT (0x01) from INITIATOR/DESTINATION_CLOSED (0x02/0x03) (`RNS/Link.py:117-119,782-793`).
- Frame send failure ends the call (`Network.py:69-71`, `Telephony.py:834-836`).

Reference vectors of each flow, captured from two reference telephones over loopback: `call_flows` in `Tests/RNSKitTests/Fixtures/lxst_vectors.json` (**TODO**: not yet generated, see section 9).

## 3. Media

Frame = 1 codec header byte + codec payload (`Codecs/__init__.py:10-31`, `Network.py:66`): RAW 0x00, OPUS 0x01, CODEC2 0x02 (NULL 0xFF not sent).

- Opus payload: one raw Opus packet, no Ogg (`Codecs/Opus.py:128-166`). Max packet size capped by `ceil(bitrate_ceiling/8 * frame_ms/1000)` (`:111-126`), default libopus bitrate, no FEC/DTX.
- Codec2 payload: 1 mode byte (700C 0x00, 1200 0x01, 1300 0x02, 1400 0x03, 1600 0x04, 2400 0x05, 3200 0x06) + concatenated Codec2 sub-frames at 8 kHz (`Codecs/Codec2.py:27-41,56-87`). Decoder follows the mode byte.
- Raw: header `bitdepth<<6 | channels-1`, samples float16/32/64/128 (`Codecs/Raw.py`).
- Codec switching: the receiver follows the header of each frame, mid-stream (`Network.py:123-131`). The profile signal switches the **remote transmit** codec too (`Telephony.py:641-656,941-944`), so profiles are effectively symmetric.

Profiles (`Telephony.py:21-152`, `Opus.py:58-108`); wire sizes are link DATA packet bytes (19 header + token 16 IV + padded ciphertext + 32 HMAC), computed from the max frame:

| Profile | Codec | Frame | Jitter buffer | Max frame | Link packet | On-wire |
| --- | --- | --- | --- | --- | --- | --- |
| 0x10 ULBW | Codec2 700C | 400 ms | 2 | 42 B | 115 B | 2.3 kbit/s |
| 0x20 VLBW | Codec2 1600 | 320 ms | 2 | 66 B | 147 B | 3.7 kbit/s |
| 0x30 LBW | Codec2 3200 | 200 ms | 2 | 82 B | 163 B | 6.5 kbit/s |
| 0x40 MQ (default) | Opus voip 24 kHz mono, 8 kbit/s cap | 60 ms | 5 | 61 B | 147 B | 19.6 kbit/s |
| 0x50 HQ | Opus voip 48 kHz mono, 16 kbit/s | 60 ms | 5 | 121 B | 195 B | 26 kbit/s |
| 0x60 SHQ | Opus voip 48 kHz stereo, 32 kbit/s | 60 ms | 5 | 241 B | 323 B | 43 kbit/s |
| 0x70 ULL | Opus MQ | 10 ms | 2 | 11 B | 83 B | 66 kbit/s |
| 0x80 LL | Opus MQ | 20 ms | 3 | 21 B | 99 B | 40 kbit/s |
| 0x90 / 0xA0 stream | Opus audio 24k stereo / 48k stereo | 60 ms | 42 | up to 421 B | up to 499 B | receive-only streaming |

All fit the link MDU (431 B). Unknown profile values fall back to Opus MQ, 60 ms (`:113,127`). (Max frame sizes to be cross-checked against the generated vectors, **TODO**.)

Timing and jitter: no sequence numbers or timestamps. Frames play in arrival order; the mixer queue holds `buffer_frames` (`Mixer.py:64-73`); the line sink drops one frame when above its height, and stops after 8 frame times of underrun (`Sinks.py:131-133,240-258`). Muted Python peers keep sending (mixer gain 0, `Mixer.py:100-103`); half-duplex squelches (`Network.py:63`).

Adaptation: none automatic in the reference. The desktop client offers a manual toggle between the initial profile and MQ/LBW (`ui/voice.py:194-204`). Any automatic adaptation is our own design (see section 6, Quality).

## 4. Identity screening

- The callee learns the caller identity (full public key) from LINKIDENTIFY, before ringing. Screening is by **identity hash** (`Telephony.py:367-373`): ALLOW_ALL, ALLOW_NONE, list or callable, plus a blocked list. Rejected callers get **BUSY**, never REJECTED, so blocking is indistinguishable from busy.
- Desktop client: optional "trusted only", mapping identity -> `lxmf.delivery` hash to find the contact (`core.py:1009-1021`, `voice.py:246-249`).
- We can compute the caller's `lxmf.delivery` address from the identified key, so "Address ending in …" and Call back by full destination work for unknown callers.

## 5. Collisions and a second caller

- Second caller: BUSY at link establishment, before identification (`Telephony.py:413-416`); the callee never learns who it was. `busy` is true for any non-AVAILABLE state, including the caller's path wait (`:460-463,861`).
- Simultaneous A->B and B->A: each side has an active call, so both send BUSY: **both calls fail as busy**. LXST has no tie-break.

## 6. Answers to the designer

1. **Signals.** Alerting: RINGING (0x04), explicit. Answer: CONNECTING (0x05) then ESTABLISHED (0x06); start the timer at ESTABLISHED. Busy: BUSY (0x00), also sent for blocked/disallowed callers. Decline: REJECTED (0x01). No answer: link closed without a signal while in RINGING (or our own ring deadline). Unsupported: **no signal**; infer only from the absence of an `lxst.telephony` announce/path while `lxmf.delivery` is known; an attempt that fails then looks like Unreachable. Dropped: link closed with teardown reason TIMEOUT after ESTABLISHED; remote hang-up is CLOSED by the peer. Unreachable: path request or link establishment timeout, or link closed before RINGING.
   **Deadlines** (proposal, compatible): path request 15 s; link + signalling until RINGING = RNS link establishment timeout (first-hop timeout + 6 s per hop) + 10 s, max 45 s; ringing 60 s (we time out ourselves as the callee, silently, like the reference); total caller wait 70 s (reference). The 8-second slow-link hint is appropriate; note that Python and desktop client callers give up at 5 s before RINGING, so as callee we must send AVAILABLE and RINGING immediately.
2. **Quality.** Measurable: received frames vs expected (1000/frame_ms) per window, inter-arrival jitter, jitter-buffer drops/underruns, link RTT (setup and keepalive), active codec from frame headers. Proposal, 5 s sliding window, label after 3 s of audio, downgrade after 5 s, upgrade after 10 s: Good = receive ratio >= 95 %, RTT < 600 ms, Opus; Limited = 80-95 % or RTT 0.6-1.5 s or Codec2 active; Poor = < 80 % or RTT > 1.5 s. Do not infer loss from silence in half duplex. Reconnecting = no frames for 2 s on an open link; Dropped = link closed, or no inbound packets for 15 s. **A network change normally does not preserve the call**: the link is pinned to transport paths (link table entries name interfaces); a new link would ring as a new call. Low bandwidth mode = a Codec2 profile (0x10-0x30) active.
3. **Collisions.** Proposal: when we are dialing X and an identified incoming call from X arrives before our call is ESTABLISHED: if our call already got RINGING from X, answer BUSY to theirs; otherwise the side with the **lower identity hash keeps its outgoing call**; the higher side drops its own attempt silently and connects the incoming one (same intent, one history item, never "missed"). Against a Python or desktop client peer, which always answers BUSY, treat a BUSY on our outgoing to X while X is calling us as "superseded", and keep X's incoming. **Identity before CallKit**: yes, the full public key is known at LINKIDENTIFY, before we send RINGING, so screening happens before any CallKit report.
4. Device checks (microphone on first answer, background audio, routes, Recents, missed-alert dedup): phase 2 on device.

## 7. iOS feasibility notes

- **Opus**: decoding raw packets via `AVAudioConverter` (kAudioFormatOpus) at 48 kHz works for any encoder rate. Encoding: LXST frames are 60 ms (10/20 ms for LL); whether Apple's encoder accepts 60 ms packets and an 8 kbit/s cap is **TODO, verify**. Fallback: vendor libopus (BSD-3, App Store safe). Our `OpusVoiceCodec` (48 kHz, 20 ms, 24 kbit/s) cannot be reused as is.
- **Codec2**: LGPL-2.1. Static linking in an App Store binary is generally considered non-compliant (no relinking possible); a dynamic framework is debated. Recommendation: ship Opus only first; when a peer selects a Codec2 profile, answer and immediately send `PREFERRED_PROFILE+0x40` so both sides switch to Opus (works with Python LXST; a peer that refuses to leave Codec2 would fail such a call). Get legal advice before vendoring Codec2.
- **CallKit / AVAudioSession**: `.playAndRecord` + `.voiceChat` mode, activated by CallKit's `didActivate`. Incoming calls only while the app is running (no VoIP push path exists in LXST); iOS requires reporting to CallKit for any PushKit VoIP push later.
- **Background**: `audio` background mode keeps an established call running; the RNS TCP interface stays alive as long as audio runs.
- **Latency budget** (MQ): 60 ms framing + ~5 ms encode + network (TCP hub, typically 50-300 ms) + jitter buffer 5 x 60 ms = 300 ms max (reference fills 3 before starting) + output ~20 ms: about 250-700 ms mouth to ear.

## 8. Phase-2 plan (rough effort)

1. Licence clearance (blocking, external).
2. RNSKit `LXSTWire`: payload encode/decode, signals, frame headers, bounds-checked; tests against `lxst_vectors.json` (1-2 days).
3. RNSKit `LXSTCallSession` state machine (caller and callee), timers, collision rule, screening hook, pure and clock-injected; tests from `call_flows` (3-4 days).
4. MessengerCore engine integration: register `lxst.telephony`, announce with LXMF, capability tracking, links via existing `LinkInitiator`/`LinkResponder` (3 days).
5. Audio: capture/playback with `AVAudioEngine`, Opus 60 ms (libopus if needed), jitter buffer, quality metrics (4-5 days).
6. CallKit + UI per design boards, history events, missed alert (4-5 days).
7. Interop: Swift <-> Python LXST over loopback in `tools/` (like `link_interop_peer.py`), then a device test with another LXMF client (2-3 days).

## 9. Vectors

`tools/gen_lxst_vectors.py` (reference LXST 0.6.2, RNS 1.6.2, homebrew libopus 1.6.1; pycodec2 could not load on the remote Mac, so Codec2 payload bytes are synthetic and flagged, framing is real). It writes constants, destination hashes, signalling payloads, frame payloads with link packet sizes, receive-side parse cases with the reference outcome, and call flows over loopback.

**TODO**: no fixture is committed yet. Two full runs completed the static sections and the call flows `answer_then_caller_hangs_up`, `answer_then_callee_hangs_up` and `answer_then_profile_switch`, then the caller intermittently found no path over loopback (`callee_rejects` failed three attempts), so the run aborted before writing. Likely cause: the TCP client's reconnect delay or announce rate limiting between back-to-back scenarios; fix by waiting for the interface to come up and re-announcing on path request, or by writing the static vectors even when a flow fails. Then run `REMOTE_HOST=<ssh destination> tools/remote.sh lxststudy 'tools/.venv/bin/python -I tools/gen_lxst_vectors.py'` and copy `Tests/RNSKitTests/Fixtures/lxst_vectors.json` back. The packet sizes in section 3 are computed by hand and must be checked against it.
