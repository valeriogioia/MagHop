#!/usr/bin/env python3
# MagHop - Copyright (c) 2026 Valerio Gioia
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

"""Generates the delivery receipt vectors in
Tests/RNSKitTests/Fixtures/receipt_vectors.json with the reference
implementations (RNS 1.6.2, LXMF 1.3.2).

The vectors are real LXMF messages packed by `LXMF.LXMessage.pack`, carrying
the custom fields of RNSKit delivery receipts (see `LXMFDeliveryReceipt` and
the protocol notes in README.md):

    FIELD_CUSTOM_TYPE (0xFB): "rnskit.receipt.v1"
    FIELD_CUSTOM_DATA (0xFC): msgpack [0]              (marker)
                              msgpack [1, [hash, ...]] (receipt)

Each message is unpacked again by `LXMessage.unpack_from_bytes` before it is
written: the signature must validate, the hash must match, and the fields,
title, and content must come back unchanged, so the reference reads such
messages like any other. The Swift tests pack the same messages and compare
every byte but the signature (CryptoKit signs with randomness), which shows
that the reference reads ours too.

Usage, from the repository root:

    tools/.venv/bin/python tools/gen_receipt_vectors.py [output.json]

Nothing is sent anywhere: a Reticulum instance is started with no interfaces
in a temporary directory, only because destinations need one.
"""

import json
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

OUTPUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Tests", "RNSKitTests", "Fixtures", "receipt_vectors.json")

CUSTOM_TYPE = "rnskit.receipt.v1"
KIND_MARKER = 0
KIND_RECEIPT = 1


def marker_fields():
    """The fields of an ordinary message whose sender accepts delivery receipts."""
    return {LXMF.FIELD_CUSTOM_TYPE: CUSTOM_TYPE, LXMF.FIELD_CUSTOM_DATA: msgpack.packb([KIND_MARKER])}


def receipt_fields(hashes):
    """The fields of a receipt naming `hashes`."""
    return {LXMF.FIELD_CUSTOM_TYPE: CUSTOM_TYPE, LXMF.FIELD_CUSTOM_DATA: msgpack.packb([KIND_RECEIPT, list(hashes)])}


def pack(destination, source, content, fields, timestamp):
    """Packs a message the way the reference sends it, and checks that it reads back."""
    message = LXMessage(destination, source, content, "", fields=fields, desired_method=LXMessage.OPPORTUNISTIC)
    message.timestamp = timestamp
    message.pack()
    unpacked = LXMessage.unpack_from_bytes(message.packed, original_method=LXMessage.OPPORTUNISTIC)
    assert unpacked.signature_validated
    assert unpacked.hash == message.hash
    assert unpacked.fields == fields, unpacked.fields
    assert unpacked.content_as_string() == content
    assert unpacked.title_as_string() == ""
    return message


def vector(name, kind, message, sender, recipient, source, destination, fields, hashes=None):
    """One vector as JSON."""
    return {
        "name": name,
        "kind": kind,
        "sender_private_key": hexlify(sender.get_private_key()),
        "sender_public_key": hexlify(sender.get_public_key()),
        "recipient_public_key": hexlify(recipient.get_public_key()),
        "source_hash": hexlify(source.hash),
        "destination_hash": hexlify(destination.hash),
        "timestamp": message.timestamp,
        "content": message.content_as_string(),
        "custom_data": hexlify(fields[LXMF.FIELD_CUSTOM_DATA]),
        "receipt_hashes": None if hashes is None else [hexlify(h) for h in hashes],
        "message_hash": hexlify(message.hash),
        "packed": hexlify(message.packed),
    }


def receipt_vectors():
    alice = identity_from_label("receipt-alice")
    bob = identity_from_label("receipt-bob")
    alice_delivery = RNS.Destination(alice, RNS.Destination.OUT, RNS.Destination.SINGLE, "lxmf", "delivery")
    bob_delivery = RNS.Destination(bob, RNS.Destination.OUT, RNS.Destination.SINGLE, "lxmf", "delivery")
    RNS.Identity.remember(None, alice_delivery.hash, alice.get_public_key(), None)
    RNS.Identity.remember(None, bob_delivery.hash, bob.get_public_key(), None)

    vectors = []
    # Alice writes to Bob, accepting receipts.
    fields = marker_fields()
    first = pack(bob_delivery, alice_delivery, "Stored on the relay ✓", fields, 1800000000.5)
    vectors.append(vector("marker_text", "marker", first, alice, bob, alice_delivery, bob_delivery, fields))

    fields = marker_fields()
    second = pack(bob_delivery, alice_delivery, "Second", fields, 1800000001.25)
    vectors.append(vector("marker_second", "marker", second, alice, bob, alice_delivery, bob_delivery, fields))

    # Bob downloads both from the relay and confirms them: first one, then both in one receipt.
    fields = receipt_fields([first.hash])
    receipt = pack(alice_delivery, bob_delivery, "", fields, 1800003600.75)
    vectors.append(vector("receipt_single", "receipt", receipt, bob, alice, bob_delivery, alice_delivery, fields, [first.hash]))

    fields = receipt_fields([first.hash, second.hash])
    receipt = pack(alice_delivery, bob_delivery, "", fields, 1800003700.0)
    vectors.append(vector("receipt_multiple", "receipt", receipt, bob, alice, bob_delivery, alice_delivery, fields,
                          [first.hash, second.hash]))
    return vectors


def main():
    output = sys.argv[1] if len(sys.argv) > 1 else OUTPUT
    work = tempfile.mkdtemp(prefix="rnskit-receipt-vectors-")
    try:
        with open(os.path.join(work, "config"), "w") as config:
            config.write("[reticulum]\n  enable_transport = No\n  share_instance = No\n\n[logging]\n  loglevel = 2\n\n[interfaces]\n")
        RNS.Reticulum(configdir=work, loglevel=RNS.LOG_ERROR)
        vectors = {
            "generator": "tools/gen_receipt_vectors.py",
            "versions": {"rns": RNS.__version__, "lxmf": LXMF.__version__, "python": sys.version.split()[0]},
            "custom_type": CUSTOM_TYPE,
            "messages": receipt_vectors(),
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
