#!/usr/bin/env python3
# MagHop - Copyright (c) 2026 Valerio Gioia
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

"""A Python LXMF peer (RNS 1.6.2, LXMF 1.3.2) for loopback tests of the
messaging engine, for example against `messengerctl` through a temporary rnsd.

Usage:

    tools/.venv/bin/python tools/lxmf_test_peer.py --rnsconfig DIR --storage DIR \
        --commands FILE [--name NAME]

It starts its own Reticulum instance from the configuration directory
(typically one TCPClientInterface to a local rnsd), registers an LXMF delivery
identity (with ratchets, as LXMF does by default), announces it, and prints one
line per event: RECEIVED (with the delivery method and whether the signature
was validated), DELIVERED, FAILED.

It reads commands appended to the commands file, one per line:

    announce
    send direct <destination hash> <text>
    send opportunistic <destination hash> <text>
    sendfile <destination hash> <path>     (DIRECT, FIELD_FILE_ATTACHMENTS)
    sendimage <destination hash> <path>    (DIRECT, FIELD_IMAGE, format from the extension)
    quit

RECEIVED lines list the attachment fields: image format, size and the first
8 bytes of its SHA-256, each file's name, size and hash, and the audio mode.

THIS TOOL TRANSMITS on the interfaces of its configuration. Use it only with a
local test node.
"""

import argparse
import hashlib
import os
import sys
import time

import RNS
import LXMF


def emit(line):
    """Prints one line at once."""
    print(time.strftime("%H:%M:%S") + " " + line, flush=True)


def short_hash(data):
    """The first 8 bytes of the SHA-256 of data, in hexadecimal."""
    return hashlib.sha256(data).hexdigest()[:16]


def describe_attachments(fields):
    """The attachment fields of a received message, as other LXMF clients read them."""
    out = ""
    if LXMF.FIELD_IMAGE in fields:
        fmt, data = fields[LXMF.FIELD_IMAGE][0], fields[LXMF.FIELD_IMAGE][1]
        out += f" image={fmt}:{len(data)}B:sha256={short_hash(data)}"
    for name, data in fields.get(LXMF.FIELD_FILE_ATTACHMENTS, []):
        out += f" file={name!r}:{len(data)}B:sha256={short_hash(data)}"
    if LXMF.FIELD_AUDIO in fields:
        mode, data = fields[LXMF.FIELD_AUDIO][0], fields[LXMF.FIELD_AUDIO][1]
        out += f" audio=mode{mode}:{len(data)}B"
    return out


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--rnsconfig", required=True)
    parser.add_argument("--storage", required=True)
    parser.add_argument("--commands", required=True)
    parser.add_argument("--name", default="Python peer")
    args = parser.parse_args()

    RNS.Reticulum(configdir=args.rnsconfig, loglevel=RNS.LOG_NOTICE)
    os.makedirs(args.storage, exist_ok=True)
    identity_path = os.path.join(args.storage, "identity")
    if os.path.isfile(identity_path):
        identity = RNS.Identity.from_file(identity_path)
    else:
        identity = RNS.Identity()
        identity.to_file(identity_path)

    router = LXMF.LXMRouter(storagepath=args.storage)
    destination = router.register_delivery_identity(identity, display_name=args.name)
    methods = {LXMF.LXMessage.OPPORTUNISTIC: "OPPORTUNISTIC", LXMF.LXMessage.DIRECT: "DIRECT"}

    def delivered(message):
        method = methods.get(message.method, str(message.method))
        emit(f"RECEIVED method={method} from={RNS.hexrep(message.source_hash, delimit=False)}"
             f" signature_validated={message.signature_validated} hash={RNS.hexrep(message.hash, delimit=False)}"
             f" content={message.content_as_string()!r}{describe_attachments(message.fields)}")

    router.register_delivery_callback(delivered)
    emit(f"PEER lxmf.delivery={RNS.hexrep(destination.hash, delimit=False)}"
         f" ratchets={'on' if destination.ratchets is not None else 'off'}")
    # Announce once the interfaces are up, or the announce goes nowhere.
    deadline = time.time() + 15
    while time.time() < deadline and not all(interface.online for interface in RNS.Transport.interfaces):
        time.sleep(0.1)
    time.sleep(0.5)
    router.announce(destination.hash)
    emit("ANNOUNCED")

    def send(method_name, destination_hex, text, fields=None):
        target = bytes.fromhex(destination_hex)
        if not RNS.Transport.has_path(target):
            RNS.Transport.request_path(target)
            deadline = time.time() + 15
            while not RNS.Transport.has_path(target) and time.time() < deadline:
                time.sleep(0.1)
        recipient_identity = RNS.Identity.recall(target)
        if recipient_identity is None:
            emit(f"SEND FAILED: no identity known for {destination_hex}")
            return
        outbound = RNS.Destination(recipient_identity, RNS.Destination.OUT, RNS.Destination.SINGLE, "lxmf", "delivery")
        method = LXMF.LXMessage.DIRECT if method_name == "direct" else LXMF.LXMessage.OPPORTUNISTIC
        message = LXMF.LXMessage(outbound, destination, text, "", fields=fields, desired_method=method)
        started = time.time()

        def on_delivered(m):
            emit(f"DELIVERED method={methods.get(m.method, m.method)} hash={RNS.hexrep(m.hash, delimit=False)}"
                 f" after {time.time() - started:.2f} s")

        def on_failed(m):
            emit(f"FAILED hash={RNS.hexrep(m.hash, delimit=False)} state={m.state}")

        message.register_delivery_callback(on_delivered)
        message.register_failed_callback(on_failed)
        router.handle_outbound(message)
        emit(f"SENDING method={method_name} to={destination_hex} hash={RNS.hexrep(message.hash, delimit=False)}")

    position = 0
    while True:
        time.sleep(0.2)
        if not os.path.isfile(args.commands):
            continue
        with open(args.commands, "r") as commands:
            commands.seek(position)
            lines = commands.readlines()
            position = commands.tell()
        for line in lines:
            parts = line.strip().split(" ", 3)
            if not parts or not parts[0]:
                continue
            if parts[0] == "quit":
                emit("QUIT")
                os._exit(0)
            elif parts[0] == "announce":
                router.announce(destination.hash)
                emit("ANNOUNCED")
            elif parts[0] in ("sendfile", "sendimage") and len(parts) >= 3:
                path = line.strip().split(" ", 2)[2]
                with open(path, "rb") as source:
                    data = source.read()
                name = os.path.basename(path)
                if parts[0] == "sendimage":
                    fields = {LXMF.FIELD_IMAGE: [os.path.splitext(name)[1].lstrip(".").lower() or "jpg", data]}
                else:
                    fields = {LXMF.FIELD_FILE_ATTACHMENTS: [[name, data]]}
                emit(f"ATTACHING {name} {len(data)}B sha256={short_hash(data)}")
                send("direct", parts[1], f"Python {parts[0]}", fields)
            elif parts[0] == "send" and len(parts) == 4:
                send(parts[1], parts[2], parts[3])
            else:
                emit(f"UNKNOWN COMMAND {line.strip()!r}")


if __name__ == "__main__":
    main()
