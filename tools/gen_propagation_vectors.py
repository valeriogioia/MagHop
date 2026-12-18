#!/usr/bin/env python3
# MagHop - Copyright (c) 2026 Valerio Gioia
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

"""Generates the LXMF propagation node vectors in
Tests/RNSKitTests/Fixtures/propagation_vectors.json from the reference
implementations (RNS 1.6.2, LXMF 1.3.2), and checks propagated messages built
by RNSKit with the reference.

Usage, from the repository root:

    tools/.venv/bin/python tools/gen_propagation_vectors.py [output.json]
    tools/.venv/bin/python tools/gen_propagation_vectors.py --validate swift-deposits.json

The vectors cover:

- the application data of `lxmf.propagation` announces, built by
  `LXMRouter.get_propagation_node_app_data` or by hand for older and malformed
  formats, with the verdict of `LXMF.pn_announce_data_is_valid` and the values
  that `LXMFPropagationAnnounceHandler` and `LXMRouter.get_outbound_propagation_cost`
  read from them;
- one unstamped propagation node announce packet;
- propagated messages packed by `LXMessage.pack` with `desired_method=PROPAGATED`:
  the encrypted `lxmf_data`, its transient ID, the propagation stamp, the
  container deposited on the node, how the node validates the stamp
  (`LXStamper.validate_pn_stamp`) and what the recipient unpacks after a download;
- propagation stamps: work block expansion (`RNS.Stamps.stamp_workblock`), a
  stamp that only the legacy expanded work block validates, validation verdicts;
- the bodies of `/get` requests made by `LXMRouter.message_list_response` and
  `message_get_response`, and the answers of `LXMRouter.message_get_request`.

The randomness of the reference (ephemeral keys, initialization vectors, the
time) is replaced by deterministic values while the reference code runs.
Propagation stamps are searched in a fixed order (24 fixed bytes followed by a
big-endian 8-byte counter, as `Stamp.search` in RNSKit does) and checked with
the reference validator. Router methods are called on stand-in objects that
carry only the attributes those methods read, so no router is started.

With --validate, reads the deposits that `PropagationToolTests` exported
(RNSKIT_PN_EXPORT) and checks each one as a propagation node and the recipient
would: container format, propagation stamp at the node's minimum cost,
decryption, LXMF signature and message hash. Exits with status 1 on any failure.

Nothing is sent anywhere: a Reticulum instance is started with no interfaces
in a temporary directory, only because packets and destinations need one.
"""

import contextlib
import json
import math
import os
import shutil
import sys
import tempfile
import types

import RNS
import RNS.vendor.umsgpack as msgpack
import LXMF
import LXMF.LXStamper as LXStamper
from LXMF.LXMessage import LXMessage
from LXMF.LXMPeer import LXMPeer
from LXMF.LXMRouter import LXMRouter
from RNS.Cryptography import X25519PrivateKey

import gen_lxmf_vectors as base

OUTPUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Tests", "RNSKitTests", "Fixtures",
                      "propagation_vectors.json")

LXMESSAGE_MODULE = sys.modules["LXMF.LXMessage"]

hexlify = base.hexlify
deterministic_bytes = base.deterministic_bytes
identity_from_label = base.identity_from_label

FIXED_TIMEBASE = 1796900000


class _FixedTime:
    """Stands in for the time module of LXMessage: time() returns a fixed value."""

    def __init__(self, value):
        """Remembers the time to return."""
        self.value = value

    def time(self):
        """The fixed time."""
        return self.value


@contextlib.contextmanager
def fixed_message_time(value):
    """Makes LXMessage.pack write the given time into the propagation container."""
    original = LXMESSAGE_MODULE.time
    LXMESSAGE_MODULE.time = _FixedTime(value)
    try:
        yield
    finally:
        LXMESSAGE_MODULE.time = original


def pn_search(material, cost, label):
    """Searches a propagation stamp in the order RNSKit's Stamp.search uses:
    24 fixed bytes, then a big-endian counter from zero. Returns the stamp and
    the number of candidates tried."""
    prefix = deterministic_bytes(label, LXStamper.STAMP_SIZE - 8)
    counter = 0
    while True:
        stamp = prefix + counter.to_bytes(8, "big")
        if RNS.Stamps.stamp_valid(stamp, cost, material):
            return stamp, counter + 1
        counter += 1


def number(value):
    """A JSON-safe rendering of a number read by the reference: integers as
    decimal strings (they may not fit 53 bits), floats as floats."""
    if value is None:
        return None
    if isinstance(value, bool):
        return int(value)
    if isinstance(value, int):
        return str(value)
    return float(value)


# MARK: - Announce application data

