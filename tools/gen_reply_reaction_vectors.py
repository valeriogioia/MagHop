#!/usr/bin/env python3
# MagHop - Copyright (c) 2026 Valerio Gioia
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

"""Generates the reply and reaction vectors in
Tests/RNSKitTests/Fixtures/reply_reaction_vectors.json with the reference
implementations (RNS 1.6.2, LXMF 1.3.2).

Real LXMF messages packed by `LXMF.LXMessage.pack`:

    original, an ordinary message Bob sends Alice; its hash is the reference.

    replies (see `LXMFReply`), ordinary messages whose content is the answer:
        FIELD_REPLY_TO    (0x30): bin, the full hash of the original
        FIELD_REPLY_QUOTE (0x31): bin, an optional UTF-8 excerpt
      the first one also carries the markers this app adds to every message
      (FIELD_CUSTOM_META 0xFD, then the delivery receipt marker in 0xFB/0xFC),
      in the order the Swift engine appends them.

    reactions (see `LXMFReaction`), small messages whose content is the
    fallback text for clients that do not read the field:
        FIELD_REACTION (0x40): {REACTION_TO (0x00): bin hash, REACTION_CONTENT (0x01): bin emoji}

    removal, an extension of this app (the reference defines none):
        FIELD_CUSTOM_TYPE (0xFB): "rnskit.reaction.v1"
        FIELD_CUSTOM_DATA (0xFC): msgpack [1, original hash]

Each message is unpacked again before it is written: the signature must
validate and the fields must come back unchanged. The Swift tests pack the
same messages and compare every byte but the signature.

Usage, from the repository root:

    tools/.venv/bin/python tools/gen_reply_reaction_vectors.py [output.json]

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

OUTPUT = os.path.join(
    os.path.dirname(os.path.abspath(__file__)), "..", "Tests", "RNSKitTests", "Fixtures", "reply_reaction_vectors.json"
)

REMOVAL_TYPE = "rnskit.reaction.v1"
REMOVAL_KIND = 1
PROFILE_TYPE = "rnskit.profile.v1"
RECEIPT_TYPE = "rnskit.receipt.v1"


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


def vector(name, kind, message, sender, source, destination, target=None, quote=None, emoji=None, markers=False):
    """One message vector as JSON."""
    return {
        "name": name,
        "kind": kind,
        "sender_private_key": hexlify(sender.get_private_key()),
        "source_hash": hexlify(source.hash),
        "destination_hash": hexlify(destination.hash),
        "timestamp": message.timestamp,
        "content": message.content_as_string(),
        "target": hexlify(target),
        "quote": quote,
        "emoji": emoji,
        "with_markers": markers,
        "message_hash": hexlify(message.hash),
        "packed": hexlify(message.packed),
    }


def message_vectors():
    alice = identity_from_label("reply-alice")
    bob = identity_from_label("reply-bob")
    alice_delivery = RNS.Destination(alice, RNS.Destination.OUT, RNS.Destination.SINGLE, "lxmf", "delivery")
    bob_delivery = RNS.Destination(bob, RNS.Destination.OUT, RNS.Destination.SINGLE, "lxmf", "delivery")
    RNS.Identity.remember(None, alice_delivery.hash, alice.get_public_key(), None)
    RNS.Identity.remember(None, bob_delivery.hash, bob.get_public_key(), None)

    vectors = []
    original = pack(alice_delivery, bob_delivery, "Are we still on for six?", {}, 1800000000.25)
    vectors.append(vector("original", "original", original, bob, bob_delivery, alice_delivery))
    target = original.hash

    quote = "Are we still on for six?"
    fields = {
        LXMF.FIELD_REPLY_TO: target,
        LXMF.FIELD_REPLY_QUOTE: quote.encode("utf-8"),
        LXMF.FIELD_CUSTOM_META: {PROFILE_TYPE: 2},
        LXMF.FIELD_CUSTOM_TYPE: RECEIPT_TYPE,
        LXMF.FIELD_CUSTOM_DATA: msgpack.packb([0]),
    }
    message = pack(bob_delivery, alice_delivery, "Yes, see you there!", fields, 1800000060.5)
    vectors.append(vector("reply_quote_markers", "reply", message, alice, alice_delivery, bob_delivery, target, quote, markers=True))

    fields = {LXMF.FIELD_REPLY_TO: target}
    message = pack(bob_delivery, alice_delivery, "Sure 👍", fields, 1800000061.0)
    vectors.append(vector("reply_plain", "reply", message, alice, alice_delivery, bob_delivery, target))

    cases = [
        ("reaction_heart", "❤️", "Reacted ❤️ to a message.", 1800000070.0),
        ("reaction_changed", "👍", "Changed reaction to 👍.", 1800000071.0),
        ("reaction_joined", "👩🏽‍💻", "Changed reaction to 👩🏽‍💻.", 1800000072.0),
    ]
    for name, emoji, content, timestamp in cases:
        fields = {LXMF.FIELD_REACTION: {LXMF.REACTION_TO: target, LXMF.REACTION_CONTENT: emoji.encode("utf-8")}}
        message = pack(bob_delivery, alice_delivery, content, fields, timestamp)
        vectors.append(vector(name, "reaction", message, alice, alice_delivery, bob_delivery, target, emoji=emoji))

    fields = {LXMF.FIELD_CUSTOM_TYPE: REMOVAL_TYPE, LXMF.FIELD_CUSTOM_DATA: msgpack.packb([REMOVAL_KIND, target])}
    message = pack(bob_delivery, alice_delivery, "Removed a reaction.", fields, 1800000080.0)
    vectors.append(vector("removal", "removal", message, alice, alice_delivery, bob_delivery, target))
    return vectors


def main():
    output = sys.argv[1] if len(sys.argv) > 1 else OUTPUT
    work = tempfile.mkdtemp(prefix="rnskit-reply-vectors-")
    try:
        with open(os.path.join(work, "config"), "w") as config:
            config.write("[reticulum]\n  enable_transport = No\n  share_instance = No\n\n[logging]\n  loglevel = 2\n\n[interfaces]\n")
        RNS.Reticulum(configdir=work, loglevel=RNS.LOG_ERROR)
        assert (LXMF.FIELD_REPLY_TO, LXMF.FIELD_REPLY_QUOTE, LXMF.FIELD_REACTION) == (0x30, 0x31, 0x40)
        assert (LXMF.REACTION_TO, LXMF.REACTION_CONTENT) == (0x00, 0x01)
        vectors = {
            "generator": "tools/gen_reply_reaction_vectors.py",
            "versions": {"rns": RNS.__version__, "lxmf": LXMF.__version__, "python": sys.version.split()[0]},
            "removal_type": REMOVAL_TYPE,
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
