#!/usr/bin/env python3
# MagHop - Copyright (c) 2026 Valerio Gioia
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

"""Counting TCP proxy for measuring what a Reticulum client sends to a server.

Listens on 127.0.0.1 and, for every client connection, either forwards the bytes to an
upstream node (a local rnsd) or accepts and closes the connection after a short delay
without sending anything, as a node that refuses a client does.

Every event goes to a JSON Lines log: connections, closes, and each HDLC frame the client
sent, classified from its Reticulum header (announce, path request, link request, link
data, other data, proof, keepalive). `tools/netrate_report.py` turns the logs into rates.

Usage:
    netrate_proxy.py --label good --listen 47001 --upstream 47000 --log good.jsonl
    netrate_proxy.py --label closing --listen 47002 --close-after 0.04 --log closing.jsonl

With --replay FILE (JSON files of the app's stored peers and relays, `announcePacket` in
base64, comma-separated), a forwarding proxy also plays a busy hub: it streams those
announces to each new client at --replay-rate per second, and answers every path request for
one of them with its announce, as a hub that knows the path does.

A forwarding proxy can also stand in for a distant server: --delay S holds every chunk back S
seconds in each direction (0.04 gives about 80 ms of round trip), and --rate B lets at most B
bytes per second through in each direction. The order and the content do not change. With a
rate, the proxy itself holds at most 64 kB more than what is on its way, like the buffer of a
router; the rest waits in the sockets.

--max-frame N drops every frame longer than N bytes in both directions without a word, as a
node does that passes a large link MTU on but cannot carry it. --break-frame N closes the
connection on such a frame instead, as a node that restarts on it does.

--small-buffer stands in for a small radio node: it holds 5,744 bytes for the client, takes a frame
only while at least 2,800 of them are free, and drops it whole otherwise. The room of a frame is
free again after 0.02 to 0.25 s, as when the client's acknowledgements arrive over Wi-Fi.

--pauses stops everything for 0.1 to 0.2 s every 0.2 to 0.6 s, as Wi-Fi or a TCP retransmission
does. Nothing is lost. It needs --delay or --rate.

With --small-buffer or --pauses, the log of a closed connection tells how many frames went to the
client, how many of them it had been sent before, and how many the node dropped.

Only the Python standard library is used. Everything stays on 127.0.0.1.
"""

import argparse
import asyncio
import base64
import hashlib
import json
import random
import socket
import time

FLAG = 0x7E
ESC = 0x7D
ESC_MASK = 0x20

# Destination hash of the PLAIN destination "rnstransport.path.request".
_NAME_HASH = hashlib.sha256(b"rnstransport.path.request").digest()[:10]
PATH_REQUEST_HASH = hashlib.sha256(_NAME_HASH).digest()[:16]
# Destination hash of the PLAIN destination "rnstransport.tunnel.synthesize" (RNS 1.6.1+).
TUNNEL_SYNTHESIS_HASH = hashlib.sha256(hashlib.sha256(b"rnstransport.tunnel.synthesize").digest()[:10]).digest()[:16]


def hdlc(packet: bytes) -> bytes:
    """Frames one packet with HDLC, as RNS TCPInterface does."""
    escaped = packet.replace(bytes([ESC]), bytes([ESC, ESC ^ ESC_MASK])).replace(bytes([FLAG]), bytes([ESC, FLAG ^ ESC_MASK]))
    return bytes([FLAG]) + escaped + bytes([FLAG])


def load_replay(paths: str):
    """Reads stored announces, keyed by destination hash."""
    announces = {}
    for path in paths.split(","):
        with open(path) as handle:
            for entry in json.load(handle):
                raw = base64.b64decode(entry["announcePacket"])
                destination = base64.b64decode(entry["destination"])
                announces[destination] = raw
    return announces


def requested_destination(frame: bytes):
    """The destination a path request asks for, or None."""
    if len(frame) < 19 + 16 or (frame[0] >> 6) & 1:
        return None
    return frame[19:35]


def classify(frame: bytes) -> str:
    """Returns the kind of one de-framed packet."""
    if len(frame) == 0:
        return "keepalive"
    if len(frame) < 19:
        return "malformed"
    flags = frame[0]
    header_type = (flags >> 6) & 0x01
    destination_type = (flags >> 2) & 0x03
    packet_type = flags & 0x03
    offset = 2 + (16 if header_type == 1 else 0)
    if len(frame) < offset + 17:
        return "malformed"
    destination = frame[offset:offset + 16]
    context = frame[offset + 16]
    if packet_type == 1:
        return "announce"
    if packet_type == 2:
        return "link_request"
    if packet_type == 3:
        return "link_proof" if context == 0xFF else "proof"
    if destination == PATH_REQUEST_HASH:
        return "path_request"
    if destination == TUNNEL_SYNTHESIS_HASH:
        return "tunnel_synthesis"
    if destination_type == 3:
        return "link_data"
    return "data"