def router_app_data(name, cost, flexibility, peering_cost, transfer_limit, sync_limit, enabled=True, static_only=False):
    """Application data built by the reference router method on a stand-in router."""
    fake = types.SimpleNamespace(
        name=name,
        propagation_node=enabled,
        from_static_only=static_only,
        propagation_stamp_cost=cost,
        propagation_stamp_cost_flexibility=flexibility,
        peering_cost=peering_cost,
        propagation_per_transfer_limit=transfer_limit,
        propagation_per_sync_limit=sync_limit,
    )
    fake.get_propagation_node_announce_metadata = lambda: LXMRouter.get_propagation_node_announce_metadata(fake)
    LXMF_ROUTER_MODULE = sys.modules["LXMF.LXMRouter"]
    original = LXMF_ROUTER_MODULE.time
    LXMF_ROUTER_MODULE.time = _FixedTime(FIXED_TIMEBASE + 0.75)
    try:
        return LXMRouter.get_propagation_node_app_data(fake)
    finally:
        LXMF_ROUTER_MODULE.time = original


def describe_app_data(name, description, app_data):
    """One application data vector with what the reference reads from it."""
    valid = LXMF.pn_announce_data_is_valid(app_data)
    vector = {
        "name": name,
        "description": description,
        "app_data": hexlify(app_data),
        "reference_valid": valid,
        "usable": False,
    }
    if not valid:
        return vector

    data = msgpack.unpackb(app_data)
    fractional = len(data) > 7
    costs = data[7] if fractional else data[5]
    usable = all(type(c) in (int, float) and math.isfinite(c) for c in costs[:3])
    # LXMRouter.get_outbound_propagation_cost: the raw cost, clamped to the cap.
    outbound_cost = None
    raw_cost = LXMF.pn_stamp_cost_from_app_data(app_data)
    if type(raw_cost) in (float, int):
        outbound_cost = max(0, min(raw_cost, RNS.Transport.STAMP_COST_CAP))
    metadata = data[6]
    vector.update({
        "usable": usable,
        "field_count": len(data),
        "has_fractional_costs": fractional,
        # LXMFPropagationAnnounceHandler.received_announce
        "timebase": number(int(data[1])),
        "enabled": data[2] == True,  # noqa: E712, the reference compares with ==
        "transfer_limit": number(int(data[3])),
        "sync_limit": number(int(data[4])),
        "stamp_cost": float(costs[0]) if usable else None,
        "stamp_cost_flexibility": float(costs[1]) if usable else None,
        "peering_cost": float(costs[2]) if usable else None,
        "outbound_stamp_cost": float(outbound_cost) if usable and outbound_cost is not None else None,
        "node_name": LXMF.pn_name_from_app_data(app_data),
        "implementation_name": metadata.get(LXMF.PN_META_IMPL_NAME) if isinstance(metadata.get(LXMF.PN_META_IMPL_NAME), str) else None,
        "version": metadata.get(LXMF.PN_META_VERSION) if isinstance(metadata.get(LXMF.PN_META_VERSION), str) else None,
    })
    return vector


