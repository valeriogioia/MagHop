#!/usr/bin/env python3
# MagHop - Copyright (c) 2026 Valerio Gioia
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

"""Generates the token, identity encryption, LXMF message, packet hash, and
proof vectors in Tests/RNSKitTests/Fixtures/lxmf_vectors.json from the
reference implementations (RNS 1.6.2, LXMF 1.3.2).

Usage, from the repository root:

    tools/.venv/bin/python tools/gen_lxmf_vectors.py [output.json]

The randomness the reference draws (initialization vectors and ephemeral
keys) is replaced by deterministic bytes for the duration of one call, so the
vectors come out of the reference code paths themselves and are reproducible.
Ed25519 signatures of the reference are deterministic. Each vector is checked
by the reference before it is written: tokens and encrypted payloads are
decrypted back, messages are unpacked and their signatures validated, and
proofs are validated by a reference packet receipt.

Takes a few seconds. Nothing is sent anywhere: a Reticulum instance is
started with no interfaces in a temporary directory, only because packets and
destinations need one.
"""

import contextlib
import hashlib
import json
import os
import shutil
import sys
import tempfile

import RNS
import LXMF
from LXMF.LXMessage import LXMessage
import LXMF.LXStamper as LXStamper
from RNS.Cryptography import X25519PrivateKey
from RNS.Cryptography.Token import Token
import RNS.vendor.umsgpack as msgpack

OUTPUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Tests", "RNSKitTests", "Fixtures", "lxmf_vectors.json")

TOKEN_MODULE = sys.modules["RNS.Cryptography.Token"]
IDENTITY_MODULE = sys.modules["RNS.Identity"]


def hexlify(value):
    """Lowercase hexadecimal of bytes, or None."""
    return None if value is None else value.hex()


def deterministic_bytes(label, length):
    """Reproducible pseudo-random bytes derived from a label."""
    out = b""
    counter = 0
    while len(out) < length:
        out += hashlib.sha256(f"{label}:{counter}".encode()).digest()
        counter += 1
    return out[:length]


class _FixedRandom:
    """Stands in for the os module of the token code: urandom returns fixed bytes."""

    def __init__(self, data):
        self.data = data

    def urandom(self, length):
        assert length == len(self.data), f"unexpected urandom({length})"
        return self.data


@contextlib.contextmanager
def fixed_iv(iv):
    """Makes Token.encrypt use the given initialization vector."""
    original = TOKEN_MODULE.os
    TOKEN_MODULE.os = _FixedRandom(iv)
    try:
        yield
    finally:
        TOKEN_MODULE.os = original


class _FixedEphemeral:
    """Stands in for X25519PrivateKey in the identity code: generate returns a fixed key."""

    def __init__(self, private_bytes):
        self.private_bytes = private_bytes

    def generate(self):
        return X25519PrivateKey.from_private_bytes(self.private_bytes)


@contextlib.contextmanager
def fixed_ephemeral(private_bytes):
    """Makes Identity.encrypt use the given ephemeral X25519 private key."""
    original = IDENTITY_MODULE.X25519PrivateKey
    IDENTITY_MODULE.X25519PrivateKey = _FixedEphemeral(private_bytes)
    try:
        yield
    finally:
        IDENTITY_MODULE.X25519PrivateKey = original


def identity_from_label(label):
    """An identity whose private key is derived from a label."""
    identity = RNS.Identity.from_bytes(deterministic_bytes(label, 64))
    assert identity is not None
    return identity


def token_vectors():
    vectors = []
    cases = [
        ("aes256_empty", 64, b""),
        ("aes256_one_byte", 64, b"\x00"),
        ("aes256_fifteen", 64, b"fifteen bytes.."),
        ("aes256_one_block", 64, b"sixteen bytes..."),
        ("aes256_seventeen", 64, b"seventeen bytes.."),
        ("aes256_utf8", 64, "Questo è il primo messaggio ✓".encode("utf-8")),
        ("aes256_long", 64, deterministic_bytes("token-long", 300)),
        ("aes128_short", 32, b"AES-128 with a 32-byte key"),
    ]
    for name, key_length, plaintext in cases:
        key = deterministic_bytes(f"token-key-{name}", key_length)
        iv = deterministic_bytes(f"token-iv-{name}", 16)
        token = Token(key)
        with fixed_iv(iv):
            ciphertext = token.encrypt(plaintext)
        assert ciphertext[:16] == iv
        assert Token(key).decrypt(ciphertext) == plaintext
        vectors.append({
            "name": name,
            "key": hexlify(key),
            "iv": hexlify(iv),
            "plaintext": hexlify(plaintext),
            "token": hexlify(ciphertext),
        })
    return vectors


