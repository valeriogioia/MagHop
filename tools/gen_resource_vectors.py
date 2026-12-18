#!/usr/bin/env python3
# MagHop - Copyright (c) 2026 Valerio Gioia
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

"""Generates the vectors in Tests/RNSKitTests/Fixtures/resource_vectors.json
from the reference implementations (RNS 1.6.2, LXMF 1.3.2).

Usage, from the repository root:

    tools/.venv/bin/python tools/gen_resource_vectors.py [output.json]

The vectors cover the initiator side of a Reticulum link and the traffic of
an established link in both directions:

- the link request of an initiator (RNS.Link with a destination), with a
  stamped ephemeral key for the announced link cost, the link proof of the
  destination, the derived key, and the RTT packet the initiator sends;
- packet proofs on both sides (the destination signs with its identity, the
  initiator with its ephemeral link key), a keepalive, a LINKIDENTIFY and a
  LINKCLOSE from the initiator;
- requests (RNS.Link.request) in one packet and as a resource, the response
  packet, and a response large enough to come as a compressed resource;
- resources (RNS.Resource): the advertisement, the parts, the hashmap update
  of a resource with more parts than one advertisement lists, the part request
  of the reference receiver, and the proof; with metadata, and compressed;
- bzip2 streams made by Python's bz2 module, which the reference uses to
  compress resources;
- where LXMF delivers a message in one link packet and where as a resource.

The randomness the reference draws (keys, initialization vectors, resource
random hashes) is replaced by deterministic bytes, so the vectors come out of
the reference code paths and are reproducible. Data that the tests can
rebuild (see `deterministic_bytes` and `text_data`) is described rather than
stored, to keep the fixture small.

Nothing is sent anywhere: a Reticulum instance is started with no interfaces
in a temporary directory, and every packet the reference tries to send is
captured instead.
"""

import bz2
import contextlib
import hashlib
import json
import os
import shutil
import sys
import tempfile
import time

import RNS
import LXMF
from LXMF.LXMessage import LXMessage
from RNS.Cryptography import X25519PrivateKey, Ed25519PrivateKey
import RNS.vendor.umsgpack as umsgpack
from RNS.Stamps import stamp_valid, stamp_value

OUTPUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Tests", "RNSKitTests", "Fixtures", "resource_vectors.json")

TOKEN_MODULE = sys.modules["RNS.Cryptography.Token"]
LINK_MODULE = sys.modules["RNS.Link"]

LINK_COST = 12.5


def hexlify(value):
    """Lowercase hexadecimal of bytes, or None."""
    return None if value is None else bytes(value).hex()


def sha256(data):
    """Hexadecimal SHA-256 of bytes."""
    return hashlib.sha256(data).hexdigest()


def deterministic_bytes(label, length):
    """Reproducible pseudo-random bytes: SHA-256 of "resource:<label>:<counter>", concatenated."""
    out = b""
    counter = 0
    while len(out) < length:
        out += hashlib.sha256(f"resource:{label}:{counter}".encode()).digest()
        counter += 1
    return out[:length]


def text_data(lines):
    """Reproducible text that compresses well: numbered lines of the same sentence."""
    return "".join(f"{index:05d} The quick brown fox jumps over the lazy dog on Reticulum.\n" for index in range(lines)).encode()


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


@contextlib.contextmanager
def fixed_random_hashes(values):
    """Makes RNS.Identity.get_random_hash return the given values in turn
    (padded to 16 bytes; resources keep the first 4)."""
    original = RNS.Identity.get_random_hash
    queue = list(values)

    def next_hash():
        assert queue, "more random hashes drawn than expected"
        return queue.pop(0) + bytes(12)

    RNS.Identity.get_random_hash = staticmethod(next_hash)
    try:
        yield queue
    finally:
        RNS.Identity.get_random_hash = original


class _FixedKeys:
    """Stands in for a key class in the link code: generate returns a fixed key."""

    def __init__(self, cls, private_bytes):
        self.cls = cls
        self.private_bytes = private_bytes

    def generate(self):
        return self.cls.from_private_bytes(self.private_bytes)

    def from_private_bytes(self, data):
        return self.cls.from_private_bytes(data)