def app_data_vectors():
    """Propagation node application data: built by the router, older formats, and malformed data."""
    vectors = []
    ts = FIXED_TIMEBASE
    meta = {LXMF.PN_META_IMPL_NAME: "lxmd", LXMF.PN_META_VERSION: "1.3.2"}
    named_meta = dict(meta)
    named_meta[LXMF.PN_META_NAME] = "Named node".encode("utf-8")

    def add(name, description, app_data):
        """Appends the vector of one application data."""
        vectors.append(describe_app_data(name, description, app_data))

    add("lxmd_defaults_named", "LXMRouter defaults of LXMF 1.3.2 (22.5, 3.0, 23.2; 256 KB, 10240 KB) with a name.",
        router_app_data("Nodo di prova ✓", 22.5, 3.0, 23.2, 256, 10240))
    add("integer_costs_unnamed", "Integer costs, no name.",
        router_app_data(None, 16, 3, 18, 256, 10240))
    add("custom_limits_fractional", "Large limits and fractional costs.",
        router_app_data("Big node", 13.75, 0.5, 31.5, 1000, 40000))
    add("zero_flexibility", "Cost 13 without flexibility.",
        router_app_data("Strict", 13.0, 0.0, 23.2, 256, 10240))
    add("disabled", "A router whose propagation node is off.",
        router_app_data("Off", 22.5, 3.0, 23.2, 256, 10240, enabled=False))
    add("static_only", "A node that only accepts its static peers: node state False.",
        router_app_data("Static", 22.5, 3.0, 23.2, 256, 10240, static_only=True))

    add("legacy_seven_fields", "The format before the transitional fractional costs: seven fields, integer costs.",
        msgpack.packb([False, ts, True, 256, 10240, [16, 3, 18], named_meta]))
    add("legacy_seven_fields_float_costs", "Seven fields with fractional costs in element 5.",
        msgpack.packb([False, ts, True, 256, 10240, [14.5, 1.5, 20.25], meta]))
    add("deprecated_three_fields", "A deprecated short format: too few fields.",
        msgpack.packb([False, ts, True]))
    add("enabled_as_integer_one", "Node state written as the integer 1, which the reference takes as True.",
        msgpack.packb([False, ts, 1, 256, 10240, [16, 3, 18], meta, [16, 3, 18]]))
    add("enabled_as_integer_two", "Node state 2: neither True nor False.",
        msgpack.packb([False, ts, 2, 256, 10240, [16, 3, 18], meta, [16, 3, 18]]))
    add("float_timebase_and_limits", "Timebase and limits as floats: the reference truncates them.",
        msgpack.packb([False, ts + 0.9, True, 256.9, 10240.2, [16, 3, 18], meta, [16.5, 3, 18]]))
    add("negative_transfer_limit", "A negative transfer limit: valid for the reference, accepts nothing.",
        msgpack.packb([False, ts, True, -5, 10240, [16, 3, 18], meta, [16, 3, 18]]))
    add("huge_limit", "A transfer limit of 2^64 - 1.",
        msgpack.packb([False, ts, True, 2 ** 64 - 1, 2 ** 64 - 1, [16, 3, 18], meta, [16, 3, 18]]))
    add("string_name", "The name as a string instead of bytes: the reference reads no name.",
        msgpack.packb([False, ts, True, 256, 10240, [16, 3, 18],
                       {LXMF.PN_META_IMPL_NAME: "lxmd", LXMF.PN_META_VERSION: "1.3.2", LXMF.PN_META_NAME: "Text"}, [16, 3, 18]]))
    add("missing_implementation_name", "Metadata without the implementation name.",
        msgpack.packb([False, ts, True, 256, 10240, [16, 3, 18], {LXMF.PN_META_VERSION: "1.3.2"}, [16, 3, 18]]))
    add("missing_version", "Metadata without the version.",
        msgpack.packb([False, ts, True, 256, 10240, [16, 3, 18], {LXMF.PN_META_IMPL_NAME: "lxmd"}, [16, 3, 18]]))
    add("metadata_not_a_map", "Metadata is a list.",
        msgpack.packb([False, ts, True, 256, 10240, [16, 3, 18], ["lxmd", "1.3.2"], [16, 3, 18]]))
    add("costs_not_a_list", "Element 5 is a number.",
        msgpack.packb([False, ts, True, 256, 10240, 16, meta]))
    add("costs_too_short", "Element 5 has two costs.",
        msgpack.packb([False, ts, True, 256, 10240, [16, 3], meta]))
    add("fractional_costs_not_a_list", "Element 7 is a number.",
        msgpack.packb([False, ts, True, 256, 10240, [16, 3, 18], meta, 16.5]))
    add("fractional_costs_too_short", "Element 7 has two costs.",
        msgpack.packb([False, ts, True, 256, 10240, [16, 3, 18], meta, [16.5, 3]]))
    add("nil_timebase", "Timebase is nil.",
        msgpack.packb([False, None, True, 256, 10240, [16, 3, 18], meta, [16, 3, 18]]))
    add("binary_limit", "Transfer limit is a binary blob.",
        msgpack.packb([False, ts, True, b"\x01\x00", 10240, [16, 3, 18], meta, [16, 3, 18]]))
    add("bool_stamp_cost", "Stamp cost True: valid for the validator, but the sender finds no usable cost.",
        msgpack.packb([False, ts, True, 256, 10240, [16, 3, 18], meta, [True, 3, 18]]))
    add("infinite_stamp_cost", "Stamp cost +infinity: valid for the validator, refused by RNSKit.",
        msgpack.packb([False, ts, True, 256, 10240, [16, 3, 18], meta, [float("inf"), 3, 18]]))
    add("trailing_bytes", "Valid data followed by bytes the decoder does not read.",
        msgpack.packb([False, ts, True, 256, 10240, [16, 3, 18], meta, [16, 3, 18]]) + b"\x00\xff")
    add("not_an_array", "A map instead of an array.",
        msgpack.packb({0: False, 1: ts}))
    add("not_msgpack", "A reserved MessagePack type byte.", b"\xc1\x00\x01")
    add("empty", "No application data.", b"")
    add("truncated", "The default data cut in the middle.",
        router_app_data("Cut", 22.5, 3.0, 23.2, 256, 10240)[:20])
    return vectors


def announce_vector():
    """An unstamped propagation node announce built by RNS.Destination.announce."""
    identity = identity_from_label("propagation-node-announce")
    destination = RNS.Destination(identity, RNS.Destination.IN, RNS.Destination.SINGLE, "lxmf", "propagation")
    app_data = router_app_data("Announced node", 16.25, 2.0, 23.2, 256, 10240)
    previous = RNS.Transport.STAMP_DESTINATIONS
    destination_module = sys.modules["RNS.Destination"]
    original_time = destination_module.time
    original_random = RNS.Identity.__dict__["get_random_hash"]
    RNS.Transport.STAMP_DESTINATIONS = False
    destination_module.time = _FixedTime(FIXED_TIMEBASE + 3600.5)
    RNS.Identity.get_random_hash = staticmethod(lambda: deterministic_bytes("propagation-announce-random", 32))
    try:
        packet = destination.announce(app_data=app_data, send=False)
    finally:
        RNS.Transport.STAMP_DESTINATIONS = previous
        destination_module.time = original_time
        RNS.Identity.get_random_hash = original_random
    packet.pack()
    raw = packet.raw
    # As a client receives it after two transport hops.
    received = raw[:1] + bytes([2]) + raw[2:]
    parsed = RNS.Packet(None, received)
    assert parsed.unpack()
    RNS.Transport.deregister_destination(destination)
    return {
        "raw": hexlify(received),
        "hops": 2,
        "destination_hash": hexlify(destination.hash),
        "identity_hash": hexlify(identity.hash),
        "public_key": hexlify(identity.get_public_key()),
        "app_data": describe_app_data("announced", "App data of the announce.", app_data),
    }


