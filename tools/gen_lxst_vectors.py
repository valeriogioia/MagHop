#!/usr/bin/env python3
# MagHop - Copyright (c) 2026 Valerio Gioia
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

"""Generates the LXST vectors in Tests/RNSKitTests/Fixtures/lxst_vectors.json
from the reference implementation (LXST 0.6.2 on RNS 1.6.2).

Usage, from the repository root, in a virtual environment that has
`lxst==0.6.2`, `rns==1.6.2` and `lxmf==1.3.2` installed:

    tools/.venv/bin/python -I tools/gen_lxst_vectors.py [output.json]

See docs/lxst.md for the protocol these vectors describe. They cover:

- the constants of the telephony primitive: signalling codes, payload field
  keys, codec header bytes, Codec2 mode headers, call profiles and timers,
  read from the reference modules;
- signalling payloads, built by `LXST.Network.SignallingReceiver.signal`;
- frame payloads, built by `LXST.Network.Packetizer.handle_frame` from frames
  the reference codecs encode, with the size of the encrypted link packet;
- receive-side parsing cases, fed to `LXST.Network.LinkSource._packet` with the
  outcome the reference produces (frames decoded, signals delivered, dropped);
- call flows: two reference `Telephone` instances in two processes, joined by
  a TCP interface on 127.0.0.1 only, with the ordered signalling each side
  sends and receives and the callbacks it fires.

Nothing leaves the machine: each Reticulum instance runs in a temporary
directory with one TCP interface on the loopback address, without a shared
instance, transport or auto-discovery.

Two environment limits are worked around, never by changing reference logic:

- `pycodec2` needs a system libcodec2. When it cannot load, a stand-in with
  the libcodec2 frame geometry (samples and bytes per frame) replaces it, so
  Codec2 framing comes from the reference code, but Codec2 payload bytes are
  synthetic. Every such vector carries `"codec2_payload_synthetic": true`.
- the macOS libraries bundled with LXST are x86_64 only. When libogg cannot
  load, the ctypes aliases pyogg expects are provided and libopus is loaded
  from the system (`DYLD_FALLBACK_LIBRARY_PATH`, Homebrew by default).

The audio devices are replaced by a silent player and a recorder that
produces a 440 Hz tone in real time, so calls run without audio hardware.
"""

import hashlib
import json
import os
import socket
import subprocess
import sys
import tempfile
import threading
import time
import types

os.environ.setdefault("DYLD_FALLBACK_LIBRARY_PATH", "/opt/homebrew/lib")

OUTPUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Tests", "RNSKitTests", "Fixtures", "lxst_vectors.json")

CODEC2_GEOMETRY = {3200: (160, 8), 2400: (160, 6), 1600: (320, 8), 1400: (320, 7), 1300: (320, 7), 1200: (320, 6), 700: (320, 4)}
CODEC2_SYNTHETIC = False


def install_stand_ins():
    """Provides pycodec2 and the pyogg ogg aliases when the system cannot load them."""
    global CODEC2_SYNTHETIC
    try:
        import pycodec2  # noqa: F401
    except ImportError:
        CODEC2_SYNTHETIC = True
        fake = types.ModuleType("pycodec2")

        class Codec2:
            """libcodec2 frame geometry with deterministic placeholder payloads."""

            def __init__(self, mode):
                self.mode = mode
                self.count = 0

            def samples_per_frame(self):
                return CODEC2_GEOMETRY[self.mode][0]

            def bytes_per_frame(self):
                return CODEC2_GEOMETRY[self.mode][1]

            def encode(self, samples):
                self.count += 1
                seed = f"codec2:{self.mode}:{self.count}".encode()
                return hashlib.sha256(seed).digest()[: self.bytes_per_frame()]

            def decode(self, data):
                return [0] * self.samples_per_frame()

        fake.Codec2 = Codec2
        sys.modules["pycodec2"] = fake

    import ctypes
    try:
        ctypes.CDLL("libogg.0.dylib")
        return
    except OSError:
        pass
    ogg = types.ModuleType("LXST.Codecs.libs.pyogg.ogg")
    exec(
        "from ctypes import *\n"
        "c_ubyte_p = POINTER(c_ubyte); c_uchar = c_ubyte; c_uchar_p = c_ubyte_p\n"
        "c_float_p = POINTER(c_float); c_float_p_p = POINTER(c_float_p); c_float_p_p_p = POINTER(c_float_p_p)\n"
        "c_char_p_p = POINTER(c_char_p); c_int_p = POINTER(c_int); c_long_p = POINTER(c_long)\n"
        "ogg_int16_t = c_int16; ogg_uint16_t = c_uint16; ogg_int32_t = c_int32; ogg_uint32_t = c_uint32\n"
        "ogg_int64_t = c_int64; ogg_uint64_t = c_uint64; ogg_int64_t_p = POINTER(ogg_int64_t)\n"
        "libogg = None; PYOGG_OGG_AVAIL = False\n",
        ogg.__dict__,
    )
    sys.modules["LXST.Codecs.libs.pyogg.ogg"] = ogg