@contextlib.contextmanager
def fixed_link_keys(x25519_private, ed25519_private=None):
    """Makes RNS.Link draw the given ephemeral keys."""
    original_x = LINK_MODULE.X25519PrivateKey
    original_ed = LINK_MODULE.Ed25519PrivateKey
    LINK_MODULE.X25519PrivateKey = _FixedKeys(X25519PrivateKey, x25519_private)
    if ed25519_private is not None:
        LINK_MODULE.Ed25519PrivateKey = _FixedKeys(Ed25519PrivateKey, ed25519_private)
    try:
        yield
    finally:
        LINK_MODULE.X25519PrivateKey = original_x
        LINK_MODULE.Ed25519PrivateKey = original_ed


class _FixedClock:
    """Stands in for the time module of the link code: time() returns a fixed value."""

    def __init__(self, value):
        self.value = value

    def time(self):
        return self.value

    def __getattr__(self, name):
        return getattr(time, name)


@contextlib.contextmanager
def fixed_request_time(value):
    """Makes RNS.Link.request stamp requests with the given time."""
    original = LINK_MODULE.time
    LINK_MODULE.time = _FixedClock(value)
    try:
        yield
    finally:
        LINK_MODULE.time = original


class Capture:
    """Replaces RNS.Transport.outbound: records every packet the reference
    tries to send and reports it as sent."""

    def __init__(self):
        self.packets = []

    def __call__(self, packet):
        self.packets.append(packet)
        packet.sent = True
        packet.sent_at = time.time()
        # Receipts as RNS.Transport.outbound creates them, without registering them.
        if (packet.create_receipt and packet.packet_type == RNS.Packet.DATA
                and packet.destination.type != RNS.Destination.PLAIN
                and not (RNS.Packet.KEEPALIVE <= packet.context <= RNS.Packet.LRPROOF)
                and not (RNS.Packet.RESOURCE <= packet.context <= RNS.Packet.RESOURCE_RCL)):
            packet.receipt = RNS.PacketReceipt(packet)
        return True

    def take(self):
        """Returns the captured packets and forgets them."""
        packets, self.packets = self.packets, []
        return packets

    def wait_for(self, predicate, seconds=3.0):
        """Waits for a captured packet that matches, sent from another thread."""
        deadline = time.time() + seconds
        while time.time() < deadline:
            for packet in list(self.packets):
                if predicate(packet):
                    return packet
            time.sleep(0.01)
        raise RuntimeError("packet not sent in time")


def identity_from_label(label):
    """An identity whose private key is derived from a label."""
    identity = RNS.Identity.from_bytes(deterministic_bytes(label, 64))
    assert identity is not None
    return identity


def stamped_key(label, material):
    """A deterministic X25519 key whose key stamp meets LINK_COST, as
    generate_stamped_key would find with random candidates."""
    for counter in range(1_000_000):
        private_bytes = deterministic_bytes(f"{label}:{counter}", 32)
        public_bytes = X25519PrivateKey.from_private_bytes(private_bytes).public_key().public_bytes()
        if stamp_valid(public_bytes, LINK_COST, material):
            return private_bytes, public_bytes
    raise RuntimeError("no key found")


def parse(raw, link=None):
    """Parses raw bytes as the reference does on reception."""
    packet = RNS.Packet(None, raw)
    assert packet.unpack()
    if link is not None:
        packet.link = link
        packet.destination = link
    return packet


def header2(raw, transport_id):
    """The same packet in transport: HEADER_2 with a transport id."""
    flags = (RNS.Packet.HEADER_2 << 6) | (RNS.Transport.TRANSPORT << 4) | (raw[0] & 0x0F)
    return bytes([flags, raw[1]]) + transport_id + raw[2:]


def big_response(path, data, request_id, link_id, remote_identity, requested_at):
    """Request handler whose response needs a resource."""
    return {"items": [text_data(40).decode()] * 3}


def echo_response(path, data, request_id, link_id, remote_identity, requested_at):
    """Request handler that answers with what it got."""
    return [b"echo", data]