def identity_encryption_vectors():
    vectors = []
    recipient = identity_from_label("encryption-recipient")
    ratchet_private = deterministic_bytes("encryption-ratchet", 32)
    ratchet_public = X25519PrivateKey.from_private_bytes(ratchet_private).public_key().public_bytes()
    cases = [
        ("to_identity_key", None, b"Encrypted to the X25519 key of the identity."),
        ("to_ratchet", ratchet_public, "Encrypted to a ratchet ✓".encode("utf-8")),
        ("to_ratchet_empty", ratchet_public, b""),
    ]
    for name, ratchet, plaintext in cases:
        ephemeral = deterministic_bytes(f"encryption-ephemeral-{name}", 32)
        iv = deterministic_bytes(f"encryption-iv-{name}", 16)
        public_only = RNS.Identity(create_keys=False)
        public_only.load_public_key(recipient.get_public_key())
        with fixed_ephemeral(ephemeral), fixed_iv(iv):
            token = public_only.encrypt(plaintext, ratchet=ratchet)
        ratchets = [ratchet_private] if ratchet else None
        assert recipient.decrypt(token, ratchets=ratchets, enforce_ratchets=ratchet is not None) == plaintext
        if ratchet:
            # The identity key alone must not open a token made for the ratchet.
            assert recipient.decrypt(token, ratchets=None) is None
        vectors.append({
            "name": name,
            "recipient_private_key": hexlify(recipient.get_private_key()),
            "recipient_public_key": hexlify(recipient.get_public_key()),
            "recipient_hash": hexlify(recipient.hash),
            "ratchet_private_key": hexlify(ratchet_private) if ratchet else None,
            "ratchet_public_key": hexlify(ratchet),
            "ratchet_id": hexlify(RNS.Identity._get_ratchet_id(ratchet)) if ratchet else None,
            "ephemeral_private_key": hexlify(ephemeral),
            "iv": hexlify(iv),
            "plaintext": hexlify(plaintext),
            "token": hexlify(token),
        })
    return vectors


def lxmf_message_vectors():
    vectors = []
    sender = identity_from_label("lxmf-sender")
    recipient = identity_from_label("lxmf-recipient")
    source = RNS.Destination(sender, RNS.Destination.OUT, RNS.Destination.SINGLE, "lxmf", "delivery")
    destination = RNS.Destination(recipient, RNS.Destination.OUT, RNS.Destination.SINGLE, "lxmf", "delivery")
    RNS.Identity.remember(None, source.hash, sender.get_public_key(), None)
    RNS.Identity.remember(None, destination.hash, recipient.get_public_key(), None)

    cases = [
        ("italian_no_title", "", "Ciao Valerio! Questo è il primo messaggio inviato da RNSKit, il client Reticulum in Swift.",
         1796900000.123456, None),
        ("title_and_content", "Subject ✓", "Body text", 1700000000.5, None),
        ("empty", "", "", 1800000000.0, None),
        ("stamped", "", "A message with a stamp", 1796900001.25, 8),
    ]
    for name, title, content, timestamp, stamp_cost in cases:
        message = LXMessage(destination, source, content, title, desired_method=LXMessage.OPPORTUNISTIC, stamp_cost=stamp_cost)
        message.timestamp = timestamp
        if stamp_cost is not None:
            message.defer_stamp = False
        message.pack()
        assert message.method == LXMessage.OPPORTUNISTIC

        unpacked = LXMessage.unpack_from_bytes(message.packed, original_method=LXMessage.OPPORTUNISTIC)
        assert unpacked.signature_validated
        assert unpacked.hash == message.hash
        assert unpacked.content_as_string() == content
        assert unpacked.title_as_string() == title
        stamp_value = None
        if stamp_cost is not None:
            assert unpacked.validate_stamp(stamp_cost)
            stamp_value = unpacked.stamp_value

        hashed_part = destination.hash + source.hash + msgpack.packb([timestamp, title.encode("utf-8"), content.encode("utf-8"), {}])
        assert RNS.Identity.full_hash(hashed_part) == message.hash
        vectors.append({
            "name": name,
            "sender_private_key": hexlify(sender.get_private_key()),
            "sender_public_key": hexlify(sender.get_public_key()),
            "recipient_public_key": hexlify(recipient.get_public_key()),
            "source_hash": hexlify(source.hash),
            "destination_hash": hexlify(destination.hash),
            "timestamp": timestamp,
            "title": title,
            "content": content,
            "hashed_part": hexlify(hashed_part),
            "message_hash": hexlify(message.hash),
            "signature": hexlify(message.signature),
            "stamp_cost": stamp_cost,
            "stamp": hexlify(message.stamp),
            "stamp_value": stamp_value,
            "packed": hexlify(message.packed),
            "opportunistic_payload": hexlify(message.packed[LXMessage.DESTINATION_LENGTH:]),
        })
    return vectors