install_stand_ins()

import numpy as np  # noqa: E402
import RNS  # noqa: E402
import RNS.vendor.umsgpack as umsgpack  # noqa: E402
import LXST  # noqa: E402
import LXST._version  # noqa: E402
import LXST.Codecs as Codecs  # noqa: E402
import LXST.Mixer  # noqa: E402
import LXST.Network as Network  # noqa: E402
import LXST.Sinks  # noqa: E402
import LXST.Sources  # noqa: E402
from LXST.Codecs import Codec2, Opus  # noqa: E402
from LXST.Primitives.Telephony import Profiles, Signalling, Telephone  # noqa: E402


# --- Audio stand-ins -------------------------------------------------------

class FakeDevice:
    """A one-channel device that records a tone and plays into nothing."""

    channels = 1

    def __init__(self):
        self.phase = 0

    def recorder(self, samplerate, blocksize=None):
        return FakeRecorder(self, samplerate)

    def player(self, samplerate, blocksize=None):
        return FakePlayer(samplerate)


class FakeRecorder:
    """Returns real-time 440 Hz tone frames."""

    def __init__(self, device, samplerate):
        self.device = device
        self.samplerate = samplerate

    def __enter__(self):
        return self

    def __exit__(self, *args):
        return False

    def record(self, numframes):
        time.sleep(numframes / self.samplerate)
        n = np.arange(self.device.phase, self.device.phase + numframes)
        self.device.phase += numframes
        return (0.3 * np.sin(2 * np.pi * 440 * n / self.samplerate)).astype(np.float32).reshape(numframes, 1)


class FakePlayer:
    """Consumes frames in real time."""

    def __init__(self, samplerate):
        self.samplerate = samplerate

    def __enter__(self):
        return self

    def __exit__(self, *args):
        return False

    def play(self, frame):
        time.sleep(frame.shape[0] / self.samplerate)


class FakeBackend:
    """Stands in for the platform audio backend of LXST.Sources and LXST.Sinks."""

    SAMPLERATE = 48000

    def __init__(self, preferred_device=None, samplerate=SAMPLERATE):
        self.samplerate = samplerate
        self.device = FakeDevice()
        self.channels = 1
        self.bitdepth = 32

    def get_recorder(self, samples_per_frame=None):
        return self.device.recorder(self.samplerate, samples_per_frame)

    def get_player(self, samples_per_frame=None, low_latency=None, frame_time=None):
        return self.device.player(self.samplerate, samples_per_frame)

    def release_recorder(self):
        pass

    def release_player(self):
        pass

    def flush(self):
        pass


LXST.Sources.Backend = FakeBackend
LXST.Sinks.Backend = FakeBackend
LXST.Mixer.Backend = FakeBackend


# --- Helpers ---------------------------------------------------------------

def hexlify(value):
    """Lowercase hexadecimal of bytes."""
    return bytes(value).hex()


SIGNAL_NAMES = {
    Signalling.STATUS_BUSY: "STATUS_BUSY",
    Signalling.STATUS_REJECTED: "STATUS_REJECTED",
    Signalling.STATUS_CALLING: "STATUS_CALLING",
    Signalling.STATUS_AVAILABLE: "STATUS_AVAILABLE",
    Signalling.STATUS_RINGING: "STATUS_RINGING",
    Signalling.STATUS_CONNECTING: "STATUS_CONNECTING",
    Signalling.STATUS_ESTABLISHED: "STATUS_ESTABLISHED",
}