def build_link(capture):
    """An initiator link and the destination's link, both from the reference."""
    recipient = identity_from_label("recipient")
    sender = identity_from_label("sender")
    destination = RNS.Destination(recipient, RNS.Destination.IN, RNS.Destination.SINGLE, "lxmf", "delivery")
    destination.set_link_cost(LINK_COST)
    destination.register_request_handler("/echo", echo_response, allow=RNS.Destination.ALLOW_ALL)
    destination.register_request_handler("/big", big_response, allow=RNS.Destination.ALLOW_ALL)
    out_destination = RNS.Destination(recipient, RNS.Destination.OUT, RNS.Destination.SINGLE, "lxmf", "delivery")
    RNS.Identity.remember(None, destination.hash, recipient.get_public_key(), None, lr_cost=LINK_COST)
    assert RNS.Identity.recall_link_cost(destination.hash) == LINK_COST

    signing_private = deterministic_bytes("initiator-signing", 32)
    signing_public = Ed25519PrivateKey.from_private_bytes(signing_private).public_key().public_bytes()
    material = destination.hash + signing_public
    encryption_private, encryption_public = stamped_key("initiator-encryption", material)

    # Keys are drawn at once (not in a stamping thread), and are the stamped ones.
    capture.take()
    stamp_lrs = RNS.Transport.STAMP_LRS
    RNS.Transport.STAMP_LRS = False
    try:
        with fixed_link_keys(encryption_private, signing_private):
            initiator = RNS.Link(out_destination)
    finally:
        RNS.Transport.STAMP_LRS = stamp_lrs
    sent = capture.take()
    assert len(sent) == 1 and sent[0].packet_type == RNS.Packet.LINKREQUEST
    request_raw = sent[0].raw
    assert stamp_valid(encryption_public, LINK_COST, material)

    responder_private = deterministic_bytes("responder-ephemeral", 32)
    received = parse(request_raw)
    received.destination = destination
    with fixed_link_keys(responder_private):
        responder = RNS.Link.validate_request(destination, received.data, received)
    assert responder is not None
    proof = capture.take()
    assert len(proof) == 1
    proof_raw = proof[0].raw

    # The proof arrives 0.25 s after the request, so the RTT packet is reproducible.
    initiator.request_time = 1796900000.0
    with fixed_iv(deterministic_bytes("iv-rtt", 16)), fixed_request_time(1796900000.25):
        initiator.validate_proof(parse(proof_raw))
    assert initiator.rtt == 0.25
    assert initiator.status == RNS.Link.ACTIVE
    rtt_packets = [p for p in capture.take() if p.context == RNS.Packet.LRRTT]
    assert len(rtt_packets) == 1
    rtt_raw = rtt_packets[0].raw
    responder.receive(parse(rtt_raw, responder))
    assert responder.status == RNS.Link.ACTIVE
    assert initiator.derived_key == responder.derived_key
    # Fixed, comfortable RTTs so the resource timers of the reference stay quiet.
    initiator.rtt = responder.rtt = 0.5
    initiator.set_resource_strategy(RNS.Link.ACCEPT_ALL)
    responder.set_resource_strategy(RNS.Link.ACCEPT_ALL)

    vector = {
        "recipient_private_key": hexlify(recipient.get_private_key()),
        "recipient_public_key": hexlify(recipient.get_public_key()),
        "sender_private_key": hexlify(sender.get_private_key()),
        "destination_hash": hexlify(destination.hash),
        "link_cost": LINK_COST,
        "initiator_encryption_private_key": hexlify(encryption_private),
        "initiator_encryption_public_key": hexlify(encryption_public),
        "initiator_signing_private_key": hexlify(signing_private),
        "initiator_signing_public_key": hexlify(signing_public),
        "stamp_value": stamp_value(material, encryption_public),
        "request": hexlify(request_raw),
        "request_transported": hexlify(header2(request_raw, deterministic_bytes("transport-id", 16))),
        "transport_id": hexlify(deterministic_bytes("transport-id", 16)),
        "link_id": hexlify(initiator.link_id),
        "responder_ephemeral_private_key": hexlify(responder_private),
        "proof": hexlify(proof_raw),
        "mtu": initiator.mtu,
        "mdu": initiator.mdu,
        "derived_key": hexlify(initiator.derived_key),
        "rtt_packet": hexlify(rtt_raw),
        "rtt_iv": hexlify(deterministic_bytes("iv-rtt", 16)),
        "rtt": 0.25,
    }
    return initiator, responder, recipient, sender, vector