def packet_proof_vectors():
    """An opportunistic packet as the reference sends it, its hash in both
    header forms, and the proofs the recipient answers with."""
    recipient = identity_from_label("proof-recipient")
    destination = RNS.Destination(recipient, RNS.Destination.OUT, RNS.Destination.SINGLE, "lxmf", "delivery")
    transport_id = deterministic_bytes("proof-transport-id", 16)
    ephemeral = deterministic_bytes("proof-ephemeral", 32)
    iv = deterministic_bytes("proof-iv", 16)
    payload = b"payload of an opportunistic packet"

    packet = RNS.Packet(destination, payload, create_receipt=False)
    with fixed_ephemeral(ephemeral), fixed_iv(iv):
        packet.pack()
    header1 = packet.raw
    packet_hash = packet.get_hash()

    # What Transport.outbound sends when the path is more than one hop away.
    header2 = bytes([(RNS.Packet.HEADER_2 << 6) | (RNS.Transport.TRANSPORT << 4) | (header1[0] & 0x0F)]) + header1[1:2] + transport_id + header1[2:]
    parsed = RNS.Packet(None, header2)
    assert parsed.unpack()
    assert parsed.get_hash() == packet_hash
    assert parsed.transport_id == transport_id

    signature = recipient.sign(packet_hash)
    proof_destination = packet.generate_proof_destination()
    implicit = RNS.Packet(proof_destination, signature, RNS.Packet.PROOF)
    implicit.pack()
    explicit = RNS.Packet(proof_destination, packet_hash + signature, RNS.Packet.PROOF)
    explicit.pack()

    receipt = RNS.PacketReceipt(packet)
    assert receipt.validate_proof(signature)
    receipt = RNS.PacketReceipt(packet)
    assert receipt.validate_proof(packet_hash + signature)
    receipt = RNS.PacketReceipt(packet)
    assert not receipt.validate_proof(bytes(64))

    return {
        "recipient_public_key": hexlify(recipient.get_public_key()),
        "destination_hash": hexlify(destination.hash),
        "transport_id": hexlify(transport_id),
        "payload": hexlify(payload),
        "header1": hexlify(header1),
        "header2": hexlify(header2),
        "packet_hash": hexlify(packet_hash),
        "truncated_packet_hash": hexlify(packet.truncated_packet_hash if hasattr(packet, "truncated_packet_hash") else packet_hash[:16]),
        "signature": hexlify(signature),
        "implicit_proof": hexlify(implicit.raw),
        "explicit_proof": hexlify(explicit.raw),
    }


def main():
    output = sys.argv[1] if len(sys.argv) > 1 else OUTPUT
    work = tempfile.mkdtemp(prefix="rnskit-lxmf-vectors-")
    try:
        with open(os.path.join(work, "config"), "w") as config:
            config.write("[reticulum]\n  enable_transport = No\n  share_instance = No\n\n[logging]\n  loglevel = 2\n\n[interfaces]\n")
        RNS.Reticulum(configdir=work, loglevel=RNS.LOG_ERROR)
        vectors = {
            "generator": "tools/gen_lxmf_vectors.py",
            "versions": {"rns": RNS.__version__, "lxmf": LXMF.__version__, "python": sys.version.split()[0]},
            "tokens": token_vectors(),
            "identity_encryption": identity_encryption_vectors(),
            "lxmf_messages": lxmf_message_vectors(),
            "packet_proof": packet_proof_vectors(),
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