CODEC_NAMES = {Codecs.RAW: "raw", Codecs.OPUS: "opus", Codecs.CODEC2: "codec2", Codecs.NULL: "null"}


def signal_name(signal):
    """A readable name for a signalling value, as the reference interprets it."""
    if signal in SIGNAL_NAMES:
        return SIGNAL_NAMES[signal]
    if signal >= Signalling.PREFERRED_PROFILE:
        return f"PREFERRED_PROFILE+0x{signal - Signalling.PREFERRED_PROFILE:02x}"
    if signal >= Signalling.PREFERRED_MODE:
        return f"PREFERRED_MODE+0x{signal - Signalling.PREFERRED_MODE:02x}"
    return f"UNKNOWN_0x{signal:02x}"


def link_packet_size(plaintext):
    """Bytes of an RNS link DATA packet carrying the plaintext (HEADER_1, no IFAC)."""
    token = RNS.Cryptography.Token(os.urandom(64))
    return 2 + 16 + 1 + len(token.encrypt(plaintext))


class CapturePacket:
    """Stands in for RNS.Packet: records the plaintext instead of sending it."""

    captured = []

    def __init__(self, destination, data, *args, **kwargs):
        self.destination = destination
        self.data = data

    def send(self):
        CapturePacket.captured.append(self.data)
        return True


class FakeSource:
    """The minimum a codec and the packetizer read from a source."""

    def __init__(self, codec, samplerate=48000, channels=1):
        self.codec = codec
        self.samplerate = samplerate
        self.channels = channels


class FakeSink:
    """Records decoded frames handed over by a LinkSource."""

    def __init__(self):
        self.frames = []
        self.samplerate = 48000
        self.channels = 1

    def handle_frame(self, frame, source=None, decoded=False):
        self.frames.append(frame)

    def can_receive(self, from_source=None):
        return True


class FakeLink:
    """The parts of RNS.Link a LinkSource touches."""

    def set_packet_callback(self, callback):
        self.callback = callback


class RecordingReceiver:
    """A signalling proxy that records delivered signals."""

    def __init__(self):
        self.signals = []

    def signalling_received(self, signals, source):
        self.signals.extend(signals)


def tone(samples, rate=48000, channels=1):
    """A deterministic 440 Hz tone frame shaped (samples, channels)."""
    n = np.arange(samples)
    mono = (0.3 * np.sin(2 * np.pi * 440 * n / rate)).astype(np.float32)
    return np.repeat(mono.reshape(samples, 1), channels, axis=1)


# --- Static vectors --------------------------------------------------------

