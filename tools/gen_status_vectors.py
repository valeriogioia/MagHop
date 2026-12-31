#!/usr/bin/env python3
# MagHop - Copyright (c) 2026 Valerio Gioia
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

"""Generates the personal status vectors in
Tests/RNSKitTests/Fixtures/status_vectors.json with the reference
implementations (RNS 1.6.2, LXMF 1.3.2).

Two groups of vectors:

1. Private statuses: real LXMF messages packed by `LXMF.LXMessage.pack`,
   carrying the fields of RNSKit personal statuses (see `LXMFPersonalStatus`):

       marker, on ordinary messages:
           FIELD_CUSTOM_META (0xFD): {"rnskit.profile.v1": 2}

       hidden status messages:
           FIELD_CUSTOM_TYPE (0xFB): "rnskit.profile.v1"
           FIELD_CUSTOM_DATA (0xFC): msgpack [4, revision, text]   (status)
                                     msgpack [4, revision, text, 1] (status that
                                             the announces carry too)
                                     msgpack [5, revision]         (removal)
                                     msgpack [6, revision held]    (request)

   Each message is unpacked again before it is written: the signature must
   validate and the fields must come back unchanged. The Swift tests pack the
   same messages and compare every byte but the signature.

2. Announce application data packed with the reference's msgpack: the
   standard LXMF forms (two, three and four elements, the fourth being the
   exact stamp cost as a float) and the public status extension that some
   LXMF clients append as the fourth element, `[1, capabilities, {"s": status}]`,
   with the status this app must read from each (null for none, "" for cleared,
   "invalid" for an extension that does not validate).

3. The announce application data of this app: without a status, with a public
   one and with its clear, each with and without a stamp cost. The functions of
   LXMF that read an announce must find the same name, cost and functions as
   without the status.

Usage, from the repository root:

    tools/.venv/bin/python tools/gen_status_vectors.py [output.json]

Nothing is sent anywhere: a Reticulum instance is started with no interfaces
in a temporary directory, only because destinations need one.
"""

import json
import math
import os
import shutil
import sys
import tempfile

import RNS
import LXMF
from LXMF.LXMessage import LXMessage
import RNS.vendor.umsgpack as msgpack

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from gen_lxmf_vectors import hexlify, identity_from_label  # noqa: E402

OUTPUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Tests", "RNSKitTests", "Fixtures", "status_vectors.json")

CUSTOM_TYPE = "rnskit.profile.v1"
MARKER_VERSION = 2
KIND_STATUS = 4
KIND_REMOVAL = 5
KIND_REQUEST = 6


def status_fields(payload):
    """The fields of a hidden status message."""
    return {LXMF.FIELD_CUSTOM_TYPE: CUSTOM_TYPE, LXMF.FIELD_CUSTOM_DATA: msgpack.packb(payload)}


def pack(destination, source, content, fields, timestamp):
    """Packs a message the way the reference sends it, and checks that it reads back."""
    message = LXMessage(destination, source, content, "", fields=fields, desired_method=LXMessage.DIRECT)
    message.timestamp = timestamp
    message.pack()
    unpacked = LXMessage.unpack_from_bytes(message.packed, original_method=LXMessage.DIRECT)
    assert unpacked.signature_validated
    assert unpacked.hash == message.hash
    assert unpacked.fields == fields, unpacked.fields
    assert unpacked.content_as_string() == content
    return message


def message_vector(name, kind, message, sender, source, destination, fields, revision=None, text=None):
    """One message vector as JSON."""
    return {
        "name": name,
        "kind": kind,
        "sender_private_key": hexlify(sender.get_private_key()),
        "source_hash": hexlify(source.hash),
        "destination_hash": hexlify(destination.hash),
        "timestamp": message.timestamp,
        "content": message.content_as_string(),
        "custom_data": hexlify(fields[LXMF.FIELD_CUSTOM_DATA]) if kind != "marker" else None,
        "revision": revision,
        "text": text,
        "message_hash": hexlify(message.hash),
        "packed": hexlify(message.packed),
    }


