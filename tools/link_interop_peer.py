#!/usr/bin/env python3
# MagHop - Copyright (c) 2026 Valerio Gioia
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

"""A Python Reticulum peer (RNS 1.6.2, LXMF 1.3.2) for the interoperability
tests of links, requests, resources, and LXMF DIRECT delivery in RNSKit.

Usage:

    tools/.venv/bin/python tools/link_interop_peer.py --port PORT [--rnsd]

It starts its own Reticulum instance in a temporary directory, without a
shared instance, with one TCPServerInterface listening on 127.0.0.1:PORT and
nothing else, so it can only talk to the test that connects to it. With
--rnsd it instead starts a private `rnsd` (found next to this Python) with
transport enabled and one TCPServerInterface on 127.0.0.1:PORT, and connects
to it with a TCPClientInterface, so the test reaches the peer through a
transport node. Announces through the rnsd must carry a destination stamp;
the rnsd is configured to require a low cost ([stamps] destination_cost),
and the peer stamps for it, so the stamp takes milliseconds. It registers:

- a destination "rnskit.interop" (with the link cost of LXMF delivery), whose
  links accept every resource and answer two requests: "/echo" returns the
  request data, "/big" returns {"size": n, "kind": "random" | "text"} bytes;
- an LXMF router with a delivery identity.

It prints one JSON object per line on stdout:

    {"event": "ready", "destination_hash", "public_key", "lxmf_hash", "lxmf_public_key"}
    {"event": "link_established", "link_id"}
    {"event": "link_closed", "link_id"}
    {"event": "packet", "link_id", "sha256", "size"}
    {"event": "request", "path", "sha256", "size"}       (the response it sends)
    {"event": "resource_received", "sha256", "size", "metadata", "segments", "seconds"}
    {"event": "resource_sending", "sha256", "size"}
    {"event": "resource_sent", "sha256", "status", "segments", "seconds"}
    {"event": "announced_destination"}
    {"event": "lxmf_received", "hash", "content_sha256", "content_length", "signature_validated", "method"}
    {"event": "lxmf_delivered", "hash"} / {"event": "lxmf_failed", "hash", "state"}
    {"event": "error", "message"}

and reads one JSON command per line on stdin:

    {"cmd": "send_resource", "size": n, "kind": "random" | "text"}  (on the last link to rnskit.interop)
    {"cmd": "send_lxmf", "destination": hex, "content_length": n}   (DIRECT)
    {"cmd": "announce"}                                             (the LXMF delivery destination)
    {"cmd": "announce_destination"}                                 (the rnskit.interop destination)
    {"cmd": "quit"}

The data it makes is the same as the tests make: "random" is
SHA-256("interop:<size>:<counter>") concatenated, "text" is numbered lines.
"""

import argparse
import hashlib
import json
import os
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import threading
import time

import RNS
import LXMF
import RNS.vendor.umsgpack as umsgpack

LOCK = threading.Lock()
# Announce stamp cost the private rnsd requires, and the peer stamps its announces for.
ANNOUNCE_STAMP_COST = 8


def emit(event, **fields):
    """Prints one event as a JSON line."""
    fields["event"] = event
    with LOCK:
        sys.stdout.write(json.dumps(fields) + "\n")
        sys.stdout.flush()


def make_data(size, kind):
    """The test data of a size and kind, as the Swift tests build it."""
    if kind == "text":
        out = bytearray()
        index = 0
        while len(out) < size:
            out += f"{index:05d} The quick brown fox jumps over the lazy dog on Reticulum.\n".encode()
            index += 1
        return bytes(out[:size])
    out = bytearray()
    counter = 0
    while len(out) < size:
        out += hashlib.sha256(f"interop:{size}:{counter}".encode()).digest()
        counter += 1
    return bytes(out[:size])


def sha256(data):
    """Hexadecimal SHA-256."""
    return hashlib.sha256(data).hexdigest()


