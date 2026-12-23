#!/usr/bin/env python3
# MagHop - Copyright (c) 2026 Valerio Gioia
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

"""Generates the link vectors in Tests/RNSKitTests/Fixtures/link_vectors.json
from the reference implementations (RNS 1.6.2, LXMF 1.3.2).

Usage, from the repository root:

    tools/.venv/bin/python tools/gen_link_vectors.py [output.json]

The vectors cover the destination (responder) side of a Reticulum link, as an
LXMF delivery destination sees it:

- link requests (with and without MTU signalling, also of a larger MTU, as HEADER_1 and HEADER_2),
  their link ids and key stamp values, one with a key stamp that is too weak;
- the responder's ephemeral key, the shared secret and the derived link key
  (RNS.Link.handshake), and the link proof the reference sends (RNS.Link.prove);
- link packets carrying an RTT measurement, an LXMF message (with and without
  an LXMF stamp), a keepalive, a resource advertisement, a close, and
  LINKIDENTIFY packets (genuine, from another identity, and forged), each with
  its decryption; the packet proof the reference answers a data packet with
  (RNS.Link.prove_packet) and the resource reject (RNS.Resource.reject).

The randomness the reference draws (ephemeral keys and initialization vectors)
is replaced by deterministic bytes for the duration of one call, so the
vectors come out of the reference code paths and are reproducible. Ed25519
signatures of the reference are deterministic.

Nothing is sent anywhere: a Reticulum instance is started with no interfaces
in a temporary directory, and every packet the reference tries to send is
captured instead.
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
from RNS.Cryptography import X25519PrivateKey
import RNS.vendor.umsgpack as umsgpack
from RNS.Stamps import stamp_valid, stamp_value

OUTPUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Tests", "RNSKitTests", "Fixtures", "link_vectors.json")

TOKEN_MODULE = sys.modules["RNS.Cryptography.Token"]
LINK_MODULE = sys.modules["RNS.Link"]

LINK_COST = 12.5


def hexlify(value):
    """Lowercase hexadecimal of bytes, or None."""
    return None if value is None else bytes(value).hex()


def deterministic_bytes(label, length):
    """Reproducible pseudo-random bytes derived from a label."""
    out = b""
    counter = 0
    while len(out) < length:
        out += hashlib.sha256(f"link:{label}:{counter}".encode()).digest()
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
    """Stands in for X25519PrivateKey in the link code: generate returns a fixed key."""

    def __init__(self, private_bytes):
        self.private_bytes = private_bytes

    def generate(self):
        return X25519PrivateKey.from_private_bytes(self.private_bytes)

    def from_private_bytes(self, data):
        return X25519PrivateKey.from_private_bytes(data)


@contextlib.contextmanager
def fixed_link_ephemeral(private_bytes):
    """Makes the responder side of RNS.Link use the given ephemeral X25519 key."""
    original = LINK_MODULE.X25519PrivateKey
    LINK_MODULE.X25519PrivateKey = _FixedEphemeral(private_bytes)
    try:
        yield
    finally:
        LINK_MODULE.X25519PrivateKey = original


class Capture:
    """Replaces RNS.Transport.outbound: records the raw bytes of every packet
    the reference tries to send and reports it as sent."""

    def __init__(self):
        self.packets = []

    def __call__(self, packet):
        self.packets.append(packet)
        packet.sent = True
        return True

    def take(self):
        """Returns the captured packets and forgets them."""
        packets, self.packets = self.packets, []
        return packets


def identity_from_label(label):
    """An identity whose private key is derived from a label."""
    identity = RNS.Identity.from_bytes(deterministic_bytes(label, 64))
    assert identity is not None
    return identity


def stamped_initiator_key(label, material, want_valid):
    """A deterministic initiator X25519 key whose key stamp meets (or misses) LINK_COST.

    The reference initiator searches random keys with generate_stamped_key;
    this does the same search over deterministic candidates.
    """
    for counter in range(1_000_000):
        private_bytes = deterministic_bytes(f"{label}:{counter}", 32)
        public_bytes = X25519PrivateKey.from_private_bytes(private_bytes).public_key().public_bytes()
        if stamp_valid(public_bytes, LINK_COST, material) == want_valid:
            return private_bytes, public_bytes
    raise RuntimeError("no key found")


def parse(raw):
    """Parses raw bytes as the reference does on reception."""
    packet = RNS.Packet(None, raw)
    assert packet.unpack()
    return packet


def header2(raw, transport_id):
    """The same packet in transport: HEADER_2 with a transport id, as the initiator sends it."""
    flags = (RNS.Packet.HEADER_2 << 6) | (RNS.Transport.TRANSPORT << 4) | (raw[0] & 0x0F)
    return bytes([flags, raw[1]]) + transport_id + raw[2:]


def with_hops(raw, hops):
    """The packet with another hop count, as a transport node delivers it."""
    return bytes([raw[0], hops]) + raw[2:]


def link_vectors(capture):
    recipient = identity_from_label("recipient")
    sender = identity_from_label("sender")
    destination = RNS.Destination(recipient, RNS.Destination.IN, RNS.Destination.SINGLE, "lxmf", "delivery")
    destination.set_link_cost(LINK_COST)
    assert destination.get_link_cost() == LINK_COST
    out_destination = RNS.Destination(recipient, RNS.Destination.OUT, RNS.Destination.SINGLE, "lxmf", "delivery")
    source = RNS.Destination(sender, RNS.Destination.OUT, RNS.Destination.SINGLE, "lxmf", "delivery")
    RNS.Identity.remember(None, source.hash, sender.get_public_key(), None)
    RNS.Identity.remember(None, destination.hash, recipient.get_public_key(), None)
    transport_id = deterministic_bytes("transport-id", 16)

    # The initiator's signing key is a fresh Ed25519 key in the reference; here it is fixed.
    initiator_signing = RNS.Cryptography.Ed25519PrivateKey.from_private_bytes(deterministic_bytes("initiator-signing", 32))
    initiator_signing_public = initiator_signing.public_key().public_bytes()
    material = destination.hash + initiator_signing_public

    requests = []
    cases = [
        ("signalled_mtu_500", True, 500, True),
        ("no_signalling", True, None, True),
        ("weak_stamp", False, 500, False),
        ("signalled_mtu_16384", True, 16384, True),
    ]
    main_link = None
    for name, want_valid, mtu, accepted in cases:
        initiator_private, initiator_public = stamped_initiator_key(f"initiator-{name}", material, want_valid)
        signalling = RNS.Link.signalling_bytes(mtu, RNS.Link.MODE_AES256_CBC) if mtu else b""
        request_data = initiator_public + initiator_signing_public + signalling
        request = RNS.Packet(out_destination, request_data, packet_type=RNS.Packet.LINKREQUEST)
        request.pack()
        sent_raw = request.raw
        # A transport node one hop away delivers it as HEADER_1 with one hop.
        received_raw = with_hops(sent_raw, 1)
        transported_raw = header2(sent_raw, transport_id)

        received = parse(received_raw)
        received.destination = destination
        link_id = RNS.Link.link_id_from_lr_packet(received)
        assert link_id == RNS.Link.link_id_from_lr_packet(parse(transported_raw))
        assert link_id == RNS.Link.link_id_from_lr_packet(parse(sent_raw))
        value = stamp_value(material, initiator_public)
        assert stamp_valid(initiator_public, LINK_COST, material) == want_valid

        responder_private = deterministic_bytes(f"responder-ephemeral-{name}", 32)
        responder_public = X25519PrivateKey.from_private_bytes(responder_private).public_key().public_bytes()
        capture.take()
        with fixed_link_ephemeral(responder_private):
            link = RNS.Link.validate_request(destination, received.data, received)
        sent = capture.take()

        vector = {
            "name": name,
            "accepted": accepted,
            "link_cost": LINK_COST,
            "request_sent": hexlify(sent_raw),
            "request_received": hexlify(received_raw),
            "request_transported": hexlify(transported_raw),
            "initiator_private_key": hexlify(initiator_private),
            "initiator_public_key": hexlify(initiator_public),
            "initiator_signing_public_key": hexlify(initiator_signing_public),
            "stamp_material": hexlify(material),
            "stamp_value": value,
            "link_id": hexlify(link_id),
            "responder_ephemeral_private_key": hexlify(responder_private),
            "responder_ephemeral_public_key": hexlify(responder_public),
        }
        if accepted:
            assert link is not None
            assert link.link_id == link_id
            assert len(sent) == 1
            proof = sent[0]
            proof_signalling = RNS.Link.signalling_bytes(link.mtu, link.mode)
            signed_data = link_id + responder_public + recipient.get_public_key()[32:] + proof_signalling
            assert recipient.validate(proof.data[:64], signed_data)
            vector.update({
                "mtu": link.mtu,
                "mode": link.mode,
                "shared_key": hexlify(link.shared_key),
                "derived_key": hexlify(link.derived_key),
                "proof_signalling": hexlify(proof_signalling),
                "proof_signed_data": hexlify(signed_data),
                "proof": hexlify(proof.raw),
            })
            if main_link is None:
                main_link = link
        else:
            assert link is None
            assert sent == []
        requests.append(vector)

    link = main_link
    derived_key = link.derived_key

    def link_packet(name, data, context=RNS.Packet.NONE, encrypted=True):
        """A packet on the link, packed by the reference, with a fixed IV when encrypted."""
        packet = RNS.Packet(link, data, context=context)
        if encrypted:
            with fixed_iv(deterministic_bytes(f"iv-{name}", 16)):
                packet.pack()
        else:
            packet.pack()
        return packet

    packets = []

    rtt_plaintext = umsgpack.packb(0.0421875)
    rtt = link_packet("rtt", rtt_plaintext, context=RNS.Packet.LRRTT)
    packets.append({"name": "rtt", "context": RNS.Packet.LRRTT, "raw": hexlify(rtt.raw), "plaintext": hexlify(rtt_plaintext)})
    # The responder activates the link when the RTT packet arrives (RNS.Link.rtt_packet).
    received_rtt = parse(rtt.raw)
    received_rtt.link = link
    link.receive(received_rtt)
    assert link.status == RNS.Link.ACTIVE
    assert link.rtt >= 0.0421875

    keepalive = link_packet("keepalive", bytes([0xFF]), context=RNS.Packet.KEEPALIVE, encrypted=False)
    keepalive_reply = link_packet("keepalive-reply", bytes([0xFE]), context=RNS.Packet.KEEPALIVE, encrypted=False)
    packets.append({"name": "keepalive", "context": RNS.Packet.KEEPALIVE, "raw": hexlify(keepalive.raw), "plaintext": "ff"})
    packets.append({"name": "keepalive_reply", "context": RNS.Packet.KEEPALIVE, "raw": hexlify(keepalive_reply.raw), "plaintext": "fe"})

    close = link_packet("close", link.link_id, context=RNS.Packet.LINKCLOSE)
    packets.append({"name": "close", "context": RNS.Packet.LINKCLOSE, "raw": hexlify(close.raw), "plaintext": hexlify(link.link_id)})

    # Resource advertisement of a message too large for one packet, and the reject.
    big = deterministic_bytes("resource-data", 2000)
    resource = RNS.Resource(big, link, advertise=False, auto_compress=False)
    advertisement = RNS.ResourceAdvertisement(resource).pack()
    capture.take()
    adv_packet = link_packet("resource-adv", advertisement, context=RNS.Packet.RESOURCE_ADV)
    received_adv = parse(adv_packet.raw)
    received_adv.link = link
    received_adv.plaintext = link.decrypt(received_adv.data)
    with fixed_iv(deterministic_bytes("iv-resource-reject", 16)):
        RNS.Resource.reject(received_adv)
    reject = capture.take()
    assert len(reject) == 1
    packets.append({
        "name": "resource_advertisement",
        "context": RNS.Packet.RESOURCE_ADV,
        "raw": hexlify(adv_packet.raw),
        "plaintext": hexlify(advertisement),
        "resource_hash": hexlify(resource.hash),
        "transfer_size": resource.size,
        "data_size": resource.total_size,
        "reject": hexlify(reject[0].raw),
    })

    # LINKIDENTIFY packets. The genuine ones come from RNS.Link.identify, which
    # only an initiator may call: the responder link is flagged as initiator
    # for the duration of the call. The forged one carries another key with
    # the sender's signature. The responder link receives the forged packet,
    # which it must ignore, then the sender's, which it must accept.
    stranger = identity_from_label("stranger")

    def identify_packet(name, identity):
        """The LINKIDENTIFY packet RNS.Link.identify sends for an identity."""
        capture.take()
        link.initiator = True
        try:
            with fixed_iv(deterministic_bytes(f"iv-{name}", 16)):
                link.identify(identity)
        finally:
            link.initiator = False
        sent = capture.take()
        assert len(sent) == 1
        return sent[0]

    identify = identify_packet("identify", sender)
    identify_stranger = identify_packet("identify-stranger", stranger)
    sender_signature = sender.sign(link.link_id + sender.get_public_key())
    forged_plaintext = stranger.get_public_key() + sender_signature
    identify_forged = link_packet("identify-forged", forged_plaintext, context=RNS.Packet.LINKIDENTIFY)
    assert link.get_remote_identity() is None
    received_forged = parse(identify_forged.raw)
    received_forged.link = link
    link.receive(received_forged)
    assert link.get_remote_identity() is None
    received_identify = parse(identify.raw)
    received_identify.link = link
    link.receive(received_identify)
    assert link.get_remote_identity() is not None
    assert link.get_remote_identity().hash == sender.hash
    stranger_plaintext = link.decrypt(parse(identify_stranger.raw).data)
    assert stranger.validate(stranger_plaintext[64:], link.link_id + stranger.get_public_key())
    for name, packet, identity in [
        ("identify", identify, sender),
        ("identify_stranger", identify_stranger, stranger),
        ("identify_forged", identify_forged, None),
    ]:
        packets.append({
            "name": name,
            "context": RNS.Packet.LINKIDENTIFY,
            "raw": hexlify(packet.raw),
            "plaintext": hexlify(link.decrypt(parse(packet.raw).data)),
            "identity_hash": hexlify(identity.hash) if identity else None,
            "identity_lxmf_delivery_hash": hexlify(RNS.Destination.hash(identity, "lxmf", "delivery")) if identity else None,
        })

    messages = []
    message_cases = [
        ("short", "", "Ciao! A short message over a link ✓", 1796900000.25, None),
        ("titled", "Title", "Body", 1700000000.5, None),
        ("stamped", "", "A message with an LXMF stamp", 1796900001.75, 4),
    ]
    for name, title, content, timestamp, stamp_cost in message_cases:
        message = LXMessage(out_destination, source, content, title, desired_method=LXMessage.DIRECT, stamp_cost=stamp_cost)
        message.timestamp = timestamp
        if stamp_cost is not None:
            message.defer_stamp = False
        message.pack()
        assert message.representation == LXMessage.PACKET
        unpacked = LXMessage.unpack_from_bytes(message.packed)
        assert unpacked.signature_validated
        assert unpacked.hash == message.hash

        packet = link_packet(f"message-{name}", message.packed)
        received = parse(packet.raw)
        assert link.decrypt(received.data) == message.packed
        capture.take()
        link.prove_packet(received)
        proof = capture.take()
        assert len(proof) == 1
        assert proof[0].data[:32] == received.packet_hash
        assert recipient.validate(proof[0].data[32:], received.packet_hash)
        messages.append({
            "name": name,
            "raw": hexlify(packet.raw),
            "raw_transported": hexlify(header2(packet.raw, transport_id)),
            "packet_hash": hexlify(received.packet_hash),
            "lxmf": hexlify(message.packed),
            "destination_hash": hexlify(out_destination.hash),
            "source_hash": hexlify(source.hash),
            "sender_public_key": hexlify(sender.get_public_key()),
            "timestamp": timestamp,
            "title": title,
            "content": content,
            "message_hash": hexlify(message.hash),
            "signature": hexlify(message.signature),
            "stamp": hexlify(message.stamp),
            "proof": hexlify(proof[0].raw),
        })

    # The close packet tears the link down on the responder (RNS.Link.teardown_packet).
    received_close = parse(close.raw)
    received_close.link = link
    link.receive(received_close)
    assert link.status == RNS.Link.CLOSED

    return {
        "recipient_private_key": hexlify(recipient.get_private_key()),
        "recipient_public_key": hexlify(recipient.get_public_key()),
        "destination_hash": hexlify(destination.hash),
        "transport_id": hexlify(transport_id),
        "link_id": hexlify(link.link_id),
        "derived_key": hexlify(derived_key),
        "requests": requests,
        "packets": packets,
        "messages": messages,
    }


def key_stamp_vectors():
    """Values of key stamps, as stamp_value and stamp_valid compute them."""
    vectors = []
    for index in range(8):
        material = deterministic_bytes(f"key-stamp-material-{index}", 48)
        stamp = deterministic_bytes(f"key-stamp-{index}", 32)
        vectors.append({
            "material": hexlify(material),
            "stamp": hexlify(stamp),
            "value": stamp_value(material, stamp),
            "valid_at_link_cost": stamp_valid(stamp, LINK_COST, material),
            "valid_at_3_25": stamp_valid(stamp, 3.25, material),
        })
    return vectors


def signalling_vectors():
    vectors = []
    for mtu in [500, 1064, 262144, 0x1FFFFF]:
        vectors.append({
            "mtu": mtu,
            "mode": RNS.Link.MODE_AES256_CBC,
            "bytes": hexlify(RNS.Link.signalling_bytes(mtu, RNS.Link.MODE_AES256_CBC)),
        })
    return vectors


def main():
    output = sys.argv[1] if len(sys.argv) > 1 else OUTPUT
    work = tempfile.mkdtemp(prefix="rnskit-link-vectors-")
    try:
        with open(os.path.join(work, "config"), "w") as config:
            config.write("[reticulum]\n  enable_transport = No\n  share_instance = No\n\n[logging]\n  loglevel = 2\n\n[interfaces]\n")
        RNS.Reticulum(configdir=work, loglevel=RNS.LOG_ERROR)
        capture = Capture()
        RNS.Transport.outbound = capture
        vectors = {
            "generator": "tools/gen_link_vectors.py",
            "versions": {"rns": RNS.__version__, "lxmf": LXMF.__version__, "python": sys.version.split()[0]},
            "link": link_vectors(capture),
            "key_stamps": key_stamp_vectors(),
            "signalling": signalling_vectors(),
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
