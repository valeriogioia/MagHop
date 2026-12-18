#!/usr/bin/env python3
# MagHop - Copyright (c) 2026 Valerio Gioia
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

"""Reference client for the traffic measurements: RNS 1.6.2 and LXMF 1.3.2 in the same
situation as the app, so that `tools/netrate_report.py` can compare the two.

It connects one TCPClientInterface to 127.0.0.1:<port> (a `netrate_proxy.py` port), registers
an LXMF delivery destination, and then does what other LXMF clients do at start:
- announces once (other LXMF clients announce at start too);
- knows the two test propagation nodes, selects one, and asks it for messages;
- sends a message to a known but offline peer (DIRECT, trying propagation on failure);
- asks once for the path of an unknown destination (the "Luca" case).

With --sync-every it asks the node for messages again every that many seconds, as other LXMF
clients do with periodic sync. The private keys are the test keys of the Swift harness: test
material only.

Usage:
    python netrate_pyref.py --port 47101 --minutes 10 --dir /tmp/pyref [--sync-every 0] [--quiet]
"""

import argparse
import os
import time

import LXMF
import RNS

ENGINE_KEY = ("480132ca6ae138e63e12890bdfa99630d94361198ec8251cc2ee899a7b5ccf75"
              "c024fa2a07340015c9d829f3578ec37e5c6df359802b2291d9e4fd8347386d2e")
PEER_KEY = ("b8a5e6a6dc7fb5cb4288d906b96817e66e0f3beedf2753b0929629d371c8b25f"
            "dec06562e5cacf31baedd4cc49452c946943fdabccb97ca3f706ff3dba60b9af")
RELAY_KEYS = [
    "f0f7ce40bb4141336f8702228cac973ece1ad2bb6554aa67f8b13bc2907baba9"
    "e273819c40ed6b5ee59f9ac7fd7645850fce48ec37e74fe94f107e679171a608",
    "fa0249498c89bcfda6717ecf2368d76863ffb6026d7754a8c304fc8a965ca6e2"
    "88b6a085f282347e648fc384b3519e2decdc5befc0e441833c1d8a5d58f2af12",
]
UNKNOWN_DESTINATION = bytes([0x4C]) * 16


def write_config(directory, port):
    """Writes an RNS config with one TCP client interface to the local proxy."""
    os.makedirs(directory, exist_ok=True)
    with open(os.path.join(directory, "config"), "w") as handle:
        handle.write(f"""[reticulum]
  enable_transport = No
  share_instance = No
  panic_on_interface_error = No

[logging]
  loglevel = 4

[interfaces]
  [[Lab]]
    type = TCPClientInterface
    enabled = yes
    target_host = 127.0.0.1
    target_port = {port}
""")


def remember(identity, aspects):
    """Stores the public key of `identity` for a destination, as if its announce was heard."""
    destination_hash = RNS.Destination.hash(identity, *aspects)
    RNS.Identity.remember(os.urandom(32), destination_hash, identity.get_public_key(), None)
    return destination_hash


def main():
    """Runs the reference client for the given time."""
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, required=True)
    parser.add_argument("--minutes", type=float, default=10)
    parser.add_argument("--dir", required=True)
    parser.add_argument("--sync-every", type=float, default=0)
    parser.add_argument("--no-messages", action="store_true")
    args = parser.parse_args()

    config = os.path.join(args.dir, "rns")
    write_config(config, args.port)
    reticulum = RNS.Reticulum(configdir=config)
    identity = RNS.Identity.from_bytes(bytes.fromhex(ENGINE_KEY))
    router = LXMF.LXMRouter(identity=identity, storagepath=os.path.join(args.dir, "lxmf"))
    delivery = router.register_delivery_identity(identity, display_name="Netrate reference")
    time.sleep(2)
    print(f"[ref] {time.time():.3f} announce", flush=True)
    delivery.announce()

    relays = [remember(RNS.Identity.from_bytes(bytes.fromhex(key)), ["lxmf", "propagation"]) for key in RELAY_KEYS]
    router.set_outbound_propagation_node(relays[0])
    print(f"[ref] {time.time():.3f} sync with {relays[0].hex()}", flush=True)
    router.request_messages_from_propagation_node(identity)

    if not args.no_messages:
        peer = RNS.Identity.from_bytes(bytes.fromhex(PEER_KEY))
        peer_hash = remember(peer, ["lxmf", "delivery"])
        destination = RNS.Destination(peer, RNS.Destination.OUT, RNS.Destination.SINGLE, "lxmf", "delivery")
        message = LXMF.LXMessage(destination, delivery, "Hello peer", desired_method=LXMF.LXMessage.DIRECT)
        message.try_propagation_on_fail = True
        router.handle_outbound(message)
        print(f"[ref] {time.time():.3f} message to {peer_hash.hex()}", flush=True)
        RNS.Transport.request_path(UNKNOWN_DESTINATION)
        print(f"[ref] {time.time():.3f} path request for the unknown destination", flush=True)

    end = time.time() + args.minutes * 60
    next_sync = time.time() + args.sync_every if args.sync_every > 0 else None
    while time.time() < end:
        time.sleep(1)
        if next_sync and time.time() >= next_sync:
            next_sync += args.sync_every
            print(f"[ref] {time.time():.3f} sync again", flush=True)
            router.request_messages_from_propagation_node(identity)
    print(f"[ref] {time.time():.3f} done; propagation transfer state {router.propagation_transfer_state}", flush=True)
    RNS.exit()


if __name__ == "__main__":
    main()