def start_rnsd(work, port):
    """Starts a private rnsd with transport enabled and one TCPServerInterface
    on 127.0.0.1:port, and waits until it listens."""
    rnsd_dir = os.path.join(work, "rnsd")
    os.makedirs(rnsd_dir, exist_ok=True)
    with open(os.path.join(rnsd_dir, "config"), "w") as config:
        config.write(
            "[reticulum]\n  enable_transport = Yes\n  share_instance = No\n\n"
            "[logging]\n  loglevel = 3\n\n"
            # A low announce stamp cost, so the peer's stamp takes milliseconds instead of minutes.
            f"[stamps]\n  destination_cost = {ANNOUNCE_STAMP_COST}\n\n"
            "[interfaces]\n"
            "  [[Test server]]\n    type = TCPServerInterface\n    enabled = yes\n"
            f"    listen_ip = 127.0.0.1\n    listen_port = {port}\n"
        )
    executable = os.path.join(os.path.dirname(sys.executable), "rnsd")
    log = open(os.path.join(work, "rnsd.log"), "w")
    environment = dict(os.environ, PYTHONUNBUFFERED="1")
    child = subprocess.Popen([executable, "--config", rnsd_dir], stdout=log, stderr=subprocess.STDOUT, env=environment)
    deadline = time.time() + 20
    while time.time() < deadline:
        if child.poll() is not None:
            raise RuntimeError(f"rnsd exited with status {child.returncode}")
        try:
            with socket.create_connection(("127.0.0.1", port), timeout=0.5):
                return child
        except OSError:
            time.sleep(0.2)
    child.kill()
    raise RuntimeError("rnsd did not start listening")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, required=True)
    parser.add_argument("--rnsd", action="store_true", help="reach the test through a private rnsd on PORT")
    args = parser.parse_args()

    work = tempfile.mkdtemp(prefix="rnskit-interop-")
    rnsd = None
    if args.rnsd:
        rnsd = start_rnsd(work, args.port)
        # The test stops the peer with SIGTERM: leave through the cleanup below, which stops the rnsd.
        signal.signal(signal.SIGTERM, lambda number, frame: sys.exit(0))
        interface = (
            "  [[Test rnsd]]\n    type = TCPClientInterface\n    enabled = yes\n"
            f"    target_host = 127.0.0.1\n    target_port = {args.port}\n"
        )
    else:
        interface = (
            "  [[Test server]]\n    type = TCPServerInterface\n    enabled = yes\n"
            f"    listen_ip = 127.0.0.1\n    listen_port = {args.port}\n"
        )
    stamps = f"[stamps]\n  destination_value = {ANNOUNCE_STAMP_COST}\n\n" if args.rnsd else ""
    with open(os.path.join(work, "config"), "w") as config:
        config.write(
            "[reticulum]\n  enable_transport = No\n  share_instance = No\n\n"
            "[logging]\n  loglevel = 2\n\n" + stamps +
            "[interfaces]\n" + interface
        )
    RNS.Reticulum(configdir=work, loglevel=RNS.LOG_ERROR)
    # The test announces without a destination stamp; this local peer accepts that.
    RNS.Transport.STAMPS_ENFORCED = False

    identity = RNS.Identity()
    destination = RNS.Destination(identity, RNS.Destination.IN, RNS.Destination.SINGLE, "rnskit", "interop")
    destination.set_link_cost(LXMF.LXMRouter.DELIVERY_LINK_COST)
    links = []

    def echo(path, data, request_id, link_id, remote_identity, requested_at):
        response = data
        emit("request", path=path, sha256=sha256(umsgpack.packb(response)), size=len(umsgpack.packb(response)))
        return response

    def big(path, data, request_id, link_id, remote_identity, requested_at):
        response = make_data(int(data["size"]), data.get("kind", "random"))
        emit("request", path=path, sha256=sha256(response), size=len(response))
        return response

    destination.register_request_handler("/echo", echo, allow=RNS.Destination.ALLOW_ALL)
    destination.register_request_handler("/big", big, allow=RNS.Destination.ALLOW_ALL)

    started = {}

    def resource_started(resource):
        # A resource split into segments starts once per segment; the first one counts.
        started.setdefault(resource.original_hash, time.time())

    def resource_concluded(resource):
        if resource.status == RNS.Resource.COMPLETE:
            data = resource.data.read()
            began = started.pop(resource.original_hash, None)
            emit("resource_received", sha256=sha256(data), size=len(data),
                 metadata=resource.metadata if isinstance(resource.metadata, (dict, list, str, int, float)) else None,
                 segments=resource.total_segments, seconds=round(time.time() - began, 3) if began else None)
        else:
            started.pop(resource.original_hash, None)
            emit("error", message=f"incoming resource failed with status {resource.status}")

    def packet_received(message, packet):
        emit("packet", link_id=packet.link.link_id.hex(), sha256=sha256(message), size=len(message))
        packet.prove()

    def link_established(link):
        link.set_resource_strategy(RNS.Link.ACCEPT_ALL)
        link.set_resource_started_callback(resource_started)
        link.set_resource_concluded_callback(resource_concluded)
        link.set_packet_callback(packet_received)
        link.set_link_closed_callback(lambda closed: emit("link_closed", link_id=closed.link_id.hex()))
        links.append(link)
        emit("link_established", link_id=link.link_id.hex())

    destination.set_link_established_callback(link_established)

    storage = os.path.join(work, "lxmf")
    os.makedirs(storage, exist_ok=True)
    router = LXMF.LXMRouter(storagepath=storage)
    lxmf_identity = RNS.Identity()
    lxmf_destination = router.register_delivery_identity(lxmf_identity, display_name="Interop peer")
    methods = {LXMF.LXMessage.OPPORTUNISTIC: "opportunistic", LXMF.LXMessage.DIRECT: "direct"}

    def lxmf_received(message):
        emit("lxmf_received", hash=message.hash.hex(), content_sha256=sha256(message.content),
             content_length=len(message.content), signature_validated=bool(message.signature_validated),
             method=methods.get(message.method, str(message.method)))

    router.register_delivery_callback(lxmf_received)

    if args.rnsd:
        # The rnsd forwards only stamped announces (RNS.Transport.STAMPS_ENFORCED); the
        # destination stamp is generated in the background before the announce goes out.
        destination.announce()

    emit("ready", destination_hash=destination.hash.hex(), public_key=identity.get_public_key().hex(),
         lxmf_hash=lxmf_destination.hash.hex(), lxmf_public_key=lxmf_identity.get_public_key().hex())

    def send_resource(command):
        if not links:
            emit("error", message="no link to send a resource on")
            return
        data = make_data(int(command["size"]), command.get("kind", "random"))
        began = time.time()

        def concluded(resource):
            emit("resource_sent", sha256=sha256(data), status=resource.status,
                 segments=resource.total_segments, seconds=round(time.time() - began, 3))

        RNS.Resource(data, links[-1], callback=concluded)
        emit("resource_sending", sha256=sha256(data), size=len(data))

    def send_lxmf(command):
        target = bytes.fromhex(command["destination"])
        recipient = RNS.Identity.recall(target)
        if recipient is None:
            emit("error", message=f"no identity known for {command['destination']}")
            return
        outbound = RNS.Destination(recipient, RNS.Destination.OUT, RNS.Destination.SINGLE, "lxmf", "delivery")
        content = make_data(int(command["content_length"]), "text").decode()
        message = LXMF.LXMessage(outbound, lxmf_destination, content, "Interop", desired_method=LXMF.LXMessage.DIRECT)
        message.register_delivery_callback(lambda m: emit("lxmf_delivered", hash=m.hash.hex()))
        message.register_failed_callback(lambda m: emit("lxmf_failed", hash=m.hash.hex(), state=m.state))
        router.handle_outbound(message)
        emit("lxmf_sending", hash=message.hash.hex(), content_sha256=sha256(content.encode()))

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
                elif name == "send_resource":
                    send_resource(command)
                elif name == "send_lxmf":
                    send_lxmf(command)
                elif name == "announce":
                    router.announce(lxmf_destination.hash)
                    emit("announced")
                elif name == "announce_destination":
                    destination.announce()
                    emit("announced_destination")
                else:
                    emit("error", message=f"unknown command {line!r}")
            except Exception as error:
                emit("error", message=f"{type(error).__name__}: {error}")
    finally:
        if rnsd is not None:
            rnsd.terminate()
            try:
                rnsd.wait(timeout=5)
            except subprocess.TimeoutExpired:
                rnsd.kill()
        shutil.rmtree(work, ignore_errors=True)
        os._exit(0)


if __name__ == "__main__":
    main()