# MARK: - Propagated messages

def propagated_message_vectors():
    """Messages packed by the reference for propagated delivery, deposited,
    validated by the node, downloaded and unpacked by the recipient."""
    vectors = []
    sender = identity_from_label("propagation-sender")
    recipient = identity_from_label("propagation-recipient")
    source = RNS.Destination(sender, RNS.Destination.OUT, RNS.Destination.SINGLE, "lxmf", "delivery")
    outbound = RNS.Destination(recipient, RNS.Destination.OUT, RNS.Destination.SINGLE, "lxmf", "delivery")
    RNS.Identity.remember(None, source.hash, sender.get_public_key(), None)
    RNS.Identity.remember(None, outbound.hash, recipient.get_public_key(), None)

    ratchet_private = deterministic_bytes("propagation-ratchet", 32)
    ratchet_public = X25519PrivateKey.from_private_bytes(ratchet_private).public_key().public_bytes()

    cases = [
        # name, title, content, timestamp, ratchet, message stamp cost, PN cost, flexibility
        ("identity_key", "", "Ciao! A propagated message to the identity key.", 1796900400.25, None, None, 8, 0),
        ("to_ratchet", "Titolo ✓", "Encrypted to an announced ratchet, deposited on a node.", 1796900500.5, ratchet_public, None, 10, 2),
        ("message_stamp", "", "The recipient requires a message stamp too.", 1796900600.75, None, 4, 9, 1),
        ("large", "Large", "".join(chr(0x41 + (i % 26)) for i in range(1200)), 1796900700.0, None, None, 6, 0),
    ]
    for name, title, content, timestamp, ratchet, message_cost, pn_cost, flexibility in cases:
        RNS.Identity.known_ratchets.pop(outbound.hash, None)
        if ratchet is not None:
            RNS.Identity.known_ratchets[outbound.hash] = ratchet

        message = LXMessage(outbound, source, content, title, desired_method=LXMessage.PROPAGATED, stamp_cost=message_cost)
        message.timestamp = timestamp
        if message_cost is not None:
            # A message stamp found in a fixed order, so that the vectors are
            # reproducible. LXMessage.get_stamp returns a stamp that is already set.
            message_id = RNS.Identity.full_hash(outbound.hash + source.hash + msgpack.packb(
                [timestamp, title.encode("utf-8"), content.encode("utf-8"), {}]))
            message.stamp, _ = pn_search(message_id, message_cost, f"propagation-message-stamp-{name}")
            message.defer_stamp = False
        ephemeral = deterministic_bytes(f"propagation-ephemeral-{name}", 32)
        iv = deterministic_bytes(f"propagation-iv-{name}", 16)
        container_time = timestamp + 30.125
        with base.fixed_ephemeral(ephemeral), base.fixed_iv(iv), fixed_message_time(container_time):
            message.pack()
        assert message.method == LXMessage.PROPAGATED
        transient_id = message.transient_id
        lxmf_data = message.packed[:LXMessage.DESTINATION_LENGTH] + message._LXMessage__pn_encrypted_data
        assert RNS.Identity.full_hash(lxmf_data) == transient_id

        # As LXMRouter does once the propagation stamp is generated: store it and pack again.
        stamp, rounds = pn_search(transient_id, pn_cost, f"propagation-stamp-{name}")
        message.propagation_stamp = stamp
        message.defer_propagation_stamp = False
        message.packed = None
        with fixed_message_time(container_time):
            message.pack()
        assert message.transient_id == transient_id
        container = message.propagation_packed
        representation = "packet" if message.representation == LXMessage.PACKET else "resource"
        stamped = lxmf_data + stamp
        assert msgpack.unpackb(container) == [container_time, [stamped]]

        # The node: LXMRouter.propagation_packet / propagation_resource_concluded.
        unpacked_container = msgpack.unpackb(container)
        min_cost = max(0, pn_cost - flexibility)
        validated = LXStamper.validate_pn_stamps(unpacked_container[1], min_cost)
        assert len(validated) == 1
        node_transient_id, node_lxmf_data, node_value, node_stamp = validated[0]
        assert node_transient_id == transient_id and node_lxmf_data == lxmf_data and node_stamp == stamp

        # The recipient downloads lxmf_data (the node strips the stamp) and
        # LXMRouter.lxmf_propagation decrypts it with the delivery destination.
        ratchets = [ratchet_private] if ratchet is not None else None
        plaintext = recipient.decrypt(lxmf_data[LXMessage.DESTINATION_LENGTH:], ratchets=ratchets,
                                      enforce_ratchets=ratchet is not None)
        assert plaintext == message.packed[LXMessage.DESTINATION_LENGTH:]
        delivery_data = lxmf_data[:LXMessage.DESTINATION_LENGTH] + plaintext
        unpacked = LXMessage.unpack_from_bytes(delivery_data, original_method=LXMessage.PROPAGATED)
        assert unpacked.signature_validated
        assert unpacked.hash == message.hash
        assert unpacked.content_as_string() == content
        message_stamp_value = None
        if message_cost is not None:
            assert unpacked.validate_stamp(message_cost)
            message_stamp_value = unpacked.stamp_value

        verdicts = []
        for cost in sorted({0, pn_cost - 2, pn_cost, float(node_value), float(node_value) + 1 / 256, 24}):
            result = LXStamper.validate_pn_stamp(stamped, cost)
            verdicts.append({"cost": cost, "valid": result[0] is not None,
                             "value": float(result[2]) if result[0] is not None else None})

        vectors.append({
            "name": name,
            "sender_private_key": hexlify(sender.get_private_key()),
            "sender_public_key": hexlify(sender.get_public_key()),
            "recipient_private_key": hexlify(recipient.get_private_key()),
            "recipient_public_key": hexlify(recipient.get_public_key()),
            "source_hash": hexlify(source.hash),
            "destination_hash": hexlify(outbound.hash),
            "ratchet_public_key": hexlify(ratchet),
            "ratchet_private_key": hexlify(ratchet_private) if ratchet is not None else None,
            "ratchet_id": hexlify(RNS.Identity._get_ratchet_id(ratchet)) if ratchet is not None else None,
            "timestamp": timestamp,
            "title": title,
            "content": content,
            "message_stamp_cost": message_cost,
            "message_stamp": hexlify(message.stamp),
            "message_stamp_value": message_stamp_value,
            "packed": hexlify(message.packed),
            "message_hash": hexlify(message.hash),
            "ephemeral_private_key": hexlify(ephemeral),
            "iv": hexlify(iv),
            "lxmf_data": hexlify(lxmf_data),
            "transient_id": hexlify(transient_id),
            "propagation_cost": pn_cost,
            "propagation_flexibility": flexibility,
            "propagation_stamp_prefix": hexlify(stamp[:24]),
            "propagation_stamp": hexlify(stamp),
            "propagation_stamp_rounds": rounds,
            "propagation_stamp_value": float(node_value),
            "stamped": hexlify(stamped),
            "container_timestamp": container_time,
            "container": hexlify(container),
            "representation": representation,
            "delivery_data": hexlify(delivery_data),
            "stamp_checks": verdicts,
        })
    RNS.Identity.known_ratchets.pop(outbound.hash, None)
    return vectors


