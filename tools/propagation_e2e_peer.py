#!/usr/bin/env python3
# MagHop - Copyright (c) 2026 Valerio Gioia
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

"""End-to-end harness for offline delivery: a real LXMF propagation node
(`lxmd` from LXMF 1.3.2) and a Python LXMF peer (RNS 1.6.2), on the loopback
interface only.

Usage:

    python tools/propagation_e2e_peer.py node --port PORT --dir DIR
    python tools/propagation_e2e_peer.py peer --port PORT --dir DIR --identity FILE --node HASH

`node` writes a Reticulum configuration (transport enabled, no shared
instance, one TCPServerInterface on 127.0.0.1:PORT) and an lxmd configuration
(propagation node on, announced at start and every minute, propagation stamp
cost 13 with no flexibility, no auto-peering) into DIR, creates the node
identity, and runs `lxmd` (found next to this Python) as a child process. It
prints {"event": "ready", "node": <lxmf.propagation hash>} once the port
accepts connections, and stops lxmd on "quit" or at the end of its input.

`peer` runs its own Reticulum instance with one TCPClientInterface to
127.0.0.1:PORT and an LXMF router whose delivery identity is kept in FILE, so
a second run is the same recipient. Its outbound propagation node is HASH.

Both print one JSON object per line on stdout:

    {"event": "ready", ...}                    node: "node"; peer: "lxmf_hash", "public_key"
    {"event": "lxmf_received", "hash", "content_sha256", "content_length", "signature_validated", "method"}
    {"event": "lxmf_sending", "hash", "content_sha256", "method"}
    {"event": "lxmf_state", "hash", "state"}  (delivered, sent to the node, or failed)
    {"event": "sync_done", "state", "result"}
    {"event": "error", "message"}

and the peer reads one JSON command per line on stdin:

    {"cmd": "announce"}
    {"cmd": "send", "destination": hex, "content_length": n, "method": "direct" | "propagated"}
    {"cmd": "sync"}                            (downloads what the node holds for it)
    {"cmd": "quit"}

Message text is "text" data as in link_interop_peer.py: numbered lines,
truncated to the length.
"""

import argparse
import hashlib
import json
import os
import socket
import subprocess
import sys
import threading
import time

LOCK = threading.Lock()


def emit(event, **fields):
    """Prints one event as a JSON line."""
    fields["event"] = event
    with LOCK:
        sys.stdout.write(json.dumps(fields) + "\n")
        sys.stdout.flush()


def make_text(size):
    """Numbered lines truncated to `size` bytes, as the Swift test builds them."""
    out = bytearray()
    index = 0
    while len(out) < size:
        out += f"{index:05d} The quick brown fox jumps over the lazy dog on Reticulum.\n".encode()
        index += 1
    return bytes(out[:size]).decode()


def sha256(data):
    """Hexadecimal SHA-256."""
    return hashlib.sha256(data).hexdigest()


def write_rns_config(directory, interface):
    """Writes a Reticulum configuration with one loopback TCP interface."""
    os.makedirs(directory, exist_ok=True)
    with open(os.path.join(directory, "config"), "w") as config:
        config.write(
            "[reticulum]\n"
            f"  enable_transport = {'Yes' if 'Server' in interface else 'No'}\n"
            "  share_instance = No\n"
            "  panic_on_interface_error = No\n\n"
            "[logging]\n  loglevel = 2\n\n"
            "[interfaces]\n"
            f"{interface}"
        )


def run_node(args):
    """Runs lxmd as a propagation node until told to quit."""
    import RNS

    rns_dir = os.path.join(args.dir, "rns")
    lxmd_dir = os.path.join(args.dir, "lxmd")
    write_rns_config(
        rns_dir,
        "  [[Loopback server]]\n    type = TCPServerInterface\n    enabled = yes\n"
        f"    listen_ip = 127.0.0.1\n    listen_port = {args.port}\n",
    )
    os.makedirs(lxmd_dir, exist_ok=True)
    with open(os.path.join(lxmd_dir, "config"), "w") as config:
        config.write(
            "[propagation]\n"
            "enable_node = yes\n"
            "announce_interval = 1\n"
            "announce_at_start = yes\n"
            "autopeer = no\n"
            "propagation_stamp_cost_target = 13\n"
            "propagation_stamp_cost_flexibility = 0\n\n"
            "[lxmf]\n"
            "display_name = E2E Relay\n"
            "announce_at_start = no\n\n"
            "[logging]\n"
            "loglevel = 4\n"
        )
    identity_path = os.path.join(lxmd_dir, "identity")
    if os.path.isfile(identity_path):
        identity = RNS.Identity.from_file(identity_path)
    else:
        identity = RNS.Identity()
        identity.to_file(identity_path)
    node = RNS.Destination.hash_from_name_and_identity("lxmf.propagation", identity)

    lxmd = os.path.join(os.path.dirname(sys.executable), "lxmd")
    log = open(os.path.join(args.dir, "lxmd.log"), "w")
    child = subprocess.Popen(
        [lxmd, "--config", lxmd_dir, "--rnsconfig", rns_dir, "-v"], stdout=log, stderr=subprocess.STDOUT
    )
    deadline = time.time() + 30
    while time.time() < deadline:
        try:
            with socket.create_connection(("127.0.0.1", args.port), timeout=1):
                break
        except OSError:
            if child.poll() is not None:
                emit("error", message=f"lxmd exited with status {child.returncode}")
                return
            time.sleep(0.2)
    else:
        emit("error", message="lxmd did not open its port")
        child.terminate()
        return
    emit("ready", node=node.hex())
    try:
        for line in sys.stdin:
            if line.strip() and json.loads(line).get("cmd") == "quit":
                break
    finally:
        child.terminate()
        try:
            child.wait(timeout=10)
        except subprocess.TimeoutExpired:
            child.kill()