def link_traffic(capture, initiator, responder, sender, vector):
    """Packets of an established link, from both ends."""
    out = {}

    # A data packet from the destination, proved by the initiator with its link key.
    with fixed_iv(deterministic_bytes("iv-data-to-initiator", 16)):
        packet = RNS.Packet(responder, b"from the destination")
        packet.pack()
    received = parse(packet.raw, initiator)
    capture.take()
    initiator.prove_packet(received)
    proof = capture.take()
    assert len(proof) == 1
    out["data_to_initiator"] = {
        "raw": hexlify(packet.raw),
        "plaintext": hexlify(b"from the destination"),
        "packet_hash": hexlify(received.packet_hash),
        "proof": hexlify(proof[0].raw),
    }

    # A data packet from the initiator, proved by the destination with its identity.
    with fixed_iv(deterministic_bytes("iv-data-to-destination", 16)):
        packet = RNS.Packet(initiator, b"from the initiator")
        packet.pack()
    received = parse(packet.raw, responder)
    capture.take()
    responder.prove_packet(received)
    proof = capture.take()
    assert len(proof) == 1
    out["data_to_destination"] = {
        "raw": hexlify(packet.raw),
        "plaintext": hexlify(b"from the initiator"),
        "packet_hash": hexlify(received.packet_hash),
        "proof": hexlify(proof[0].raw),
    }

    capture.take()
    initiator.send_keepalive()
    keepalive = capture.take()
    assert len(keepalive) == 1
    out["keepalive"] = hexlify(keepalive[0].raw)

    with fixed_iv(deterministic_bytes("iv-identify", 16)):
        initiator.identify(sender)
    identify = capture.take()
    assert len(identify) == 1
    responder.receive(parse(identify[0].raw, responder))
    assert responder.get_remote_identity().hash == sender.hash
    out["identify"] = hexlify(identify[0].raw)
    out["identify_iv"] = hexlify(deterministic_bytes("iv-identify", 16))

    # LINKCLOSE of the initiator, built as RNS.Link.teardown builds it, without closing.
    with fixed_iv(deterministic_bytes("iv-close", 16)):
        close = RNS.Packet(initiator, initiator.link_id, context=RNS.Packet.LINKCLOSE)
        close.pack()
    out["close"] = hexlify(close.raw)
    out["close_iv"] = hexlify(deterministic_bytes("iv-close", 16))
    return out


