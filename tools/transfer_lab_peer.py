#!/usr/bin/env python3
# MagHop - Copyright (c) 2026 Valerio Gioia
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

"""The other end of `netrate transfer`: a reference LXMF node (RNS 1.6.2, LXMF 1.3.2) that
takes, stores and sends large messages, and records every round of a resource transfer.

It connects to the local rnsd of `tools/netrate_lab.sh` on 127.0.0.1:<port> and plays one role:
- `relay`: a propagation node that accepts messages of 25 MB;
- `recipient`: a contact that accepts messages of 25 MB directly;
- `chat`: a contact that sends the harness a short message every --every seconds and prints how
  long its proof took. It proves the short messages of the harness (`netrate transfer --texts`).

With --send SIZE it also holds (relay) or sends (recipient) one message of SIZE random bytes
for the identity of the traffic harness, so that the download can be measured. The recipient
sends it when it hears the harness announce.

A JSON Lines log gets one event per part request: the time, the direction, the segment, the
part size, the window and the parts asked for. At the end of every segment it prints the
number of rounds and their median duration.

The private keys are the test keys of the harness: test material only.

Usage:
    tools/.venv/bin/python tools/transfer_lab_peer.py relay --port 47100 --dir /tmp/relay --log relay.jsonl
"""

import argparse
import json
import os
import statistics
import sys
import threading
import time

import LXMF
import RNS
import RNS.vendor.umsgpack as msgpack
from RNS.Stamps import store_destination_stamp

ENGINE_KEY = ("480132ca6ae138e63e12890bdfa99630d94361198ec8251cc2ee899a7b5ccf75"
              "c024fa2a07340015c9d829f3578ec37e5c6df359802b2291d9e4fd8347386d2e")
RECIPIENT_KEY = ("b8a5e6a6dc7fb5cb4288d906b96817e66e0f3beedf2753b0929629d371c8b25f"
                 "dec06562e5cacf31baedd4cc49452c946943fdabccb97ca3f706ff3dba60b9af")
RECIPIENT_STAMP = "96d99f1c3d3d00050000002fd978"
RELAY_KEY = ("f0f7ce40bb4141336f8702228cac973ece1ad2bb6554aa67f8b13bc2907baba9"
             "e273819c40ed6b5ee59f9ac7fd7645850fce48ec37e74fe94f107e679171a608")
RELAY_STAMP = "750ec90f47a60200000000107218"
CHAT_KEY = ("d86a3a31420f06c1e3f812da71702dea6a7533c905bda637c506d9357e423e75"
            "a5fee4886075135242819b78469ef639b78cf836ff1b765b47d286629d56dbb8")
CHAT_STAMP = "5f9ea8c9319e60645f873bed101a"
LIMIT_KB = 26_000


class RoundLog:
    """Writes one event per part request and sums up every segment."""

    def __init__(self, path):
        self.file = open(path, "a", buffering=1)
        self.lock = threading.Lock()
        self.last = {}
        self.rounds = {}

    def note(self, resource, direction, asked):
        """Records a part request of `resource`."""
        now = time.time()
        with self.lock:
            previous = self.last.get(resource.hash)
            self.last[resource.hash] = now
            if previous is not None:
                self.rounds.setdefault(resource.hash, []).append(now - previous)
            self.file.write(json.dumps({
                "t": round(now, 4), "dir": direction, "segment": resource.segment_index, "sdu": resource.sdu,
                "parts": resource.total_parts if direction == "in" else len(resource.parts),
                "window": getattr(resource, "window", None), "asked": asked,
            }) + "\n")

    def close(self, resource, direction):
        """Prints the summary of a finished segment."""
        with self.lock:
            rounds = self.rounds.pop(resource.hash, [])
            self.last.pop(resource.hash, None)
        if rounds:
            print(f"[peer] {time.time():.3f} {direction} segment {resource.segment_index}/{resource.total_segments}"
                  f" sdu {resource.sdu}: {len(rounds) + 1} rounds, median {statistics.median(rounds) * 1000:.0f} ms,"
                  f" longest {max(rounds) * 1000:.0f} ms, {sum(rounds):.1f} s", flush=True)