# MARK: - Propagation stamps

def stamp_vectors():
    """Work block expansions, a legacy-only stamp, and the length checks of the validator."""
    material = deterministic_bytes("pn-stamp-material", 32)
    expansions = []
    for rounds in (1, 2, 3, 130, 300, LXStamper.WORKBLOCK_EXPAND_ROUNDS_PN_LEGACY):
        workblock = RNS.Stamps.stamp_workblock(material, expand_rounds=rounds)
        assert len(workblock) == rounds * RNS.Stamps.WORKBLOCK_EXPAND_CHUNK
        expansions.append({
            "rounds": rounds,
            "length": len(workblock),
            "head": hexlify(workblock[:64]),
            "tail": hexlify(workblock[-64:]),
            "sha256": hexlify(RNS.Identity.full_hash(workblock)),
        })

    # A stamp that only the legacy expanded work block validates.
    lxm_data = deterministic_bytes("pn-legacy-lxmf-data", 150)
    transient_id = RNS.Identity.full_hash(lxm_data)
    workblock = RNS.Stamps.stamp_workblock(transient_id, expand_rounds=LXStamper.WORKBLOCK_EXPAND_ROUNDS_PN_LEGACY)
    legacy_cost = 6
    counter = 0
    prefix = deterministic_bytes("pn-legacy-prefix", 24)
    while True:
        stamp = prefix + counter.to_bytes(8, "big")
        if RNS.Stamps.stamp_valid(stamp, legacy_cost, workblock) and not RNS.Stamps.stamp_valid(stamp, legacy_cost, transient_id):
            break
        counter += 1
    stamped = lxm_data + stamp
    result = LXStamper.validate_pn_stamp(stamped, legacy_cost)
    assert result[0] == transient_id
    legacy = {
        "lxmf_data": hexlify(lxm_data),
        "transient_id": hexlify(transient_id),
        "stamp": hexlify(stamp),
        "cost": legacy_cost,
        "value": float(result[2]),
        "non_expanded_value": float(RNS.Stamps.stamp_value(transient_id, stamp)),
        "valid_at_value": LXStamper.validate_pn_stamp(stamped, float(result[2]))[0] is not None,
        "valid_above_value": LXStamper.validate_pn_stamp(stamped, float(result[2]) + 1 / 256)[0] is not None,
    }

    # Lengths the validator refuses before looking at the stamp.
    short = deterministic_bytes("pn-short", LXMessage.LXMF_OVERHEAD + LXStamper.STAMP_SIZE)
    shortest_valid = deterministic_bytes("pn-short", LXMessage.LXMF_OVERHEAD + LXStamper.STAMP_SIZE + 1)
    length_checks = [
        {"data": hexlify(short), "valid_at_zero": LXStamper.validate_pn_stamp(short, 0)[0] is not None},
        {"data": hexlify(shortest_valid), "valid_at_zero": LXStamper.validate_pn_stamp(shortest_valid, 0)[0] is not None},
    ]
    return {
        "material": hexlify(material),
        "expansions": expansions,
        "legacy": legacy,
        "length_checks": length_checks,
    }