def request_vectors(capture, initiator, responder):
    """Requests from the initiator and the destination's responses."""
    out = {}

    # A request in one packet, and the response packet.
    capture.take()
    data = {"query": "ciao", "n": 3}
    with fixed_iv(deterministic_bytes("iv-request", 16)), fixed_request_time(1796900100.125):
        receipt = initiator.request("/echo", data, timeout=30)
    sent = capture.take()
    assert len(sent) == 1 and sent[0].context == RNS.Packet.REQUEST
    request_raw = sent[0].raw
    plaintext = initiator.decrypt(parse(request_raw).data)
    unpacked = umsgpack.unpackb(plaintext)
    with fixed_iv(deterministic_bytes("iv-response", 16)):
        responder.receive(parse(request_raw, responder))
    responses = capture.take()
    assert len(responses) == 1 and responses[0].context == RNS.Packet.RESPONSE
    response_raw = responses[0].raw
    response_plaintext = responder.decrypt(parse(response_raw).data)
    assert umsgpack.unpackb(response_plaintext)[0] == receipt.request_id
    out["packet"] = {
        "path": "/echo",
        "path_hash": hexlify(RNS.Identity.truncated_hash(b"/echo")),
        "data": hexlify(umsgpack.packb(data)),
        "timestamp": unpacked[0],
        "iv": hexlify(deterministic_bytes("iv-request", 16)),
        "raw": hexlify(request_raw),
        "plaintext": hexlify(plaintext),
        "request_id": hexlify(receipt.request_id),
        "response_raw": hexlify(response_raw),
        "response_plaintext": hexlify(response_plaintext),
        "response": hexlify(umsgpack.packb([b"echo", data])),
    }

    # A request with a response that comes as a compressed resource.
    capture.take()
    with fixed_iv(deterministic_bytes("iv-request-big", 16)), fixed_request_time(1796900200.25):
        receipt = initiator.request("/big", None, timeout=30)
    sent = capture.take()
    assert len(sent) == 1
    request_raw = sent[0].raw
    unpacked = umsgpack.unpackb(initiator.decrypt(parse(request_raw).data))
    with fixed_iv(deterministic_bytes("iv-response-resource", 16)), fixed_random_hashes([
        deterministic_bytes("response-prefix", 4), deterministic_bytes("response-random-hash", 4)
    ]):
        responder.receive(parse(request_raw, responder))
        # The advertisement is sent from a thread, which registers the resource first.
        advertisement = capture.wait_for(lambda p: p.context == RNS.Packet.RESOURCE_ADV)
        resource = responder.outgoing_resources[-1]
    assert resource.is_response and resource.request_id == receipt.request_id and resource.compressed
    packed_response = umsgpack.packb([receipt.request_id, big_response(None, None, None, None, None, None)])
    out["response_resource"] = {
        "path": "/big",
        "timestamp": unpacked[0],
        "iv": hexlify(deterministic_bytes("iv-request-big", 16)),
        "raw": hexlify(request_raw),
        "request_id": hexlify(receipt.request_id),
        "advertisement": hexlify(advertisement.raw),
        "advertisement_plaintext": hexlify(responder.decrypt(parse(advertisement.raw).data)),
        "parts": [hexlify(part.raw) for part in resource.parts],
        "hash": hexlify(resource.hash),
        "expected_proof": hexlify(resource.expected_proof),
        "packed_response_sha256": sha256(packed_response),
        "packed_response_length": len(packed_response),
        "response": hexlify(umsgpack.packb(big_response(None, None, None, None, None, None))),
    }
    capture.take()

    # A request too large for one packet: it goes as a resource whose id is the hash of the request.
    data = deterministic_bytes("big-request", 600)
    with fixed_iv(deterministic_bytes("iv-request-resource", 16)), fixed_request_time(1796900300.5), fixed_random_hashes([
        deterministic_bytes("request-prefix", 4), deterministic_bytes("request-random-hash", 4)
    ]):
        receipt = initiator.request("/echo", data, timeout=30)
        # The advertisement is sent from a thread, which registers the resource first.
        advertisement = capture.wait_for(lambda p: p.context == RNS.Packet.RESOURCE_ADV)
        resource = initiator.outgoing_resources[-1]
    plaintext = initiator.decrypt(parse(advertisement.raw).data)
    # The request itself: the parts decrypted, without the 4 random bytes in front.
    packed_request = initiator.decrypt(b"".join(part.data for part in resource.parts))[4:]
    assert RNS.Identity.truncated_hash(packed_request) == receipt.request_id
    out["request_resource"] = {
        "path": "/echo",
        "timestamp": umsgpack.unpackb(packed_request)[0],
        "packed_request_sha256": sha256(packed_request),
        "data_label": "big-request",
        "data_length": 600,
        "request_id": hexlify(receipt.request_id),
        "advertisement_plaintext": hexlify(plaintext),
        "hash": hexlify(resource.hash),
    }
    capture.take()
    return out