class Deframer:
    """Removes HDLC framing from a byte stream, as RNS TCPInterface does."""

    def __init__(self):
        self.buffer = bytearray()

    def feed(self, data: bytes):
        """Adds bytes and returns the complete frames found."""
        self.buffer.extend(data)
        frames = []
        while True:
            start = self.buffer.find(bytes([FLAG]))
            if start < 0:
                self.buffer.clear()
                break
            end = self.buffer.find(bytes([FLAG]), start + 1)
            if end < 0:
                del self.buffer[:start]
                break
            raw = bytes(self.buffer[start + 1:end])
            del self.buffer[:end]
            out = bytearray()
            escaped = False
            for byte in raw:
                if escaped:
                    out.append(byte ^ ESC_MASK)
                    escaped = False
                elif byte == ESC:
                    escaped = True
                else:
                    out.append(byte)
            frames.append(bytes(out))
        return frames


class DelayLine:
    """Writes chunks to a stream after a fixed delay and at a limited rate, in order."""

    def __init__(self, sink, delay, rate, pauses=False):
        self.next_pause = 0.0 if pauses else float("inf")
        self.sink = sink
        self.delay = delay
        self.rate = rate
        self.free_at = 0.0
        self.queued = 0

    async def send(self, data):
        """Passes a chunk on, now or later. Waits while too much is held back."""
        if not self.delay and not self.rate:
            self.sink.write(data)
            await self.sink.drain()
            return
        loop = asyncio.get_running_loop()
        start = max(loop.time(), self.free_at)
        if start >= self.next_pause:
            start += random.uniform(0.1, 0.2)
            self.next_pause = start + random.uniform(0.2, 0.6)
        self.free_at = start + (len(data) / self.rate if self.rate else 0)
        self.queued += len(data)
        loop.call_at(self.free_at + self.delay, self.write, data)
        limit = 65536 + int(self.rate * self.delay) if self.rate else 4 << 20
        while self.queued > limit:
            await asyncio.sleep(0.005)

    def write(self, data):
        """Writes a chunk whose time has come."""
        self.queued -= len(data)
        if not self.sink.is_closing():
            self.sink.write(data)


class SmallBuffer:
    """Decides which frames a node with a small send buffer passes on."""

    SIZE = 5744
    RESERVE = 2800

    def __init__(self):
        self.held = []
        self.dropped = 0

    def takes(self, frame):
        """Whether a frame finds room now. It then holds its bytes for a moment."""
        now = time.monotonic()
        self.held = [(until, size) for until, size in self.held if until > now]
        if self.SIZE - sum(size for _, size in self.held) < self.RESERVE:
            self.dropped += 1
            return False
        self.held.append((now + random.uniform(0.02, 0.25), len(frame)))
        return True


class Log:
    """Appends one JSON object per line, flushed at once."""

    def __init__(self, path: str, label: str):
        self.file = open(path, "a", buffering=1)
        self.label = label

    def write(self, **fields):
        """Writes one event with the current time."""
        fields["t"] = round(time.time(), 4)
        fields["label"] = self.label
        self.file.write(json.dumps(fields) + "\n")


