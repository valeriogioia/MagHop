#!/usr/bin/env python3
# MagHop - Copyright (c) 2026 Valerio Gioia
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

"""Generates the vectors of the receiving side of opportunistic LXMF delivery
in Tests/RNSKitTests/Fixtures/opportunistic_vectors.json from the reference
implementations (RNS 1.6.2, LXMF 1.3.2).

Usage, from the repository root:

    tools/.venv/bin/python tools/gen_opportunistic_vectors.py [output.json]

Each vector is one encrypted DATA packet that an LXMF sender transmits by
opportunistic delivery, as the recipient receives it after one transport hop,
together with what the recipient's reference stack makes of it: the decrypted
data (`RNS.Destination.receive`), the LXMF message that
`LXMF.LXMRouter.delivery_packet` and `lxmf_delivery` unpack from it, and the
delivery proof that `RNS.Packet.prove` sends back (`RNS.Identity.prove`, with
the default implicit proofs).

The randomness of the sender (ephemeral keys and initialization vectors) is
replaced by deterministic bytes, as in gen_lxmf_vectors.py, so the vectors are
reproducible. Ed25519 signatures of the reference are deterministic.

Nothing is sent anywhere: a Reticulum instance is started with no interfaces
in a temporary directory, only because packets and destinations need one.
"""

import json
import os
import shutil
import sys
import tempfile

import RNS
import LXMF
from LXMF.LXMessage import LXMessage
from RNS.Cryptography import X25519PrivateKey

import gen_lxmf_vectors as base

OUTPUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Tests", "RNSKitTests", "Fixtures",
                      "opportunistic_vectors.json")

hexlify = base.hexlify
deterministic_bytes = base.deterministic_bytes