def constants():
    """Constants of the telephony primitive, read from the reference modules."""
    profiles = []
    for profile in Profiles.available_profiles():
        codec = Profiles.get_codec(profile)
        frame_ms = Profiles.get_frame_time(profile)
        entry = {
            "value": profile,
            "name": Profiles.profile_name(profile),
            "abbreviation": Profiles.profile_abbrevation(profile),
            "frame_ms": frame_ms,
            "buffer_frames": Profiles.get_buffer_frames(profile),
            "is_stream": Profiles.is_stream(profile),
            "signal": Signalling.PREFERRED_PROFILE + profile,
        }
        if isinstance(codec, Opus):
            entry["codec"] = {
                "type": "opus",
                "opus_profile": codec.profile,
                "opus_profile_name": Opus.profile_name(codec.profile),
                "channels": Opus.profile_channels(codec.profile),
                "samplerate": Opus.profile_samplerate(codec.profile),
                "application": Opus.profile_application(codec.profile),
                "bitrate_ceiling": Opus.profile_bitrate_ceiling(codec.profile),
                "max_bytes_per_frame": Opus.max_bytes_per_frame(Opus.profile_bitrate_ceiling(codec.profile), frame_ms),
            }
        else:
            spf, bpf = CODEC2_GEOMETRY[codec.mode]
            subframes = (frame_ms * 8) // spf
            entry["codec"] = {
                "type": "codec2",
                "mode": codec.mode,
                "mode_header": Codec2.MODE_HEADERS[codec.mode],
                "samplerate": Codec2.INPUT_RATE,
                "samples_per_subframe": spf,
                "bytes_per_subframe": bpf,
                "subframes_per_frame": subframes,
                "max_bytes_per_frame": 1 + subframes * bpf,
            }
        profiles.append(entry)

    return {
        "app_name": LXST.APP_NAME,
        "primitive_name": "telephony",
        "field_signalling": Network.FIELD_SIGNALLING,
        "field_frames": Network.FIELD_FRAMES,
        "signalling": {name: value for value, name in SIGNAL_NAMES.items()} | {
            "PREFERRED_MODE": Signalling.PREFERRED_MODE,
            "PREFERRED_PROFILE": Signalling.PREFERRED_PROFILE,
        },
        "auto_status_codes": Signalling.AUTO_STATUS_CODES,
        "codec_headers": {"raw": Codecs.RAW, "opus": Codecs.OPUS, "codec2": Codecs.CODEC2, "null": Codecs.NULL},
        "codec2_mode_headers": {str(mode): header for mode, header in Codec2.MODE_HEADERS.items()},
        "modes": {"full_duplex": Profiles.MODE_FULL_DUPLEX, "half_duplex": Profiles.MODE_HALF_DUPLEX, "default": Profiles.DEFAULT_MODE},
        "default_profile": Profiles.DEFAULT_PROFILE,
        "profiles": profiles,
        "telephone": {
            "ring_time": Telephone.RING_TIME,
            "wait_time": Telephone.WAIT_TIME,
            "connect_time": Telephone.CONNECT_TIME,
            "announce_interval": Telephone.ANNOUNCE_INTERVAL,
            "announce_interval_min": Telephone.ANNOUNCE_INTERVAL_MIN,
            "allow_all": Telephone.ALLOW_ALL,
            "allow_none": Telephone.ALLOW_NONE,
        },
        "link_mdu": RNS.Link.MDU,
    }


def destinations():
    """Telephony and delivery destination hashes of fixed identities."""
    out = []
    for label in ["caller", "callee"]:
        identity = fixed_identity(label)
        out.append({
            "label": label,
            "private_key": hexlify(identity.get_private_key()),
            "identity_hash": hexlify(identity.hash),
            "telephony_destination": hexlify(RNS.Destination.hash(identity, "lxst", "telephony")),
            "lxmf_delivery_destination": hexlify(RNS.Destination.hash(identity, "lxmf", "delivery")),
            "telephony_name_hash": hexlify(RNS.Destination.name_hash("lxst.telephony")),
        })
    return out


def signalling_vectors():
    """Signalling payloads exactly as SignallingReceiver.signal builds them."""
    cases = [
        ("available", Signalling.STATUS_AVAILABLE),
        ("ringing", Signalling.STATUS_RINGING),
        ("connecting", Signalling.STATUS_CONNECTING),
        ("established", Signalling.STATUS_ESTABLISHED),
        ("busy", Signalling.STATUS_BUSY),
        ("rejected", Signalling.STATUS_REJECTED),
        ("calling", Signalling.STATUS_CALLING),
        ("profile_and_mode_after_ringing", [Signalling.PREFERRED_PROFILE + Profiles.DEFAULT_PROFILE, Signalling.PREFERRED_MODE + Profiles.DEFAULT_MODE]),
    ]
    for profile in Profiles.available_profiles():
        cases.append((f"switch_profile_0x{profile:02x}", Signalling.PREFERRED_PROFILE + profile))
    cases.append(("switch_mode_half_duplex", Signalling.PREFERRED_MODE + Profiles.MODE_HALF_DUPLEX))

    receiver = Network.SignallingReceiver()
    out = []
    original = RNS.Packet
    RNS.Packet = CapturePacket
    try:
        for name, signal in cases:
            CapturePacket.captured = []
            receiver.signal(signal, destination=None)
            plaintext = CapturePacket.captured[0]
            signals = signal if isinstance(signal, list) else [signal]
            out.append({
                "name": name,
                "signals": signals,
                "signal_names": [signal_name(s) for s in signals],
                "plaintext": hexlify(plaintext),
                "link_packet_size": link_packet_size(plaintext),
            })
    finally:
        RNS.Packet = original
    return out


