#!/usr/bin/env python3
# MagHop - Copyright (c) 2026 Valerio Gioia
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

"""Two RNode radios that hear each other, without hardware.

Usage:

    python3 tools/radio_lab.py [--port 17633] [--other-port 7633] [--loss PERCENT] [--seed N]

Each port takes one program that talks to a radio over TCP, such as MagHop or
the RNodeInterface of the Python reference with `port = tcp://127.0.0.1` (which
always uses port 7633). It listens on this machine only and transmits nothing.

What it reproduces: the answers of the firmware to the settings, the airtime of
every packet by Semtech's formula, half duplex (a radio that sends hears
nothing), the wait for a free channel with a random pause, collisions, lost
LoRa frames (a packet over 254 bytes is two of them, and both must arrive), the
airtime limit of an hour, and the reports of signal and channel use. What it
does not: distance, fading, clock drift, the exact pauses of the firmware, and
Bluetooth.

It prints one JSON line for each packet: when it went, from which side, its
length, its airtime, and whether it was heard.
"""

import argparse
import asyncio
import json
import math
import random
import time

FEND, FESC, TFEND, TFESC = 0xC0, 0xDB, 0xDC, 0xDD
LORA_FRAME = 254
QUEUE_BYTES = 6144
HOUR = 3600.0


def frame(command, value):
    """One KISS frame of the radio."""
    body = bytes(value).replace(b"\xdb", b"\xdb\xdd").replace(b"\xc0", b"\xdb\xdc")
    return bytes([FEND, command]) + body + bytes([FEND])


def lora_airtime(length, factor, bandwidth, coding, preamble):
    """Seconds of one LoRa frame of `length` bytes with a header and a checksum."""
    symbol = 2 ** factor / bandwidth
    slow = symbol > 0.0165
    bits = 8 * length - 4 * factor + 28 + 16
    blocks = max(math.ceil(bits / (4 * (factor - (2 if slow else 0)))), 0)
    return (preamble + 4.25 + 8 + blocks * coding) * symbol


class Air:
    """The channel that both radios share."""

    def __init__(self, loss):
        self.loss = loss
        self.sending = []
        self.boards = []
        self.start = time.monotonic()

    def is_busy(self, now, symbol):
        """Whether a radio hears somebody: it takes some symbols of the preamble to notice."""
        return any(sent["start"] + 5 * symbol <= now < sent["end"] for sent in self.sending)

    async def send(self, board, packet):
        """Transmits one packet, and lets the other radio hear it if nothing went wrong."""
        now = time.monotonic()
        lengths = [min(len(packet), LORA_FRAME)] + ([len(packet) - LORA_FRAME] if len(packet) > LORA_FRAME else [])
        airtime = sum(board.airtime(length + 1) for length in lengths)
        sent = {"board": board, "start": now, "end": now + airtime}
        self.sending.append(sent)
        await asyncio.sleep(airtime)
        other = next(item for item in self.boards if item is not board)
        if any(item is not sent and item["start"] < sent["end"] and item["end"] > sent["start"] for item in self.sending):
            fate = "collision"
        elif not other.is_on or other.channel != board.channel:
            fate = "nobody"
        elif any(random.random() < self.loss for _ in lengths):
            fate = "lost"
        else:
            fate = "heard"
            other.hear(packet)
        print(json.dumps({
            "at": round(now - self.start, 2), "from": board.name, "length": len(packet), "airtime": round(airtime, 3), "fate": fate,
        }), flush=True)
        self.sending = [item for item in self.sending if item["end"] > now - 60]
        return airtime


