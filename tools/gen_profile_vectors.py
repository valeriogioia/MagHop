#!/usr/bin/env python3
# MagHop - Copyright (c) 2026 Valerio Gioia
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

"""Generates the private profile photo vectors in
Tests/RNSKitTests/Fixtures/profile_vectors.json with the reference
implementations (RNS 1.6.2, LXMF 1.3.2).

The vectors are real LXMF messages packed by `LXMF.LXMessage.pack`, carrying
the fields of RNSKit profile photos (see `LXMFProfilePhoto` and the protocol
notes in README.md):

    marker, on ordinary messages:
        FIELD_CUSTOM_META (0xFD): {"rnskit.profile.v1": 1}

    hidden profile messages:
        FIELD_CUSTOM_TYPE (0xFB): "rnskit.profile.v1"
        FIELD_CUSTOM_DATA (0xFC): msgpack [1, revision, image]  (photo)
                                  msgpack [2, revision]         (invalidation)
                                  msgpack [3, revision held]    (request)

One vector carries the profile marker next to the delivery receipt marker, in
the order the app writes them. Each message is unpacked again by
`LXMessage.unpack_from_bytes` before it is written: the signature must
validate, the hash must match, and the fields, title, and content must come
back unchanged. The Swift tests pack the same messages and compare every byte
but the signature (CryptoKit signs with randomness).

Usage, from the repository root:

    tools/.venv/bin/python tools/gen_profile_vectors.py [output.json]

Nothing is sent anywhere: a Reticulum instance is started with no interfaces
in a temporary directory, only because destinations need one.
"""

import hashlib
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

OUTPUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Tests", "RNSKitTests", "Fixtures", "profile_vectors.json")

CUSTOM_TYPE = "rnskit.profile.v1"
RECEIPT_TYPE = "rnskit.receipt.v1"
KIND_PHOTO = 1
KIND_INVALIDATION = 2
KIND_REQUEST = 3
MAXIMUM_IMAGE = 32 * 1024


def image_bytes(length, seed):
    """Deterministic stand-in for a JPEG of `length` bytes (RNSKit does not decode images)."""
    body = bytearray()
    counter = 0
    while len(body) < length - 4:
        body += hashlib.sha256(f"{seed}-{counter}".encode()).digest()
        counter += 1
    return b"\xff\xd8" + bytes(body[: length - 4]) + b"\xff\xd9"


def marker_fields(with_receipt_marker=False):
    """The fields of an ordinary message whose sender supports profile photos."""
    fields = {LXMF.FIELD_CUSTOM_META: {CUSTOM_TYPE: 1}}
    if with_receipt_marker:
        fields[LXMF.FIELD_CUSTOM_TYPE] = RECEIPT_TYPE
        fields[LXMF.FIELD_CUSTOM_DATA] = msgpack.packb([0])
    return fields


def profile_fields(payload):
    """The fields of a hidden profile message."""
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
    assert unpacked.title_as_string() == ""
    return message


def vector(name, kind, message, sender, recipient, source, destination, fields, revision=None, image=None):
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
        "with_receipt_marker": LXMF.FIELD_CUSTOM_META in fields and LXMF.FIELD_CUSTOM_TYPE in fields,
        "custom_data": hexlify(fields[LXMF.FIELD_CUSTOM_DATA]) if kind not in ("marker",) else None,
        "revision": revision,
        "image": None if image is None else hexlify(image),
        "message_hash": hexlify(message.hash),
        "packed": hexlify(message.packed),
    }


def profile_vectors():
    alice = identity_from_label("profile-alice")
    bob = identity_from_label("profile-bob")
    alice_delivery = RNS.Destination(alice, RNS.Destination.OUT, RNS.Destination.SINGLE, "lxmf", "delivery")
    bob_delivery = RNS.Destination(bob, RNS.Destination.OUT, RNS.Destination.SINGLE, "lxmf", "delivery")
    RNS.Identity.remember(None, alice_delivery.hash, alice.get_public_key(), None)
    RNS.Identity.remember(None, bob_delivery.hash, bob.get_public_key(), None)

    vectors = []
    # Alice's ordinary messages show that her app supports profile photos.
    fields = marker_fields()
    message = pack(bob_delivery, alice_delivery, "Photo marker ✓", fields, 1800000000.5)
    vectors.append(vector("marker_text", "marker", message, alice, bob, alice_delivery, bob_delivery, fields))

    fields = marker_fields(with_receipt_marker=True)
    message = pack(bob_delivery, alice_delivery, "Both markers", fields, 1800000001.25)
    vectors.append(vector("marker_with_receipt_marker", "marker", message, alice, bob, alice_delivery, bob_delivery, fields))

    # Bob asks for Alice's photo, holding none.
    fields = profile_fields([KIND_REQUEST, 0])
    message = pack(alice_delivery, bob_delivery, "", fields, 1800000002.0)
    vectors.append(vector("request_none", "request", message, bob, alice, bob_delivery, alice_delivery, fields, revision=0))

    # Alice sends her photo, then a larger one, then withdraws it.
    revision = 1800000003000
    image = image_bytes(1200, "small")
    fields = profile_fields([KIND_PHOTO, revision, image])
    message = pack(bob_delivery, alice_delivery, "", fields, 1800000003.0)
    vectors.append(vector("photo_small", "photo", message, alice, bob, alice_delivery, bob_delivery, fields, revision, image))

    revision = 1800000004000
    image = image_bytes(MAXIMUM_IMAGE, "largest")
    fields = profile_fields([KIND_PHOTO, revision, image])
    message = pack(bob_delivery, alice_delivery, "", fields, 1800000004.0)
    vectors.append(vector("photo_largest", "photo", message, alice, bob, alice_delivery, bob_delivery, fields, revision, image))

    revision = 1800000005000
    fields = profile_fields([KIND_INVALIDATION, revision])
    message = pack(bob_delivery, alice_delivery, "", fields, 1800000005.0)
    vectors.append(vector("invalidation", "invalidation", message, alice, bob, alice_delivery, bob_delivery, fields, revision))

    # Bob asks again, holding the largest photo.
    fields = profile_fields([KIND_REQUEST, 1800000004000])
    message = pack(alice_delivery, bob_delivery, "", fields, 1800000006.0)
    vectors.append(vector("request_held", "request", message, bob, alice, bob_delivery, alice_delivery, fields, revision=1800000004000))
    return vectors


def main():
    output = sys.argv[1] if len(sys.argv) > 1 else OUTPUT
    work = tempfile.mkdtemp(prefix="rnskit-profile-vectors-")
    try:
        with open(os.path.join(work, "config"), "w") as config:
            config.write("[reticulum]\n  enable_transport = No\n  share_instance = No\n\n[logging]\n  loglevel = 2\n\n[interfaces]\n")
        RNS.Reticulum(configdir=work, loglevel=RNS.LOG_ERROR)
        vectors = {
            "generator": "tools/gen_profile_vectors.py",
            "versions": {"rns": RNS.__version__, "lxmf": LXMF.__version__, "python": sys.version.split()[0]},
            "custom_type": CUSTOM_TYPE,
            "messages": profile_vectors(),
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