def frame_vectors():
    """Frame payloads built by Packetizer from frames the reference codecs encode."""
    out = []
    original = RNS.Packet
    RNS.Packet = CapturePacket
    try:
        for profile in Profiles.available_profiles():
            codec = Profiles.get_codec(profile)
            frame_ms = Profiles.get_frame_time(profile)
            samples = frame_ms * 48
            source = FakeSource(codec)
            codec.source = source
            packetizer = Network.Packetizer(destination=None)
            packetizer.source = source
            for index in range(2):
                encoded = codec.encode(tone(samples))
                CapturePacket.captured = []
                packetizer.handle_frame(encoded)
                plaintext = CapturePacket.captured[0]
                frame = umsgpack.unpackb(plaintext)[Network.FIELD_FRAMES]
                entry = {
                    "name": f"profile_0x{profile:02x}_frame_{index}",
                    "profile": profile,
                    "frame_ms": frame_ms,
                    "codec_header": frame[0],
                    "frame": hexlify(frame),
                    "plaintext": hexlify(plaintext),
                    "link_packet_size": link_packet_size(plaintext),
                }
                if isinstance(codec, Codec2):
                    spf, bpf = CODEC2_GEOMETRY[codec.mode]
                    entry["codec2_mode_header"] = frame[1]
                    entry["codec2_subframes"] = (len(frame) - 2) // bpf
                    entry["codec2_payload_synthetic"] = CODEC2_SYNTHETIC
                else:
                    entry["opus_toc"] = frame[1]
                    entry["opus_channels"] = Opus.profile_channels(codec.profile)
                    entry["opus_samples_48k"] = samples
                out.append(entry)

        # A frame the receiver must parse but a sender never needs: Raw, 16-bit, 1 channel.
        raw = Codecs.Raw()
        raw_source = FakeSource(raw)
        packetizer = Network.Packetizer(destination=None)
        packetizer.source = raw_source
        encoded = raw.encode(tone(8))
        CapturePacket.captured = []
        packetizer.handle_frame(encoded)
        plaintext = CapturePacket.captured[0]
        frame = umsgpack.unpackb(plaintext)[Network.FIELD_FRAMES]
        out.append({
            "name": "raw_float16_mono_8_samples",
            "profile": None,
            "frame_ms": None,
            "codec_header": frame[0],
            "raw_header": frame[1],
            "frame": hexlify(frame),
            "plaintext": hexlify(plaintext),
            "link_packet_size": link_packet_size(plaintext),
        })
    finally:
        RNS.Packet = original
    return out


def parse_vectors(frames):
    """Receive-side payloads fed to LinkSource._packet, with the reference outcome."""
    opus_frame = bytes.fromhex(next(f["frame"] for f in frames if f["profile"] == Profiles.QUALITY_MEDIUM))
    codec2_frame = bytes.fromhex(next(f["frame"] for f in frames if f["profile"] == Profiles.BANDWIDTH_LOW))
    cases = [
        ("signal_scalar", umsgpack.packb({0: Signalling.STATUS_RINGING})),
        ("signal_list", umsgpack.packb({0: [Signalling.STATUS_CONNECTING, Signalling.STATUS_ESTABLISHED]})),
        ("frame_single", umsgpack.packb({1: opus_frame})),
        ("frame_list", umsgpack.packb({1: [opus_frame, opus_frame]})),
        ("frames_and_signal", umsgpack.packb({1: opus_frame, 0: [Signalling.STATUS_ESTABLISHED]})),
        ("codec_switch_mid_stream", umsgpack.packb({1: [opus_frame, codec2_frame]})),
        ("unknown_codec_header", umsgpack.packb({1: bytes([0x03]) + opus_frame[1:]})),
        ("null_codec_header", umsgpack.packb({1: bytes([0xFF]) + opus_frame[1:]})),
        ("empty_frame", umsgpack.packb({1: b""})),
        ("unknown_field_only", umsgpack.packb({2: b"\x00"})),
        ("not_a_map", umsgpack.packb([0, [Signalling.STATUS_RINGING]])),
        ("truncated_msgpack", umsgpack.packb({1: opus_frame})[:-5]),
        ("garbage", bytes.fromhex("c1c1c1")),
    ]
    out = []
    previous_level = RNS.loglevel
    RNS.loglevel = RNS.LOG_CRITICAL
    try:
        for name, data in cases:
            sink = FakeSink()
            receiver = RecordingReceiver()
            source = Network.LinkSource(link=FakeLink(), signalling_receiver=receiver, sink=sink)
            source.codec = Opus(profile=Opus.PROFILE_VOICE_MEDIUM)
            source.codec.sink = sink
            packet = types.SimpleNamespace(link=None)
            source._packet(data, packet)
            out.append({
                "name": name,
                "plaintext": hexlify(data),
                "decoded_frames": len(sink.frames),
                "decoded_samples": [int(f.shape[0]) for f in sink.frames],
                "signals": receiver.signals,
                "codec_after": type(source.codec).__name__ if source.codec else None,
            })
    finally:
        RNS.loglevel = previous_level
    return out