class Board:
    """One radio, with the program that is connected to it."""

    def __init__(self, name, air):
        self.name = name
        self.air = air
        self.writer = None
        self.reset()
        air.boards.append(self)

    def reset(self):
        """The state after switching on."""
        self.is_on = False
        self.frequency = self.bandwidth = 0
        self.power = self.factor = 0
        self.coding = 5
        self.limits = {0x0B: 0, 0x0C: 0}
        self.queue = []
        self.spent = []

    @property
    def channel(self):
        """What two radios must share to hear each other."""
        return (self.frequency, self.bandwidth, self.factor)

    @property
    def symbol(self):
        """Seconds of one symbol."""
        return 2 ** self.factor / self.bandwidth

    @property
    def preamble(self):
        """Symbols of the preamble: 24 ms, or 6 ms for fast settings, and 18 at least."""
        rate = self.factor * 4 / self.coding / self.symbol
        return max(18, math.ceil((0.006 if rate > 30000 else 0.024) / self.symbol))

    def airtime(self, length):
        """Seconds of one LoRa frame with the settings of this radio."""
        return lora_airtime(length, self.factor, self.bandwidth, self.coding, self.preamble)

    def share(self, seconds):
        """The part of the last `seconds` in which this radio sent."""
        now = time.monotonic()
        return sum(airtime for at, airtime in self.spent if now - at < seconds) / seconds

    def tell(self, command, value):
        """Writes a frame to the program."""
        if self.writer:
            self.writer.write(frame(command, value))

    def hear(self, packet):
        """Hands a packet to the program, after the reports about its signal."""
        self.tell(0x23, [157 - 90])
        self.tell(0x24, [24])
        self.tell(0x00, packet)

    def take(self, command, value):
        """Answers one command as the firmware does."""
        if command == 0x00:
            if self.is_on and sum(map(len, self.queue)) + len(value) <= QUEUE_BYTES:
                self.queue.append(bytes(value))
        elif command == 0x01 and len(value) == 4:
            self.frequency = int.from_bytes(value, "big")
            self.tell(command, value)
        elif command == 0x02 and len(value) == 4:
            self.bandwidth = int.from_bytes(value, "big")
            self.tell(command, value)
        elif command == 0x03:
            self.power = value[0]
            self.tell(command, value)
        elif command == 0x04:
            self.factor = value[0]
            self.tell(command, value)
        elif command == 0x05:
            self.coding = value[0]
            self.tell(command, value)
        elif command == 0x06:
            if value[0] in (0, 1):
                self.is_on = value[0] == 1
            self.tell(command, [int(self.is_on)])
            if self.is_on:
                self.tell_parameters()
        elif command in self.limits and len(value) == 2:
            self.limits[command] = int.from_bytes(value, "big")
            self.tell(command, value)
        elif command == 0x08 and value[:1] == b"\x73":
            self.tell(command, [0x46])
        elif command == 0x0F:
            self.tell(command, [1])
        elif command == 0x47:
            self.tell(command, [0x3F])
        elif command == 0x48:
            self.tell(command, [0x80])
        elif command == 0x49:
            self.tell(command, [0x81])
        elif command == 0x50:
            self.tell(command, [1, 86])

    def tell_parameters(self):
        """Reports the symbol time, symbol rate, preamble and pauses."""
        slot = max(24, round(12 * self.symbol * 1000))
        values = [
            round(self.symbol * 1e6), round(1 / self.symbol), self.preamble, round(self.preamble * self.symbol * 1000), slot, 2 * slot,
        ]
        self.tell(0x26, b"".join(min(value, 65535).to_bytes(2, "big") for value in values))

    def tell_use(self):
        """Reports how much this radio sent and heard lately."""
        shares = [self.share(15), self.share(HOUR), min(1, self.share(15) * 1.1), self.share(HOUR)]
        self.tell(0x25, b"".join(round(share * 10000).to_bytes(2, "big") for share in shares) + bytes([57, 50, 0xFF]))

    async def transmit(self):
        """Sends what waits, one packet after the other."""
        while True:
            await asyncio.sleep(0.005)
            if not (self.is_on and self.queue):
                continue
            limit = self.limits[0x0C]
            if limit and self.share(HOUR) * 10000 >= limit:
                continue
            slot = max(0.024, 12 * self.symbol)
            pause = 2 * slot + random.randint(0, 14) * slot
            free_since = time.monotonic()
            while time.monotonic() - free_since < pause:
                await asyncio.sleep(0.005)
                if self.air.is_busy(time.monotonic(), self.symbol):
                    free_since = time.monotonic()
            if not (self.is_on and self.queue):
                continue
            airtime = await self.air.send(self, self.queue.pop(0))
            self.spent.append((time.monotonic(), airtime))

    async def report(self):
        """Reports the use of the channel about once a second."""
        while True:
            await asyncio.sleep(1)
            if self.is_on:
                self.tell_use()

    async def serve(self, reader, writer):
        """Reads the frames of one program until it leaves."""
        if self.writer:
            writer.close()
            return
        self.reset()
        self.writer = writer
        value, is_inside, is_escaped = bytearray(), False, False
        try:
            while True:
                data = await reader.read(4096)
                if not data:
                    break
                for byte in data:
                    if byte == FEND:
                        if is_inside and len(value) > 1:
                            self.take(value[0], bytes(value[1:]))
                        value, is_inside, is_escaped = bytearray(), True, False
                    elif is_escaped:
                        value.append({TFEND: FEND, TFESC: FESC}.get(byte, byte))
                        is_escaped = False
                    elif byte == FESC:
                        is_escaped = True
                    else:
                        value.append(byte)
        except (ConnectionError, OSError):
            pass
        self.writer = None
        self.is_on = False
        writer.close()


async def main():
    """Starts both radios."""
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, default=17633)
    parser.add_argument("--other-port", type=int, default=7633)
    parser.add_argument("--loss", type=float, default=0, help="LoRa frames lost, in percent")
    parser.add_argument("--seed", type=int)
    args = parser.parse_args()
    random.seed(args.seed)
    air = Air(args.loss / 100)
    boards = [Board("first", air), Board("second", air)]
    for board, port in zip(boards, (args.port, args.other_port)):
        await asyncio.start_server(board.serve, "127.0.0.1", port)
    print(json.dumps({"ready": [args.port, args.other_port]}), flush=True)
    await asyncio.gather(*(job for board in boards for job in (board.transmit(), board.report())))


if __name__ == "__main__":
    asyncio.run(main())
