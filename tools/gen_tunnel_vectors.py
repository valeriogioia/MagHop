#!/usr/bin/env python3
# MagHop - Copyright (c) 2026 Valerio Gioia
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

"""Generates the tunnel synthesis vectors in Tests/RNSKitTests/Fixtures/tunnel_vectors.json
from the reference implementation (RNS 1.6.2).

Usage, from the repository root:

    tools/.venv/bin/python tools/gen_tunnel_vectors.py [output.json]

Each synthesis is built by the reference's own `RNS.Transport.synthesize_tunnel`, on a
stand-in interface that captures the packet instead of sending it, and is then checked by
the reference's `RNS.Transport.tunnel_synthesize_handler` on a second stand-in interface.
The random hash is fixed and Ed25519 signatures of the reference are deterministic, so the
vectors are reproducible. The document also holds `sanitize_name` and `version_tuple`
cases of `RNS.Discovery`.

Nothing is sent anywhere: a Reticulum instance is started with no interfaces in a
temporary directory, only because packets and destinations need one.
"""

import json
import os
import shutil
import sys
import tempfile
from unittest import mock

import RNS
import RNS.Discovery
from RNS.vendor import umsgpack

import gen_lxmf_vectors as base

OUTPUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Tests", "RNSKitTests", "Fixtures",
                      "tunnel_vectors.json")

hexlify = base.hexlify
deterministic_bytes = base.deterministic_bytes


class CapturingInterface:
    """Stands in for a TCP interface: the synthesis is captured by `early_synthesis`."""

    def __init__(self, name, destination_cost, pr_cost):
        self.name = name
        self.destination_cost = destination_cost
        self.pr_cost = pr_cost
        self.wants_tunnel = True
        self.online = False
        self.synthesis_emitted = False
        self.local_tunnel_id = None
        self.captured = None

    def get_hash(self):
        """The reference's `Interface.get_hash`: SHA-256 of the interface's name."""
        return RNS.Identity.full_hash(self.name.encode("utf-8"))

    def early_synthesis(self, packet):
        """Keeps the packet instead of sending it."""
        if not packet.packed:
            packet.pack()
        self.captured = packet


class ReceivingInterface:
    """Stands in for the server side of a connection, for `tunnel_synthesize_handler`."""

    def __init__(self):
        self.tunnels_allowed = True
        self.remote_transport = None
        self.synthesis_received = False
        self.synthesis_emitted = True  # so the handler does not answer
        self.local_tunnel_id = None
        self.tunnel_id = None
        self.violations = []
        self.remote_impl = None
        self.remote_vers = None
        self.remote_dst_cost = None
        self.remote_pr_cost = None
        self.remote_is_tn = None

    def protocol_violation(self, description=None, level=None):
        """Records what the reference objects to."""
        self.violations.append(description)


def synthesis_vector(name, label, interface_name, implementation, version, transport, dst_cost, pr_cost):
    """One synthesis by `synthesize_tunnel`, with what the handler makes of it."""
    identity = base.identity_from_label(label)
    random_hash = deterministic_bytes(f"tunnel-random-{name}", 16)
    interface = CapturingInterface(interface_name, dst_cost, pr_cost)
    with mock.patch.object(RNS.Transport, "identity", identity), \
            mock.patch.object(RNS.Discovery, "IMPLEMENTATION_NAME", implementation), \
            mock.patch.object(RNS.Discovery, "RNS_VERSION", version), \
            mock.patch.object(RNS.Reticulum, "transport_enabled", staticmethod(lambda: transport)), \
            mock.patch.object(RNS.Identity, "get_random_hash", staticmethod(lambda: random_hash)):
        RNS.Transport.synthesize_tunnel(interface)
    packet = interface.captured
    assert packet is not None, "no synthesis captured"
    data = packet.data
    key, hash_len, trunc, sig = 64, 32, 16, 64
    ext_payload = data[key + hash_len + trunc + sig:]

    receiving = ReceivingInterface()
    received = RNS.Packet(None, packet.raw)
    received.unpack()
    received.receiving_interface = receiving
    with mock.patch.object(RNS.Transport, "handle_tunnel", staticmethod(lambda tunnel_id, interface: None)):
        RNS.Transport.tunnel_synthesize_handler(received.data, received)

    return {
        "name": name,
        "transport_private_key": hexlify(identity.get_private_key()),
        "transport_identity_hash": hexlify(identity.hash),
        "interface_name": interface_name,
        "interface_hash": hexlify(interface.get_hash()),
        "random_hash": hexlify(random_hash),
        "extension": hexlify(ext_payload),
        "payload": hexlify(data),
        "packet": hexlify(packet.raw),
        "destination_hash": hexlify(packet.destination_hash),
        "tunnel_id": hexlify(RNS.Identity.full_hash(identity.get_public_key() + interface.get_hash())),
        "accepted": receiving.remote_transport is not None and not receiving.violations,
        "implementation": receiving.remote_impl,
        "version": list(receiving.remote_vers) if receiving.remote_vers else None,
        "transport": receiving.remote_is_tn,
        "destination_cost": receiving.remote_dst_cost,
        "path_request_cost": receiving.remote_pr_cost,
    }


def synthesis_vectors():
    """A reference server's synthesis and the one RNSKit sends."""
    return [
        synthesis_vector("reference_server", "tunnel-server", "BackboneInterface[Client on Lab/127.0.0.1:4242]",
                         "RNS", "1.6.2", True, 23.5, 15.8),
        synthesis_vector("rnskit_client", "tunnel-client", "TCPInterface[RNSKit/127.0.0.1:4242]",
                         "RNSKit", "0.1.0", False, 0.0, 0.0),
    ]


def name_cases():
    """Inputs of `sanitize_name` with the reference's output."""
    inputs = ["RNSKit", "RNS", " rsRNS ", "--Kit--", "Name (beta)", "Two  spaces", "Ünïcode", "", "   "]
    return [{"input": text, "output": RNS.Discovery.InterfaceAnnounceHandler.sanitize_name(text) or ""} for text in inputs]


def version_cases():
    """Inputs of `version_tuple` with the reference's output."""
    inputs = ["1.6.2", "0.1.0", "1.6.2rc1", "2", "1.x.3", "v1.0", "", " 1.5.1 "]
    out = []
    for text in inputs:
        value = RNS.Discovery.version_tuple(text)
        out.append({"input": text, "output": list(value) if value else None})
    return out


def main():
    """Writes the document."""
    output = sys.argv[1] if len(sys.argv) > 1 else OUTPUT
    work = tempfile.mkdtemp(prefix="rnskit-tunnel-vectors-")
    try:
        with open(os.path.join(work, "config"), "w") as config:
            config.write("[reticulum]\n  enable_transport = No\n  share_instance = No\n\n[logging]\n  loglevel = 2\n\n[interfaces]\n")
        RNS.Reticulum(configdir=work, loglevel=RNS.LOG_ERROR)
        vectors = {
            "generator": "tools/gen_tunnel_vectors.py",
            "versions": {"rns": RNS.__version__, "python": sys.version.split()[0]},
            "control_destination": hexlify(RNS.Destination.hash(None, "rnstransport", "tunnel", "synthesize")),
            "syntheses": synthesis_vectors(),
            "names": name_cases(),
            "versions_parsed": version_cases(),
        }
        with open(output, "w") as out:
            json.dump(vectors, out, indent=2, ensure_ascii=False)
            out.write("\n")
        print(f"Wrote {output}")
    finally:
        shutil.rmtree(work, ignore_errors=True)
    os._exit(0)


if __name__ == "__main__":
    main()