def resource_vectors(capture, initiator, responder):
    """Resources from the destination to the initiator."""
    cases = [
        ("random_5k", deterministic_bytes("random-5k", 5000), None, False),
        ("random_40k", deterministic_bytes("random-40k", 40000), None, False),
        ("metadata", deterministic_bytes("metadata", 1200), {"name": "file.txt", "size": 1200}, False),
        ("compressed", text_data(300), None, True),
    ]
    vectors = []
    for name, data, metadata, compress in cases:
        prefix = deterministic_bytes(f"{name}-prefix", 4)
        random_hash = deterministic_bytes(f"{name}-random-hash", 4)
        iv = deterministic_bytes(f"{name}-iv", 16)
        capture.take()
        with fixed_iv(iv), fixed_random_hashes([prefix, random_hash]):
            resource = RNS.Resource(data, responder, metadata=metadata, advertise=False, auto_compress=compress)
        assert resource.compressed == compress
        advertisement = RNS.ResourceAdvertisement(resource).pack()
        with fixed_iv(deterministic_bytes(f"{name}-adv-iv", 16)):
            adv_packet = RNS.Packet(responder, advertisement, context=RNS.Packet.RESOURCE_ADV)
            adv_packet.pack()
        parts = b"".join(part.raw for part in resource.parts)

        # The reference receiver: accepts the advertisement and asks for the first window.
        received = parse(adv_packet.raw, initiator)
        received.plaintext = initiator.decrypt(received.data)
        with fixed_iv(deterministic_bytes(f"{name}-req-iv", 16)):
            incoming = RNS.Resource.accept(received)
        requests = [p for p in capture.take() if p.context == RNS.Packet.RESOURCE_REQ]
        assert incoming is not None and len(requests) == 1
        request_plaintext = initiator.decrypt(parse(requests[0].raw).data)
        incoming.cancel()
        capture.take()

        proof_data = resource.hash + resource.expected_proof
        proof = RNS.Packet(initiator, proof_data, packet_type=RNS.Packet.PROOF, context=RNS.Packet.RESOURCE_PRF)
        proof.pack()

        vector = {
            "name": name,
            "data_kind": "text" if compress else "random",
            "data_label": name.replace("_", "-"),
            "data_length": len(data),
            "data_sha256": sha256(data),
            "metadata": hexlify(umsgpack.packb(metadata)) if metadata is not None else None,
            "compressed": resource.compressed,
            "prefix": hexlify(prefix),
            "iv": hexlify(iv),
            "random_hash": hexlify(random_hash),
            "hash": hexlify(resource.hash),
            "expected_proof": hexlify(resource.expected_proof),
            "transfer_size": resource.size,
            "data_size": resource.total_size,
            "part_count": len(resource.parts),
            "advertisement_plaintext": hexlify(advertisement),
            "advertisement": hexlify(adv_packet.raw),
            "parts_sha256": sha256(parts),
            "first_part": hexlify(resource.parts[0].raw),
            "last_part": hexlify(resource.parts[-1].raw),
            "parts": [hexlify(part.raw) for part in resource.parts] if compress else None,
            "request_plaintext": hexlify(request_plaintext),
            "proof": hexlify(proof.raw),
        }

        if len(resource.parts) > RNS.ResourceAdvertisement.HASHMAP_MAX_LEN:
            # The receiver reached the end of the first hashmap segment: it asks
            # for the last parts with the "hashmap exhausted" flag, and the
            # sender answers with the parts and a hashmap update.
            segment = RNS.ResourceAdvertisement.HASHMAP_MAX_LEN
            map_hashes = [part.map_hash for part in resource.parts]
            exhausted = bytes([RNS.Resource.HASHMAP_IS_EXHAUSTED]) + map_hashes[segment - 1] + resource.hash + map_hashes[segment - 2] + map_hashes[segment - 1]
            request_packet = RNS.Packet(initiator, exhausted, context=RNS.Packet.RESOURCE_REQ)
            with fixed_iv(deterministic_bytes(f"{name}-exhausted-iv", 16)):
                request_packet.pack()
            resource.status = RNS.Resource.ADVERTISED
            resource.last_activity = time.time()
            resource.req_sent = time.time()
            resource.adv_sent = time.time()
            capture.take()
            with fixed_iv(deterministic_bytes(f"{name}-hmu-iv", 16)):
                resource.request(exhausted)
            answer = capture.take()
            hmu = [p for p in answer if p.context == RNS.Packet.RESOURCE_HMU]
            sent_parts = [p for p in answer if p.context == RNS.Packet.RESOURCE]
            assert len(hmu) == 1 and len(sent_parts) == 2
            vector["exhausted_request_plaintext"] = hexlify(exhausted)
            vector["exhausted_answer_parts"] = [hexlify(p.raw) for p in sent_parts]
            vector["hashmap_update_plaintext"] = hexlify(responder.decrypt(parse(hmu[0].raw).data))
            resource.cancel()
            capture.take()
        vectors.append(vector)
    return vectors