# MARK: - /get requests and responses

class _FakeLink:
    """Records the requests a router method sends."""

    def __init__(self):
        """Starts with no requests."""
        self.requests = []

    def request(self, path, data, **callbacks):
        """Records the path and data of a request instead of sending it."""
        self.requests.append((path, data))


def client_router(have, max_messages=LXMRouter.PR_ALL_MESSAGES, retain=False):
    """A stand-in client router for message_list_response and message_get_response."""
    fake = types.SimpleNamespace(
        retain_synced_on_node=retain,
        propagation_transfer_max_messages=max_messages,
        delivery_per_transfer_limit=LXMRouter.DELIVERY_LIMIT,
        outbound_propagation_link=None,
        message_get_response=None,
        message_get_failed=None,
        message_get_progress=None,
        received=[],
    )
    fake.has_message = lambda transient_id: transient_id in have

    def lxmf_propagation(lxmf_data, signal_duplicate=None, **kwargs):
        """Records a downloaded message instead of delivering it."""
        fake.received.append(lxmf_data)
        return True

    fake.lxmf_propagation = lxmf_propagation
    fake.save_locally_delivered_transient_ids = lambda: None
    return fake


def node_router(entries, allowed=True):
    """A stand-in propagation node for message_get_request."""
    fake = types.SimpleNamespace(propagation_entries=entries, client_propagation_messages_served=0)
    fake.identity_allowed = lambda identity: allowed
    return fake


def packed_request(data, timestamp):
    """The bytes RNS.Link.request packs for a request: [time, path hash, data]."""
    return msgpack.packb([timestamp, RNS.Identity.truncated_hash(LXMPeer.MESSAGE_GET_PATH.encode("utf-8")), data])


def request_vector(name, data, timestamp):
    """One request: its data packed alone and inside a link request."""
    return {"name": name, "data": hexlify(msgpack.packb(data)), "request_timestamp": timestamp,
            "packed_request": hexlify(packed_request(data, timestamp))}