def run_peer(args):
    """Runs an LXMF peer and executes commands until told to quit."""
    import RNS
    import LXMF

    rns_dir = os.path.join(args.dir, "rns")
    write_rns_config(
        rns_dir,
        "  [[Loopback client]]\n    type = TCPClientInterface\n    enabled = yes\n"
        f"    target_host = 127.0.0.1\n    target_port = {args.port}\n",
    )
    RNS.Reticulum(configdir=rns_dir, loglevel=RNS.LOG_ERROR)

    if os.path.isfile(args.identity):
        identity = RNS.Identity.from_file(args.identity)
    else:
        identity = RNS.Identity()
        identity.to_file(args.identity)
    storage = os.path.join(args.dir, "lxmf")
    os.makedirs(storage, exist_ok=True)
    router = LXMF.LXMRouter(storagepath=storage)
    delivery = router.register_delivery_identity(identity, display_name="E2E peer")
    node = bytes.fromhex(args.node)
    router.set_outbound_propagation_node(node)
    RNS.Transport.request_path(node)

    methods = {
        LXMF.LXMessage.OPPORTUNISTIC: "opportunistic",
        LXMF.LXMessage.DIRECT: "direct",
        LXMF.LXMessage.PROPAGATED: "propagated",
    }

    def received(message):
        emit("lxmf_received", hash=message.hash.hex(), content_sha256=sha256(message.content),
             content_length=len(message.content), signature_validated=bool(message.signature_validated),
             method=methods.get(message.method, str(message.method)))

    router.register_delivery_callback(received)
    emit("ready", lxmf_hash=delivery.hash.hex(), public_key=identity.get_public_key().hex())

    def wait_for_path(destination, seconds=30):
        if RNS.Transport.has_path(destination):
            return True
        RNS.Transport.request_path(destination)
        deadline = time.time() + seconds
        while time.time() < deadline:
            if RNS.Transport.has_path(destination):
                return True
            time.sleep(0.2)
        return False

    def send(command):
        target = bytes.fromhex(command["destination"])
        if not wait_for_path(target) or RNS.Identity.recall(target) is None:
            emit("error", message=f"no path or identity for {command['destination']}")
            return
        recipient = RNS.Identity.recall(target)
        outbound = RNS.Destination(recipient, RNS.Destination.OUT, RNS.Destination.SINGLE, "lxmf", "delivery")
        content = make_text(int(command["content_length"]))
        method = LXMF.LXMessage.PROPAGATED if command.get("method") == "propagated" else LXMF.LXMessage.DIRECT
        if method == LXMF.LXMessage.PROPAGATED and not wait_for_path(node):
            emit("error", message="no path to the propagation node")
            return
        message = LXMF.LXMessage(outbound, delivery, content, "E2E", desired_method=method)
        message.register_delivery_callback(lambda m: emit("lxmf_state", hash=m.hash.hex(), state=m.state))
        message.register_failed_callback(lambda m: emit("lxmf_state", hash=m.hash.hex(), state=m.state))
        router.handle_outbound(message)
        emit("lxmf_sending", hash=message.hash.hex(), content_sha256=sha256(content.encode()),
             method=methods.get(method))

    def sync():
        if not wait_for_path(node):
            emit("error", message="no path to the propagation node")
            return
        router.request_messages_from_propagation_node(identity)
        deadline = time.time() + 120
        finished = (LXMF.LXMRouter.PR_COMPLETE, LXMF.LXMRouter.PR_FAILED, LXMF.LXMRouter.PR_NO_PATH,
                    LXMF.LXMRouter.PR_LINK_FAILED, LXMF.LXMRouter.PR_TRANSFER_FAILED,
                    LXMF.LXMRouter.PR_NO_IDENTITY_RCVD, LXMF.LXMRouter.PR_NO_ACCESS)
        while time.time() < deadline and router.propagation_transfer_state not in finished:
            time.sleep(0.2)
        # Let the delivery callbacks of the last batch run first.
        time.sleep(1)
        emit("sync_done", state=router.propagation_transfer_state,
             result=router.propagation_transfer_last_result)

    try:
        for line in sys.stdin:
            line = line.strip()
            if not line:
                continue
            try:
                command = json.loads(line)
                name = command.get("cmd")
                if name == "quit":
                    break
                elif name == "announce":
                    router.announce(delivery.hash)
                elif name == "send":
                    threading.Thread(target=send, args=(command,), daemon=True).start()
                elif name == "sync":
                    threading.Thread(target=sync, daemon=True).start()
                else:
                    emit("error", message=f"unknown command {name}")
            except Exception as error:  # Report and keep serving.
                emit("error", message=repr(error))
    finally:
        router.exit_handler()
        os._exit(0)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("role", choices=["node", "peer"])
    parser.add_argument("--port", type=int, required=True)
    parser.add_argument("--dir", required=True)
    parser.add_argument("--identity")
    parser.add_argument("--node")
    args = parser.parse_args()
    if args.role == "node":
        run_node(args)
    else:
        if not args.identity or not args.node:
            parser.error("peer needs --identity and --node")
        run_peer(args)


if __name__ == "__main__":
    main()