# --- Call flows over loopback ---------------------------------------------

SCENARIOS = {
    "answer_then_caller_hangs_up": "The callee answers after 1 s; the caller hangs up 3 s after establishment.",
    "answer_then_callee_hangs_up": "The callee answers after 1 s and hangs up 3 s after establishment.",
    "answer_then_profile_switch": "The callee answers; 1.5 s later it switches to QUALITY_HIGH; the caller hangs up 3 s later.",
    "callee_rejects": "The callee hangs up 1 s into ringing (decline).",
    "callee_ring_timeout": "The callee never answers; its ring time is 3 s.",
    "caller_cancels": "The caller hangs up 1.5 s into ringing.",
    "callee_busy": "The callee is externally busy (Telephone.set_busy(True)).",
    "callee_disallows": "The callee allows nobody (Telephone.ALLOW_NONE).",
    "caller_low_bandwidth_profile": "The caller dials with BANDWIDTH_LOW (Codec2 3200); the callee answers; the caller hangs up 2 s later.",
}


def fixed_identity(label):
    """A reproducible identity for a label."""
    seed = hashlib.sha512(f"lxst-vectors:{label}".encode()).digest()
    return RNS.Identity.from_bytes(seed)


def free_port():
    """A free TCP port on the loopback address."""
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def write_config(directory, role, port):
    """A Reticulum configuration with one loopback TCP interface."""
    if role == "callee":
        interface = f"    type = TCPServerInterface\n    listen_ip = 127.0.0.1\n    listen_port = {port}\n"
    else:
        interface = f"    type = TCPClientInterface\n    target_host = 127.0.0.1\n    target_port = {port}\n"
    with open(os.path.join(directory, "config"), "w") as f:
        f.write(
            "[reticulum]\n  enable_transport = False\n  share_instance = No\n  panic_on_interface_error = No\n"
            "[logging]\n  loglevel = 2\n"
            f"[interfaces]\n  [[Loopback]]\n    enabled = yes\n{interface}"
        )


class FlowLog:
    """Ordered, thread-safe record of one side of a call."""

    def __init__(self):
        self.events = []
        self.lock = threading.Lock()

    def add(self, event):
        with self.lock:
            if event.get("kind") == "frames" and self.events and self.events[-1].get("kind") == "frames" \
                    and self.events[-1]["dir"] == event["dir"] and self.events[-1]["codec"] == event["codec"]:
                self.events[-1]["count"] += 1
                self.events[-1]["max_frame_bytes"] = max(self.events[-1]["max_frame_bytes"], event["max_frame_bytes"])
                return
            self.events.append(event)

    def payload(self, direction, data):
        try:
            unpacked = umsgpack.unpackb(data)
        except Exception:
            self.add({"dir": direction, "kind": "undecodable", "plaintext": hexlify(data)})
            return
        if not isinstance(unpacked, dict):
            self.add({"dir": direction, "kind": "other", "plaintext": hexlify(data)})
            return
        if Network.FIELD_SIGNALLING in unpacked:
            signals = unpacked[Network.FIELD_SIGNALLING]
            signals = signals if isinstance(signals, list) else [signals]
            self.add({"dir": direction, "kind": "signals", "signals": [signal_name(s) for s in signals], "plaintext": hexlify(data)})
        if Network.FIELD_FRAMES in unpacked:
            frames = unpacked[Network.FIELD_FRAMES]
            frames = frames if isinstance(frames, list) else [frames]
            for frame in frames:
                self.add({"dir": direction, "kind": "frames", "codec": CODEC_NAMES.get(frame[0], hex(frame[0])), "count": 1, "max_frame_bytes": len(frame)})