def bzip2_vectors():
    """Streams made by Python's bz2 module."""
    runs = b"".join(bytes([value]) * (1 + (value * 7) % 300) for value in range(256))
    cases = [
        ("empty", "bytes", b"", 9),
        ("one_byte", "bytes", b"a", 9),
        ("short_text", "bytes", b"Ciao from Reticulum! " * 3, 9),
        ("long_run", "bytes", b"A" * 1000, 9),
        ("runs", "runs", runs, 9),
        ("random", "random", deterministic_bytes("bzip2-random", 3000), 9),
        ("text_multiblock", "text", text_data(4000), 1),
        ("text_level9", "text", text_data(2500), 9),
    ]
    vectors = []
    for name, kind, data, level in cases:
        compressed = bz2.compress(data, level)
        vectors.append({
            "name": name,
            "kind": kind,
            "label": f"bzip2-{name.replace('_', '-')}" if kind == "random" else None,
            "lines": data.count(b"\n") if kind == "text" else None,
            "plain": hexlify(data) if kind == "bytes" else None,
            "length": len(data),
            "sha256": sha256(data),
            "level": level,
            "compressed": hexlify(compressed),
        })
    return vectors


def lxmf_representation_vectors(capture):
    """Where LXMF puts a DIRECT message: one link packet, or a resource."""
    recipient = identity_from_label("recipient")
    sender = identity_from_label("sender")
    destination = RNS.Destination(recipient, RNS.Destination.OUT, RNS.Destination.SINGLE, "lxmf", "delivery")
    source = RNS.Destination(sender, RNS.Destination.OUT, RNS.Destination.SINGLE, "lxmf", "delivery")
    vectors = []
    for length in [1, 200, 318, 319, 320, 321, 1000, 20000]:
        message = LXMessage(destination, source, "x" * length, "", desired_method=LXMessage.DIRECT)
        message.timestamp = 1796900000.5
        message.pack()
        vectors.append({
            "content_length": length,
            "packed_length": len(message.packed),
            "representation": "packet" if message.representation == LXMessage.PACKET else "resource",
        })
    return vectors


def main():
    output = sys.argv[1] if len(sys.argv) > 1 else OUTPUT
    work = tempfile.mkdtemp(prefix="rnskit-resource-vectors-")
    try:
        with open(os.path.join(work, "config"), "w") as config:
            config.write("[reticulum]\n  enable_transport = No\n  share_instance = No\n\n[logging]\n  loglevel = 2\n\n[interfaces]\n")
        RNS.Reticulum(configdir=work, loglevel=RNS.LOG_CRITICAL)
        capture = Capture()
        RNS.Transport.outbound = capture
        initiator, responder, recipient, sender, link = build_link(capture)
        vectors = {
            "generator": "tools/gen_resource_vectors.py",
            "versions": {"rns": RNS.__version__, "lxmf": LXMF.__version__, "python": sys.version.split()[0]},
            "link": link,
            "traffic": link_traffic(capture, initiator, responder, sender, link),
            "requests": request_vectors(capture, initiator, responder),
            "resources": resource_vectors(capture, initiator, responder),
            "bzip2": bzip2_vectors(),
            "lxmf_representation": lxmf_representation_vectors(capture),
        }
        with open(output, "w") as out:
            json.dump(vectors, out, indent=1, ensure_ascii=False)
            out.write("\n")
        print(f"Wrote {output} ({os.path.getsize(output)} bytes)")
    finally:
        shutil.rmtree(work, ignore_errors=True)
    os._exit(0)


if __name__ == "__main__":
    main()