def message_vectors():
    alice = identity_from_label("status-alice")
    bob = identity_from_label("status-bob")
    alice_delivery = RNS.Destination(alice, RNS.Destination.OUT, RNS.Destination.SINGLE, "lxmf", "delivery")
    bob_delivery = RNS.Destination(bob, RNS.Destination.OUT, RNS.Destination.SINGLE, "lxmf", "delivery")
    RNS.Identity.remember(None, alice_delivery.hash, alice.get_public_key(), None)
    RNS.Identity.remember(None, bob_delivery.hash, bob.get_public_key(), None)

    vectors = []
    fields = {LXMF.FIELD_CUSTOM_META: {CUSTOM_TYPE: MARKER_VERSION}}
    message = pack(bob_delivery, alice_delivery, "Status marker", fields, 1800000000.5)
    vectors.append(message_vector("marker", "marker", message, alice, alice_delivery, bob_delivery, fields))

    fields = status_fields([KIND_REQUEST, 0])
    message = pack(alice_delivery, bob_delivery, "", fields, 1800000001.0)
    vectors.append(message_vector("request_none", "request", message, bob, bob_delivery, alice_delivery, fields, revision=0))

    revision = 1800000002000
    text = "Hiking until Sunday ⛰️"
    fields = status_fields([KIND_STATUS, revision, text])
    message = pack(bob_delivery, alice_delivery, "", fields, 1800000002.0)
    vectors.append(message_vector("status", "status", message, alice, alice_delivery, bob_delivery, fields, revision, text))

    revision = 1800000003000
    text = "x" * 50
    fields = status_fields([KIND_STATUS, revision, text])
    message = pack(bob_delivery, alice_delivery, "", fields, 1800000003.0)
    vectors.append(message_vector("status_longest", "status", message, alice, alice_delivery, bob_delivery, fields, revision, text))

    revision = 1800000003500
    text = "Hello! I\u2019m using MagHop"
    fields = status_fields([KIND_STATUS, revision, text, 1])
    message = pack(bob_delivery, alice_delivery, "", fields, 1800000003.5)
    vectors.append(message_vector("status_public", "status", message, alice, alice_delivery, bob_delivery, fields, revision, text))

    revision = 1800000004000
    fields = status_fields([KIND_REMOVAL, revision])
    message = pack(bob_delivery, alice_delivery, "", fields, 1800000004.0)
    vectors.append(message_vector("removal", "removal", message, alice, alice_delivery, bob_delivery, fields, revision))
    return vectors


def app_data_vectors():
    name = "Alice".encode("utf-8")
    flags = [0x00]

    def extension(status, version=1, capabilities=3):
        return [version, capabilities, {"s": status}]

    cases = [
        ("legacy_two", [name, None], None),
        ("legacy_three", [name, 13, flags], None),
        ("reference_float_cost", [name, 13, flags, 12.5], None),
        ("extension_status", [name, 13, flags, extension("Available")], "Available"),
        ("extension_status_bin", [name, 13, flags, extension(b"Away")], "Away"),
        ("extension_cleared", [name, 13, flags, extension("")], ""),
        ("extension_sanitized", [name, 13, flags, extension("  On\r\nthe\tway\x00 ")], "On  the way"),
        ("extension_longest", [name, 13, flags, extension("y" * 50)], "y" * 50),
        ("extension_too_long", [name, 13, flags, extension("y" * 51)], "invalid"),
        ("extension_other_version", [name, 13, flags, extension("Busy", version=2)], "invalid"),
        ("extension_float_version", [name, 13, flags, [1.0, 3, {"s": "Busy"}]], "invalid"),
        ("extension_no_status_key", [name, 13, flags, [1, 3, {"t": "Busy"}]], "invalid"),
        ("extension_integer_status", [name, 13, flags, extension(7)], "invalid"),
        ("extension_short", [name, 13, flags, [1, 3]], "invalid"),
    ]
    return [{"name": label, "app_data": hexlify(msgpack.packb(value)), "status": status} for label, value, status in cases]


def own_app_data_vectors():
    vectors = []
    for name in ("Alice", None):
        for cost in (None, 12.5):
            for status in (None, "Hello! I\u2019m using MagHop", "y" * 50, ""):
                encoded = name.encode("utf-8") if name is not None else None
                rounded = None if cost is None else math.ceil(cost)
                last = cost if status is None else [1, 0, {"s": status}]
                app_data = msgpack.packb([encoded, rounded, [0x00], last])
                assert LXMF.display_name_from_app_data(app_data) == name
                assert LXMF.stamp_cost_from_app_data(app_data) == (cost if status is None else rounded)
                assert LXMF.compression_support_from_app_data(app_data)
                vectors.append({"name": name, "stamp_cost": cost, "status": status, "app_data": hexlify(app_data)})
    return vectors


def main():
    output = sys.argv[1] if len(sys.argv) > 1 else OUTPUT
    work = tempfile.mkdtemp(prefix="rnskit-status-vectors-")
    try:
        with open(os.path.join(work, "config"), "w") as config:
            config.write("[reticulum]\n  enable_transport = No\n  share_instance = No\n\n[logging]\n  loglevel = 2\n\n[interfaces]\n")
        RNS.Reticulum(configdir=work, loglevel=RNS.LOG_ERROR)
        vectors = {
            "generator": "tools/gen_status_vectors.py",
            "versions": {"rns": RNS.__version__, "lxmf": LXMF.__version__, "python": sys.version.split()[0]},
            "custom_type": CUSTOM_TYPE,
            "messages": message_vectors(),
            "app_data": app_data_vectors(),
            "own_app_data": own_app_data_vectors(),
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