async def main():
    """Parses the arguments and serves until killed."""
    parser = argparse.ArgumentParser()
    parser.add_argument("--label", required=True)
    parser.add_argument("--listen", type=int, required=True)
    parser.add_argument("--upstream", type=int)
    parser.add_argument("--close-after", type=float)
    parser.add_argument("--cut-after", type=float,
                        help="forwarding mode: the proxy closes each session after this many seconds, as a server that drops clients")
    parser.add_argument("--delay", type=float, default=0, help="forwarding mode: seconds each chunk is held back, in each direction")
    parser.add_argument("--rate", type=float, help="forwarding mode: bytes per second let through, in each direction")
    parser.add_argument("--max-frame", type=int, help="forwarding mode: drop frames longer than this many bytes")
    parser.add_argument("--break-frame", type=int, help="forwarding mode: close the session on a frame longer than this many bytes")
    parser.add_argument("--small-buffer", action="store_true", help="forwarding mode: drop frames to the client as a small radio node does")
    parser.add_argument("--pauses", action="store_true", help="forwarding mode: stop for 0.1 to 0.2 s now and then")
    parser.add_argument("--log", required=True)
    parser.add_argument("--replay")
    parser.add_argument("--replay-rate", type=float, default=5)
    args = parser.parse_args()
    replay = load_replay(args.replay) if args.replay else {}
    if (args.upstream is None) == (args.close_after is None):
        parser.error("give exactly one of --upstream and --close-after")
    log = Log(args.log, args.label)
    counter = {"n": 0}

    async def handle(reader, writer):
        counter["n"] += 1
        number = counter["n"]
        opened = time.time()
        log.write(ev="connect", conn=number)
        deframer = Deframer()
        totals = {"up": 0, "down": 0}

        def note_client_bytes(data):
            totals["up"] += len(data)
            for frame in deframer.feed(data):
                kind = classify(frame)
                log.write(ev="frame", conn=number, kind=kind, size=len(frame) + 2,
                          head=frame[:2].hex())
                if kind == "path_request" and replay:
                    wanted = requested_destination(frame)
                    if wanted in replay:
                        asyncio.get_running_loop().call_later(0.3, inject, replay[wanted], "path_response")

        if args.close_after is not None:
            # Accept, wait, close. Record what the client managed to send meanwhile.
            try:
                data = await asyncio.wait_for(reader.read(65536), timeout=args.close_after)
                if data:
                    note_client_bytes(data)
            except asyncio.TimeoutError:
                pass
            writer.close()
            log.write(ev="close", conn=number, by="server", duration=round(time.time() - opened, 4),
                      up=totals["up"], down=0)
            return

        def inject(raw, why):
            if writer.is_closing():
                return
            writer.write(hdlc(raw))
            log.write(ev="inject", conn=number, kind=why, size=len(raw) + 2)

        async def stream_announces():
            for raw in list(replay.values()):
                await asyncio.sleep(1 / max(0.01, args.replay_rate))
                if writer.is_closing():
                    return
                inject(raw, "announce")

        try:
            up_reader, up_writer = await asyncio.open_connection("127.0.0.1", args.upstream)
        except OSError as error:
            log.write(ev="upstream_failed", conn=number, error=str(error))
            writer.close()
            return

        ended = {"first": None}
        sent = {"frames": 0, "repeated": 0, "dropped": 0}
        seen = set()

        async def pump(source, sink, client_side):
            line = DelayLine(sink, args.delay, args.rate, args.pauses)
            small = SmallBuffer() if args.small_buffer and not client_side else None
            sieve = Deframer() if args.max_frame or args.break_frame or small or (args.pauses and not client_side) else None
            try:
                while True:
                    # With a rate, small chunks: each is held back for as long as it takes to pass.
                    data = await source.read(4096 if args.rate else 65536)
                    if not data:
                        break
                    if client_side:
                        note_client_bytes(data)
                    else:
                        totals["down"] += len(data)
                    if sieve:
                        frames = sieve.feed(data)
                        if args.break_frame and any(len(frame) > args.break_frame for frame in frames):
                            cut()
                            break
                        kept = [frame for frame in frames if not args.max_frame or len(frame) <= args.max_frame]
                        if small:
                            kept = [frame for frame in kept if frame and small.takes(frame)]
                            sent["dropped"] = small.dropped
                        if not client_side:
                            for frame in kept:
                                if not frame:
                                    # The deframer finds an empty frame between the flags of two frames.
                                    continue
                                digest = hashlib.sha256(frame).digest()
                                sent["frames"] += 1
                                sent["repeated"] += digest in seen
                                seen.add(digest)
                        data = b"".join(hdlc(frame) for frame in kept if frame)
                        if not data:
                            continue
                    await line.send(data)
            except (ConnectionError, OSError):
                pass
            finally:
                if ended["first"] is None:
                    ended["first"] = "client" if client_side else "server"
                try:
                    sink.close()
                except Exception:
                    pass

        def cut():
            if ended["first"] is None:
                ended["first"] = "proxy"
            for stream in (writer, up_writer):
                try:
                    stream.close()
                except Exception:
                    pass

        streamer = asyncio.ensure_future(stream_announces()) if replay else None
        cutter = asyncio.get_running_loop().call_later(args.cut_after, cut) if args.cut_after else None
        await asyncio.gather(pump(reader, up_writer, True), pump(up_reader, writer, False))
        if streamer:
            streamer.cancel()
        if cutter:
            cutter.cancel()
        # "by" is the side whose stream ended first: the client, the upstream server, or the proxy (--cut-after).
        log.write(ev="close", conn=number, by=ended["first"] or "either", duration=round(time.time() - opened, 4),
                  up=totals["up"], down=totals["down"], **sent)

    listener = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    listener.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    if args.rate:
        # Set before listening, so that the sockets of the clients inherit it.
        listener.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 65536)
    listener.bind(("127.0.0.1", args.listen))
    server = await asyncio.start_server(handle, sock=listener)
    log.write(ev="listening", port=args.listen,
              mode="forward" if args.upstream is not None else "close %.3f s" % args.close_after)
    async with server:
        await server.serve_forever()


if __name__ == "__main__":
    asyncio.run(main())