def run_peer(role, scenario, port, directory):
    """One side of a loopback call; prints its ordered events as JSON."""
    log = FlowLog()

    original_send = RNS.Packet.send

    def send(packet):
        if isinstance(packet.destination, RNS.Link):
            if packet.context == RNS.Packet.NONE:
                log.payload("sent", packet.data)
            elif packet.context == RNS.Packet.LINKIDENTIFY:
                log.add({"dir": "sent", "kind": "link_identify"})
            elif packet.context == RNS.Packet.LINKCLOSE:
                log.add({"dir": "sent", "kind": "link_close"})
        return original_send(packet)

    RNS.Packet.send = send

    original_set_callback = RNS.Link.set_packet_callback

    def set_packet_callback(link, callback):
        def wrapped(message, packet):
            log.payload("received", message)
            return callback(message, packet)
        return original_set_callback(link, wrapped)

    RNS.Link.set_packet_callback = set_packet_callback

    write_config(directory, role, port)
    RNS.Reticulum(configdir=directory, loglevel=RNS.LOG_ERROR)
    identity = fixed_identity(role)
    peer = fixed_identity("callee" if role == "caller" else "caller")

    ring_time = 3 if scenario == "callee_ring_timeout" else 30
    telephone = Telephone(identity, ring_time=ring_time, wait_time=40)
    telephone.disable_agc()
    telephone.disable_bandpass()
    telephone.disable_echo_cancellation()
    done = threading.Event()

    def on_ringing(remote):
        log.add({"kind": "callback", "name": "ringing", "remote_identity": hexlify(remote.hash)})
        if role == "callee" and scenario.startswith("answer") or role == "callee" and scenario == "caller_low_bandwidth_profile":
            threading.Thread(target=lambda: (time.sleep(1), telephone.answer(remote)), daemon=True).start()
        if role == "callee" and scenario == "callee_rejects":
            threading.Thread(target=lambda: (time.sleep(1), telephone.hangup()), daemon=True).start()

    def on_established(remote):
        log.add({"kind": "callback", "name": "established", "profile": telephone.active_profile, "mode": telephone.active_mode})
        hangup_after = 3 if scenario != "caller_low_bandwidth_profile" else 2
        if role == "callee" and scenario == "answer_then_profile_switch":
            def switch():
                time.sleep(1.5)
                telephone.switch_profile(Profiles.QUALITY_HIGH)
                log.add({"kind": "action", "name": "switch_profile", "profile": Profiles.QUALITY_HIGH})
            threading.Thread(target=switch, daemon=True).start()
            hangup_after = 4.5
        hangs_up = (role == "caller" and scenario in ["answer_then_caller_hangs_up", "answer_then_profile_switch", "caller_low_bandwidth_profile"]) \
            or (role == "callee" and scenario == "answer_then_callee_hangs_up")
        if hangs_up:
            threading.Thread(target=lambda: (time.sleep(hangup_after), log.add({"kind": "action", "name": "hangup"}), telephone.hangup()), daemon=True).start()

    def ended(name):
        def callback(remote):
            reason = None
            link = telephone.active_call
            log.add({"kind": "callback", "name": name, "active_profile_at_end": None})
            threading.Thread(target=lambda: (time.sleep(1.5), done.set()), daemon=True).start()
        return callback

    telephone.set_ringing_callback(on_ringing)
    telephone.set_established_callback(on_established)
    telephone.set_ended_callback(ended("ended"))
    telephone.set_busy_callback(ended("busy"))
    telephone.set_rejected_callback(ended("rejected"))

    original_link_closed = RNS.Link.link_closed

    def link_closed(link):
        reasons = {RNS.Link.TIMEOUT: "TIMEOUT", RNS.Link.INITIATOR_CLOSED: "INITIATOR_CLOSED", RNS.Link.DESTINATION_CLOSED: "DESTINATION_CLOSED"}
        log.add({"kind": "link_closed", "teardown_reason": reasons.get(link.teardown_reason, str(link.teardown_reason))})
        return original_link_closed(link)

    RNS.Link.link_closed = link_closed

    if role == "callee":
        if scenario == "callee_busy":
            telephone.set_busy(True)
        if scenario == "callee_disallows":
            telephone.set_allowed(Telephone.ALLOW_NONE)
        deadline = time.time() + 45
        while time.time() < deadline and not done.is_set():
            telephone.announce()
            time.sleep(1)
    else:
        destination = RNS.Destination.hash(peer, "lxst", "telephony")
        deadline = time.time() + 30
        while not RNS.Transport.has_path(destination) and time.time() < deadline:
            time.sleep(0.1)
        if not RNS.Transport.has_path(destination):
            print(json.dumps({"error": "no path"}))
            return
        remote = RNS.Identity.recall(destination)
        profile = Profiles.BANDWIDTH_LOW if scenario == "caller_low_bandwidth_profile" else None
        log.add({"kind": "action", "name": "call", "profile": profile})
        if scenario == "caller_cancels":
            def cancel():
                while telephone.call_status != Signalling.STATUS_RINGING and not done.is_set():
                    time.sleep(0.05)
                time.sleep(1.5)
                log.add({"kind": "action", "name": "hangup"})
                telephone.hangup()
            threading.Thread(target=cancel, daemon=True).start()
        telephone.call(remote, profile=profile)
        done.wait(45)
    print(json.dumps({"role": role, "events": log.events}))
    sys.stdout.flush()
    os._exit(0)


