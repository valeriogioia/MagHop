#!/usr/bin/env python3
# MagHop - Copyright (c) 2026 Valerio Gioia
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

"""Generates the contact card vectors in
Tests/RNSKitTests/Fixtures/contact_card_vectors.json with the reference
implementations (RNS 1.6.2, LXMF 1.3.2).

Real LXMF messages packed by `LXMF.LXMessage.pack`, each with a contact card
(see `LXMFContactCard`), an extension of this app since the reference defines
no field for a contact:

    FIELD_CUSTOM_META (0xFD): {"rnskit.contact.v1": [address (bin 16), name (str)],
                               "rnskit.profile.v1": 2}

The name is left out when unknown. The profile marker shares the map, because
the reference refuses a map with the same key twice, which is checked here too.
The delivery receipt marker follows in 0xFB and 0xFC, as in any message. The
content is the text that clients without cards show.

Each message is unpacked again before it is written: the signature must
validate and the content and the fields must come back unchanged. The Swift
tests pack the same messages and compare every byte but the signature.

Usage, from the repository root:

    tools/.venv/bin/python tools/gen_contact_card_vectors.py [output.json]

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
import RNS.vendor.umsgpack as msgpack

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from gen_lxmf_vectors import hexlify, identity_from_label  # noqa: E402
from gen_reply_reaction_vectors import PROFILE_TYPE, RECEIPT_TYPE, pack  # noqa: E402

OUTPUT = os.path.join(
    os.path.dirname(os.path.abspath(__file__)), "..", "Tests", "RNSKitTests", "Fixtures", "contact_card_vectors.json"
)

CARD_KEY = "rnskit.contact.v1"
MAXIMUM_NAME_LENGTH = 256


def fallback(address, name):
    """The content of a card message."""
    if name is None:
        return f"LXMF contact: {address.hex()}"
    return f"Contact: {name}\nLXMF address: {address.hex()}"


def message_vectors():
    alice = identity_from_label("card-alice")
    bob = identity_from_label("card-bob")
    alice_delivery = RNS.Destination(alice, RNS.Destination.OUT, RNS.Destination.SINGLE, "lxmf", "delivery")
    bob_delivery = RNS.Destination(bob, RNS.Destination.OUT, RNS.Destination.SINGLE, "lxmf", "delivery")
    RNS.Identity.remember(None, alice_delivery.hash, alice.get_public_key(), None)
    RNS.Identity.remember(None, bob_delivery.hash, bob.get_public_key(), None)
    eli = RNS.Destination.hash(identity_from_label("card-eli"), "lxmf", "delivery")

    longest = "\U0001F3D4\uFE0F\U0001F3D4" * 23 + "abc"
    assert len(longest.encode("utf-8")) == MAXIMUM_NAME_LENGTH
    cases = [
        ("named", "Eli Brooks", False),
        ("named_markers", "Eli Brooks", True),
        ("unnamed_markers", None, True),
        ("unicode_markers", "\u4F50\u85E4 \u7D50\u8863 \U0001F469\U0001F3FD\u200D\U0001F4BB", True),
        ("longest_name", longest, True),
    ]
    vectors = []
    for index, (name, person, markers) in enumerate(cases):
        card = [eli] if person is None else [eli, person]
        meta = {CARD_KEY: card}
        fields = {LXMF.FIELD_CUSTOM_META: meta}
        if markers:
            meta[PROFILE_TYPE] = 2
            fields[LXMF.FIELD_CUSTOM_TYPE] = RECEIPT_TYPE
            fields[LXMF.FIELD_CUSTOM_DATA] = msgpack.packb([0])
        content = fallback(eli, person)
        message = pack(bob_delivery, alice_delivery, content, fields, 1800000100.5 + index)
        vectors.append({
            "name": name,
            "sender_private_key": hexlify(alice.get_private_key()),
            "source_hash": hexlify(alice_delivery.hash),
            "destination_hash": hexlify(bob_delivery.hash),
            "timestamp": message.timestamp,
            "content": content,
            "address": hexlify(eli),
            "person": person,
            "with_markers": markers,
            "message_hash": hexlify(message.hash),
            "packed": hexlify(message.packed),
        })
    return vectors


def check_repeated_key():
    """The reference refuses two entries with the same key, so the card and the marker share one."""
    entry = msgpack.packb(LXMF.FIELD_CUSTOM_META) + msgpack.packb({})
    try:
        msgpack.unpackb(b"\x82" + entry + entry)
    except msgpack.DuplicateKeyException:
        return
    raise AssertionError("the reference accepts a repeated field")


def main():
    output = sys.argv[1] if len(sys.argv) > 1 else OUTPUT
    work = tempfile.mkdtemp(prefix="rnskit-card-vectors-")
    try:
        with open(os.path.join(work, "config"), "w") as config:
            config.write("[reticulum]\n  enable_transport = No\n  share_instance = No\n\n[logging]\n  loglevel = 2\n\n[interfaces]\n")
        RNS.Reticulum(configdir=work, loglevel=RNS.LOG_ERROR)
        assert (LXMF.FIELD_CUSTOM_TYPE, LXMF.FIELD_CUSTOM_DATA, LXMF.FIELD_CUSTOM_META) == (0xFB, 0xFC, 0xFD)
        # A contact field in a later LXMF would be the better home for the card.
        assert not [name for name in dir(LXMF) + dir(LXMF.LXMF) if name.startswith("FIELD_") and "CONTACT" in name]
        check_repeated_key()
        vectors = {
            "generator": "tools/gen_contact_card_vectors.py",
            "versions": {"rns": RNS.__version__, "lxmf": LXMF.__version__, "python": sys.version.split()[0]},
            "card_key": CARD_KEY,
            "messages": message_vectors(),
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