def opportunistic_vectors():
    vectors = []
    sender = base.identity_from_label("opportunistic-sender")
    recipient = base.identity_from_label("opportunistic-recipient")
    source = RNS.Destination(sender, RNS.Destination.OUT, RNS.Destination.SINGLE, "lxmf", "delivery")
    outbound = RNS.Destination(recipient, RNS.Destination.OUT, RNS.Destination.SINGLE, "lxmf", "delivery")
    # The recipient side: our own delivery destination, which holds the private key.
    inbound = RNS.Destination(recipient, RNS.Destination.IN, RNS.Destination.SINGLE, "lxmf", "delivery")
    assert inbound.hash == outbound.hash
    # The recipient knows the sender from an announce, so the signature can be checked.
    RNS.Identity.remember(None, source.hash, sender.get_public_key(), None)

    ratchet_private = deterministic_bytes("opportunistic-ratchet", 32)
    ratchet_public = X25519PrivateKey.from_private_bytes(ratchet_private).public_key().public_bytes()

    cases = [
        ("identity_key", "", "Ciao! Opportunistic delivery to the identity key.", 1796900100.25, None),
        ("utf8_title", "Titolo ✓", "Contenuto con accenti: è à ù", 1796900200.5, None),
        ("to_ratchet", "", "Encrypted to an announced ratchet", 1796900300.75, ratchet_public),
    ]
    for name, title, content, timestamp, ratchet in cases:
        # Forget any ratchet of an earlier case, then remember the one of this case.
        RNS.Identity.known_ratchets.pop(outbound.hash, None)
        if ratchet is not None:
            RNS.Identity.known_ratchets[outbound.hash] = ratchet

        message = LXMessage(outbound, source, content, title, desired_method=LXMessage.OPPORTUNISTIC)
        message.timestamp = timestamp
        message.pack()
        assert message.method == LXMessage.OPPORTUNISTIC

        ephemeral = deterministic_bytes(f"opportunistic-ephemeral-{name}", 32)
        iv = deterministic_bytes(f"opportunistic-iv-{name}", 16)
        packet = RNS.Packet(outbound, message.packed[LXMessage.DESTINATION_LENGTH:], create_receipt=False)
        with base.fixed_ephemeral(ephemeral), base.fixed_iv(iv):
            packet.pack()
        sent = packet.raw
        packet_hash = packet.get_hash()

        # As the recipient receives it from its transport node: HEADER_1, one hop.
        received = sent[:1] + bytes([1]) + sent[2:]
        parsed = RNS.Packet(None, received)
        assert parsed.unpack()
        assert parsed.get_hash() == packet_hash
        assert parsed.hops == 1 and parsed.header_type == RNS.Packet.HEADER_1

        ratchets = [ratchet_private] if ratchet is not None else None
        plaintext = recipient.decrypt(parsed.data, ratchets=ratchets, enforce_ratchets=ratchet is not None)
        assert plaintext == message.packed[LXMessage.DESTINATION_LENGTH:]
        if ratchet is not None:
            # The identity key alone must not open a packet made for the ratchet.
            assert recipient.decrypt(parsed.data, ratchets=None) is None

        # LXMRouter.delivery_packet puts the destination hash back in front.
        lxmf_data = inbound.hash + plaintext
        unpacked = LXMessage.unpack_from_bytes(lxmf_data, original_method=LXMessage.OPPORTUNISTIC)
        assert unpacked.signature_validated
        assert unpacked.hash == message.hash
        assert unpacked.content_as_string() == content
        assert unpacked.title_as_string() == title

        # RNS.Identity.prove with implicit proofs (the default): the signature
        # of the packet hash, in a PROOF packet to the truncated packet hash.
        signature = recipient.sign(parsed.packet_hash)
        proof_destination = parsed.generate_proof_destination()
        implicit = RNS.Packet(proof_destination, signature, RNS.Packet.PROOF)
        implicit.pack()
        explicit = RNS.Packet(proof_destination, parsed.packet_hash + signature, RNS.Packet.PROOF)
        explicit.pack()
        assert implicit.header_type == RNS.Packet.HEADER_1
        receipt = RNS.PacketReceipt(packet)
        assert receipt.validate_proof(signature)
        receipt = RNS.PacketReceipt(packet)
        assert receipt.validate_proof(parsed.packet_hash + signature)

        vectors.append({
            "name": name,
            "recipient_private_key": hexlify(recipient.get_private_key()),
            "recipient_public_key": hexlify(recipient.get_public_key()),
            "destination_hash": hexlify(inbound.hash),
            "sender_public_key": hexlify(sender.get_public_key()),
            "source_hash": hexlify(source.hash),
            "ratchet_private_key": hexlify(ratchet_private) if ratchet is not None else None,
            "timestamp": timestamp,
            "title": title,
            "content": content,
            "sent": hexlify(sent),
            "received": hexlify(received),
            "packet_hash": hexlify(packet_hash),
            "plaintext": hexlify(plaintext),
            "lxmf_data": hexlify(lxmf_data),
            "message_hash": hexlify(message.hash),
            "proof_signature": hexlify(signature),
            "implicit_proof": hexlify(implicit.raw),
            "explicit_proof": hexlify(explicit.raw),
        })
    RNS.Identity.known_ratchets.pop(outbound.hash, None)
    return vectors


def main():
    output = sys.argv[1] if len(sys.argv) > 1 else OUTPUT
    work = tempfile.mkdtemp(prefix="rnskit-opportunistic-vectors-")
    try:
        with open(os.path.join(work, "config"), "w") as config:
            config.write("[reticulum]\n  enable_transport = No\n  share_instance = No\n\n[logging]\n  loglevel = 2\n\n[interfaces]\n")
        RNS.Reticulum(configdir=work, loglevel=RNS.LOG_ERROR)
        vectors = {
            "generator": "tools/gen_opportunistic_vectors.py",
            "versions": {"rns": RNS.__version__, "lxmf": LXMF.__version__, "python": sys.version.split()[0]},
            "use_implicit_proof": RNS.Reticulum.should_use_implicit_proof(),
            "opportunistic": opportunistic_vectors(),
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