def call_flows():
    """Runs each scenario with two reference telephones over loopback."""
    out = []
    for scenario, description in SCENARIOS.items():
        for attempt in range(3):
            sides = run_scenario(scenario)
            if sides:
                break
            print(f"{scenario}: no path, retrying", file=sys.stderr)
        else:
            raise RuntimeError(f"{scenario}: the caller found no path over loopback")
        out.append({"name": scenario, "description": description, "caller": sides["caller"], "callee": sides["callee"]})
        print(f"{scenario}: ok", file=sys.stderr)
    return out


def run_scenario(scenario):
    """Runs one scenario; returns both sides' events, or None if no path was found."""
    port = free_port()
    with tempfile.TemporaryDirectory() as callee_dir, tempfile.TemporaryDirectory() as caller_dir:
        command = [sys.executable, "-I", os.path.abspath(__file__), "--peer"]
        callee = subprocess.Popen(command + ["callee", scenario, str(port), callee_dir], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
        time.sleep(2)
        caller = subprocess.Popen(command + ["caller", scenario, str(port), caller_dir], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
        caller_out, _ = caller.communicate(timeout=120)
        if '"error"' in caller_out:
            callee.kill()
            callee.communicate()
            return None
        callee_out, _ = callee.communicate(timeout=120)
    sides = {}
    for text in [caller_out, callee_out]:
        line = [l for l in text.strip().splitlines() if l.startswith("{")][-1]
        record = json.loads(line)
        sides[record["role"]] = record["events"]
    return sides


def main():
    """Writes the vectors."""
    if len(sys.argv) > 1 and sys.argv[1] == "--peer":
        run_peer(sys.argv[2], sys.argv[3], int(sys.argv[4]), sys.argv[5])
        return
    output = sys.argv[1] if len(sys.argv) > 1 else OUTPUT
    import LXST.Codecs.libs.pyogg.opus as pyogg_opus
    frames = frame_vectors()
    vectors = {
        "generator": "tools/gen_lxst_vectors.py",
        "lxst_version": LXST._version.__version__,
        "rns_version": RNS._version.__version__,
        "libopus": pyogg_opus.opus_get_version_string().decode(),
        "codec2_payload_synthetic": CODEC2_SYNTHETIC,
        "constants": constants(),
        "destinations": destinations(),
        "signalling": signalling_vectors(),
        "frames": frames,
        "parse": parse_vectors(frames),
        "call_flows": call_flows(),
    }
    with open(output, "w") as f:
        json.dump(vectors, f, indent=2)
        f.write("\n")
    print(f"wrote {output}", file=sys.stderr)


if __name__ == "__main__":
    main()