def sync_vectors(messages, work):
    """Requests and responses of a sync between the recipient and a node that
    holds the propagated messages, by the reference router methods."""
    client = identity_from_label("propagation-recipient")
    stranger = identity_from_label("propagation-stranger")
    client_hash = RNS.Destination(client, RNS.Destination.OUT, RNS.Destination.SINGLE, "lxmf", "delivery").hash

    entries = {}
    for index, vector in enumerate(messages):
        stamped = bytes.fromhex(vector["stamped"])
        path = os.path.join(work, f"message-{index}")
        with open(path, "wb") as handle:
            handle.write(stamped)
        entries[bytes.fromhex(vector["transient_id"])] = [client_hash, path, 0, len(stamped), [], [], 0]
    # A message for somebody else, which the node must never list for the client.
    other = deterministic_bytes("propagation-other-message", 200)
    other_path = os.path.join(work, "message-other")
    with open(other_path, "wb") as handle:
        handle.write(other)
    entries[RNS.Identity.full_hash(other[:-32])] = [deterministic_bytes("other-destination", 16), other_path, 0, 200, [], [], 0]

    node = node_router(entries)
    requests = []
    responses = []

    def respond(name, data, identity=client, allowed=True):
        """Answers a request with LXMRouter.message_get_request and records the response."""
        target = node if allowed else node_router(entries, allowed=False)
        response = LXMRouter.message_get_request(target, LXMPeer.MESSAGE_GET_PATH, data, b"\x00" * 16, identity, 0)
        responses.append({"name": name, "request": hexlify(msgpack.packb(data)), "response": hexlify(msgpack.packb(response))})
        return response

    # 1. The client asks for the list of its messages.
    list_data = [None, None]
    requests.append(request_vector("list", list_data, 1796901000.5))
    listed = respond("list", list_data)
    assert sorted(listed) == sorted(entries.keys() - {RNS.Identity.full_hash(other[:-32])})

    # 1b. A batched download as MessengerCore plans it: the held first message as a have, the
    #    others as wants, under an integer transfer limit in KB that the messages exceed
    #    together, so the node skips those that no longer fit. Run on a copy of the entries,
    #    before the requests below delete any.
    batch_work = os.path.join(work, "batch")
    os.makedirs(batch_work, exist_ok=True)
    batch_entries = {}
    for transient_id, entry in entries.items():
        copy = os.path.join(batch_work, os.path.basename(entry[1]))
        with open(entry[1], "rb") as source, open(copy, "wb") as target:
            target.write(source.read())
        batch_entries[transient_id] = [entry[0], copy] + entry[2:]
    sizes = sorted(os.path.getsize(batch_entries[t][1]) for t in listed[1:])
    batch_limit = max(1, (24 + sizes[0] + 16 + 999) // 1000)
    batch_data = [listed[1:], [listed[0]], batch_limit]
    batch_response = LXMRouter.message_get_request(
        node_router(batch_entries), LXMPeer.MESSAGE_GET_PATH, batch_data, b"\x00" * 16, client, 0)
    assert listed[0] not in batch_entries
    assert 0 < len(batch_response) < len(listed) - 1
    batch_vector = {"name": "download_batch_int_limit", "request": hexlify(msgpack.packb(batch_data)),
                    "response": hexlify(msgpack.packb(batch_response))}

    # 2. message_list_response: the client already has the first listed message.
    have = {listed[0]}
    link = _FakeLink()
    receipt = types.SimpleNamespace(response=listed, link=link)
    fake_client = client_router(have)
    LXMRouter.message_list_response(fake_client, receipt)
    assert len(link.requests) == 1 and link.requests[0][0] == LXMPeer.MESSAGE_GET_PATH
    download_data = link.requests[0][1]
    requests.append(request_vector("download", download_data, 1796901001.25))
    plans = [{
        "name": "have_first",
        "listed": [hexlify(t) for t in listed],
        "have": [hexlify(t) for t in have],
        "max_messages": None,
        "retain": False,
        "request": hexlify(msgpack.packb(download_data)),
    }]
    for plan_name, plan_have, max_messages, retain in [
        ("have_none_max_one", set(), 1, False),
        ("retain_on_node", {listed[0]}, LXMRouter.PR_ALL_MESSAGES, True),
    ]:
        link = _FakeLink()
        LXMRouter.message_list_response(client_router(plan_have, max_messages, retain), types.SimpleNamespace(response=listed, link=link))
        plans.append({
            "name": plan_name,
            "listed": [hexlify(t) for t in listed],
            "have": [hexlify(t) for t in plan_have],
            "max_messages": max_messages if max_messages != LXMRouter.PR_ALL_MESSAGES else None,
            "retain": retain,
            "request": hexlify(msgpack.packb(link.requests[0][1])),
        })
    # An empty list ends the sync without a request.
    link = _FakeLink()
    LXMRouter.message_list_response(client_router(set()), types.SimpleNamespace(response=[], link=link))
    assert link.requests == []

    # 3. The node answers the download: lxmf_data without the stamps.
    downloaded = respond("download", download_data)
    for lxmf_data in downloaded:
        assert RNS.Identity.full_hash(lxmf_data) in entries
    limited_data = [download_data[0], [], 0.5]
    limited = respond("download_limited", limited_data)
    assert len(limited) < len(download_data[0])

    # 4. message_get_response: the client confirms what it received.
    link = _FakeLink()
    fake_client = client_router(set())
    LXMRouter.message_get_response(fake_client, types.SimpleNamespace(response=downloaded, link=link))
    purge_data = link.requests[0][1]
    assert purge_data[0] is None
    requests.append(request_vector("purge", purge_data, 1796901002.0))
    purged = respond("purge", purge_data)
    assert purged == []

    # Errors.
    respond("no_identity", list_data, identity=None)
    respond("no_access", list_data, allowed=False)
    responses.append(batch_vector)

    return {
        "path": LXMPeer.MESSAGE_GET_PATH,
        "path_hash": hexlify(RNS.Identity.truncated_hash(LXMPeer.MESSAGE_GET_PATH.encode("utf-8"))),
        "client_identity_hash": hexlify(client.hash),
        "stranger_identity_hash": hexlify(stranger.hash),
        "requests": requests,
        "plans": plans,
        "responses": responses,
        "deposit_rejection": hexlify(msgpack.packb([LXMPeer.ERROR_INVALID_STAMP])),
    }


def constants():
    """The reference constants the Swift code mirrors."""
    return {
        "lxmf_overhead": LXMessage.LXMF_OVERHEAD,
        "stamp_size": LXStamper.STAMP_SIZE,
        "link_packet_max_content": LXMessage.LINK_PACKET_MAX_CONTENT,
        "workblock_expand_rounds_pn": LXStamper.WORKBLOCK_EXPAND_ROUNDS_PN,
        "workblock_expand_rounds_pn_legacy": LXStamper.WORKBLOCK_EXPAND_ROUNDS_PN_LEGACY,
        "workblock_expand_chunk": RNS.Stamps.WORKBLOCK_EXPAND_CHUNK,
        "propagation_cost": LXMRouter.PROPAGATION_COST,
        "propagation_cost_min": LXMRouter.PROPAGATION_COST_MIN,
        "propagation_cost_flex": LXMRouter.PROPAGATION_COST_FLEX,
        "peering_cost": LXMRouter.PEERING_COST,
        "propagation_limit": LXMRouter.PROPAGATION_LIMIT,
        "sync_limit": LXMRouter.SYNC_LIMIT,
        "delivery_limit": LXMRouter.DELIVERY_LIMIT,
        "propagation_link_cost": LXMRouter.PROPAGATION_LINK_COST,
        "stamp_cost_cap": RNS.Transport.STAMP_COST_CAP,
        "message_get_path": LXMPeer.MESSAGE_GET_PATH,
        "errors": {
            "no_identity": LXMPeer.ERROR_NO_IDENTITY,
            "no_access": LXMPeer.ERROR_NO_ACCESS,
            "invalid_key": LXMPeer.ERROR_INVALID_KEY,
            "invalid_data": LXMPeer.ERROR_INVALID_DATA,
            "invalid_stamp": LXMPeer.ERROR_INVALID_STAMP,
            "throttled": LXMPeer.ERROR_THROTTLED,
            "not_found": LXMPeer.ERROR_NOT_FOUND,
            "timeout": LXMPeer.ERROR_TIMEOUT,
        },
        "meta": {
            "version": LXMF.PN_META_VERSION,
            "name": LXMF.PN_META_NAME,
            "implementation_name": LXMF.PN_META_IMPL_NAME,
        },
    }


# MARK: - Validation of deposits built by RNSKit

def validate_swift(path):
    """Checks deposits exported by RNSKit as a node and the recipient would. True when all pass."""
    with open(path) as handle:
        exported = json.load(handle)
    failures = 0
    for entry in exported["deposits"]:
        name = entry["name"]
        try:
            container = bytes.fromhex(entry["container"])
            data = msgpack.unpackb(container)
            # LXMRouter.propagation_resource_concluded
            assert type(data) == list and len(data) == 2 and type(data[1]) == list, "container format"
            assert type(data[0]) == float, "container timestamp"
            min_cost = max(0, entry["node_stamp_cost"] - entry["node_flexibility"])
            validated = LXStamper.validate_pn_stamps(data[1], min_cost)
            assert len(validated) == len(data[1]) == 1, "propagation stamp refused"
            transient_id, lxmf_data, value, stamp = validated[0]
            assert transient_id.hex() == entry["transient_id"], "transient id"

            recipient = RNS.Identity.from_bytes(bytes.fromhex(entry["recipient_private_key"]))
            sender_public = bytes.fromhex(entry["sender_public_key"])
            source_hash = RNS.Identity.full_hash(RNS.Identity.full_hash(b"lxmf.delivery")[:10]
                                                 + RNS.Identity.full_hash(sender_public)[:16])[:16]
            RNS.Identity.remember(None, source_hash, sender_public, None)
            ratchets = [bytes.fromhex(entry["ratchet_private_key"])] if entry.get("ratchet_private_key") else None
            plaintext = recipient.decrypt(lxmf_data[LXMessage.DESTINATION_LENGTH:], ratchets=ratchets,
                                          enforce_ratchets=ratchets is not None)
            assert plaintext is not None, "decryption"
            message = LXMessage.unpack_from_bytes(lxmf_data[:LXMessage.DESTINATION_LENGTH] + plaintext,
                                                  original_method=LXMessage.PROPAGATED)
            assert message.signature_validated, "signature"
            assert message.hash.hex() == entry["message_hash"], "message hash"
            assert message.content_as_string() == entry["content"], "content"
            if entry.get("message_stamp_cost") is not None:
                assert message.validate_stamp(entry["message_stamp_cost"]), "message stamp"
            print(f"OK   {name}: stamp value {value} (node minimum {min_cost}), {len(container)} bytes")
        except Exception as error:  # noqa: BLE001, report every failure
            failures += 1
            print(f"FAIL {name}: {error}")
    print(f"{len(exported['deposits']) - failures} of {len(exported['deposits'])} deposits accepted by the reference")
    return failures == 0


def main():
    """Writes the vectors, or validates exported deposits with --validate."""
    validate = len(sys.argv) > 2 and sys.argv[1] == "--validate"
    output = OUTPUT if len(sys.argv) < 2 or validate else sys.argv[1]
    work = tempfile.mkdtemp(prefix="rnskit-propagation-vectors-")
    ok = True
    try:
        with open(os.path.join(work, "config"), "w") as config:
            config.write("[reticulum]\n  enable_transport = No\n  share_instance = No\n\n[logging]\n  loglevel = 2\n\n[interfaces]\n")
        RNS.Reticulum(configdir=work, loglevel=RNS.LOG_ERROR)
        if validate:
            ok = validate_swift(sys.argv[2])
        else:
            messages = propagated_message_vectors()
            vectors = {
                "generator": "tools/gen_propagation_vectors.py",
                "versions": {"rns": RNS.__version__, "lxmf": LXMF.__version__, "python": sys.version.split()[0]},
                "constants": constants(),
                "app_data": app_data_vectors(),
                "announce": announce_vector(),
                "messages": messages,
                "stamps": stamp_vectors(),
                "sync": sync_vectors(messages, work),
            }
            with open(output, "w") as out:
                json.dump(vectors, out, indent=2, ensure_ascii=False)
                out.write("\n")
            print(f"Wrote {output}")
    finally:
        shutil.rmtree(work, ignore_errors=True)
    sys.stdout.flush()
    os._exit(0 if ok else 1)


if __name__ == "__main__":
    main()