def watch_resources(log):
    """Wraps the reference's Resource, so that every part request is recorded."""
    request_next = RNS.Resource.request_next
    request = RNS.Resource.request
    assemble = RNS.Resource.assemble
    validate_proof = RNS.Resource.validate_proof

    def logged_request_next(self):
        request_next(self)
        log.note(self, "in", self.outstanding_parts)

    def logged_request(self, request_data):
        log.note(self, "out", (len(request_data) - 33) // 4)
        request(self, request_data)

    def logged_assemble(self):
        log.close(self, "in")
        assemble(self)

    def logged_validate_proof(self, proof_data):
        log.close(self, "out")
        validate_proof(self, proof_data)

    RNS.Resource.request_next = logged_request_next
    RNS.Resource.request = logged_request
    RNS.Resource.assemble = logged_assemble
    RNS.Resource.validate_proof = logged_validate_proof


def write_config(directory, port, discovery, fixed_mtu, second_port):
    """Writes an RNS config with a TCP client interface to each local rnsd."""
    os.makedirs(directory, exist_ok=True)
    with open(os.path.join(directory, "config"), "w") as handle:
        handle.write(f"""[reticulum]
  enable_transport = No
  share_instance = No
  panic_on_interface_error = No
  link_mtu_discovery = {"Yes" if discovery else "No"}

[logging]
  loglevel = 4

[interfaces]
  [[Lab]]
    type = TCPClientInterface
    enabled = yes
    target_host = 127.0.0.1
    target_port = {port}
""" + (f"    fixed_mtu = {fixed_mtu}\n" if fixed_mtu else "") + (f"""  [[Lab 2]]
    type = TCPClientInterface
    enabled = yes
    target_host = 127.0.0.1
    target_port = {second_port}
""" if second_port else ""))


def make_message(destination, source, size, method):
    """A message with one file of `size` random bytes, which do not compress."""
    message = LXMF.LXMessage(destination, source, "Lab file", desired_method=method)
    message.set_fields({LXMF.FIELD_FILE_ATTACHMENTS: [["lab.bin", os.urandom(size)]]})
    return message


def send_texts(router, engine, engine_hash, source, every):
    """Sends the harness one short opportunistic message every `every` seconds."""
    while RNS.Identity.recall(engine_hash) is None or not RNS.Transport.has_path(engine_hash):
        time.sleep(0.2)
    destination = RNS.Destination(engine, RNS.Destination.OUT, RNS.Destination.SINGLE, "lxmf", "delivery")
    number = 0
    while True:
        number += 1
        message = LXMF.LXMessage(destination, source, f"Text {number}", desired_method=LXMF.LXMessage.OPPORTUNISTIC)
        sent = time.time()

        def delivered(_, number=number, sent=sent):
            print(f"[peer] {time.time():.3f} TEXT {number} to the harness proved after {time.time() - sent:.2f} s", flush=True)

        message.register_delivery_callback(delivered)
        print(f"[peer] {sent:.3f} TEXT {number} sent", flush=True)
        router.handle_outbound(message)
        time.sleep(every)


def main():
    """Runs one role until killed."""
    parser = argparse.ArgumentParser()
    parser.add_argument("role", choices=["relay", "recipient", "chat"])
    parser.add_argument("--port", type=int, required=True)
    parser.add_argument("--second-port", type=int, help="also connect to the rnsd on this port")
    parser.add_argument("--dir", required=True)
    parser.add_argument("--log", required=True)
    parser.add_argument("--send", type=int, default=0)
    parser.add_argument("--every", type=float, default=5, help="seconds between two short messages of `chat`")
    parser.add_argument("--no-discovery", action="store_true", help="turn link MTU discovery off, as a node may")
    parser.add_argument("--fixed-mtu", type=int, help="fixed MTU of the interface, to see it clamp the links")
    args = parser.parse_args()

    config = os.path.join(args.dir, "rns")
    write_config(config, args.port, not args.no_discovery, args.fixed_mtu, args.second_port)
    RNS.Reticulum(configdir=config)
    watch_resources(RoundLog(args.log))

    engine = RNS.Identity.from_bytes(bytes.fromhex(ENGINE_KEY))
    engine_hash = RNS.Destination.hash(engine, "lxmf", "delivery")
    recipient = RNS.Identity.from_bytes(bytes.fromhex(RECIPIENT_KEY))
    relay = RNS.Identity.from_bytes(bytes.fromhex(RELAY_KEY))
    store_destination_stamp(RNS.Destination.hash(recipient, "lxmf", "delivery"), bytes.fromhex(RECIPIENT_STAMP), 25)
    store_destination_stamp(RNS.Destination.hash(relay, "lxmf", "propagation"), bytes.fromhex(RELAY_STAMP), 25)

    chat = RNS.Identity.from_bytes(bytes.fromhex(CHAT_KEY))
    store_destination_stamp(RNS.Destination.hash(chat, "lxmf", "delivery"), bytes.fromhex(CHAT_STAMP), 25)

    identity = {"relay": relay, "recipient": recipient, "chat": chat}[args.role]
    router = LXMF.LXMRouter(
        identity=identity, storagepath=os.path.join(args.dir, "lxmf"), autopeer=False,
        propagation_limit=LIMIT_KB, sync_limit=LIMIT_KB, delivery_limit=LIMIT_KB,
    )

    def received(message):
        print(f"[peer] {time.time():.3f} RECEIVED {message.hash.hex()} files"
              f" {[len(entry[1]) for entry in message.fields.get(LXMF.FIELD_FILE_ATTACHMENTS, [])]}"
              f" signature {message.signature_validated}", flush=True)

    if args.role == "relay":
        router.enable_propagation()
        if args.send:
            # A message that somebody left here for the harness, stored as after a deposit.
            RNS.Identity.remember(os.urandom(32), engine_hash, engine.get_public_key(), None)
            outbound = RNS.Destination(engine, RNS.Destination.OUT, RNS.Destination.SINGLE, "lxmf", "delivery")
            source = RNS.Destination(recipient, RNS.Destination.IN, RNS.Destination.SINGLE, "lxmf", "delivery")
            message = make_message(outbound, source, args.send, LXMF.LXMessage.PROPAGATED)
            message.pack()
            container = msgpack.unpackb(message.propagation_packed)
            router.lxmf_propagation(container[1][0], stamp_value=20, stamp_data=os.urandom(32))
            print(f"[peer] {time.time():.3f} holds a message of {args.send} B for {engine_hash.hex()}", flush=True)
        announce = router.announce_propagation_node
    else:
        delivery = router.register_delivery_identity(identity, display_name=f"Lab {args.role}")
        router.register_delivery_callback(received)
        if args.send:
            def send():
                while RNS.Identity.recall(engine_hash) is None or not RNS.Transport.has_path(engine_hash):
                    time.sleep(0.5)
                outbound = RNS.Destination(engine, RNS.Destination.OUT, RNS.Destination.SINGLE, "lxmf", "delivery")
                print(f"[peer] {time.time():.3f} sending {args.send} B to {engine_hash.hex()}", flush=True)
                router.handle_outbound(make_message(outbound, delivery, args.send, LXMF.LXMessage.DIRECT))
            threading.Thread(target=send, daemon=True).start()

        if args.role == "chat":
            threading.Thread(target=send_texts, args=(router, engine, engine_hash, delivery, args.every), daemon=True).start()

        def announce():
            router.announce(delivery.hash)

    print(f"[peer] {time.time():.3f} {args.role} up", flush=True)
    while True:
        announce()
        time.sleep(30)


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        sys.exit(0)
