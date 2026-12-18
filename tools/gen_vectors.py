#!/usr/bin/env python3
# MagHop - Copyright (c) 2026 Valerio Gioia
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

"""Generate wire-format test vectors for RNSKit from the Python reference implementation.

The script drives the real ``RNS`` and ``LXMF`` packages and prints a single JSON
document to stdout. Every byte string is encoded as lowercase hex. The Swift test
suite loads the result from ``Tests/RNSKitTests/Fixtures/vectors.json``.

Usage (inside the virtual environment that has ``rns`` and ``lxmf`` installed)::

    tools/.venv/bin/python tools/gen_vectors.py > Tests/RNSKitTests/Fixtures/vectors.json

The script starts a standalone Reticulum instance in a temporary configuration
directory with no interfaces and ``share_instance = No``, so it opens no sockets
and never touches ``~/.reticulum``. All log output goes to stderr.

Announces emitted by current Reticulum versions carry a proof-of-work stamp at the
end of their app data. Generating a stamp at the default network value takes a
while on one CPU core (expect a few minutes for the whole run, and twice that
when unlucky: five stamps of value 25 are searched). Pass ``--destination-value``
with a small number for a quick run while developing; the resulting announces are
still well-formed, but default nodes would reject them.

Besides the announces, the document holds vectors for the stamp primitives of
``RNS.Stamps`` (fixed-point costs, targets, values, validity), announces judged at
required costs right around the value of their stamp, an identity with its private
key, LXMF delivery app data, and stamped path requests.

``--identity-files`` prints a separate, quick document instead (no Reticulum instance, no
stamps): identity files written by ``RNS.Identity.to_file`` for fixed private keys, with their
hex, Base32 and Base64 encodings, identity hashes and ``lxmf.delivery`` destination hashes, for
the key file import::

    tools/.venv/bin/python tools/gen_vectors.py --identity-files > Tests/RNSKitTests/Fixtures/identity_file_vectors.json
"""

import argparse
import atexit
import base64
import hashlib
import json
import os
import platform
import shutil
import struct
import sys
import tempfile
import time
import types

# Everything the reference implementation logs goes to stdout through print().
# Keep the real stdout for the JSON document and send the rest to stderr.
JSON_OUT = sys.stdout
sys.stdout = sys.stderr

# Use a throwaway home directory, so that nothing can fall back to the user's
# own Reticulum configuration.
WORK_DIR = tempfile.mkdtemp(prefix="rnskit-vectors-")
os.environ["HOME"] = WORK_DIR


def remove_work_dir():
    """Delete the temporary working directory. Runs after the RNS exit handlers."""
    shutil.rmtree(WORK_DIR, ignore_errors=True)


# Registered before RNS is imported: atexit runs handlers in reverse order, so
# this one runs last, after Reticulum has persisted its state.
atexit.register(remove_work_dir)

import RNS  # noqa: E402
import RNS.vendor.umsgpack as msgpack  # noqa: E402
import LXMF  # noqa: E402
from RNS.Interfaces import TCPInterface  # noqa: E402

KEY_LENGTH = RNS.Identity.KEYSIZE // 8
NAME_HASH_LENGTH = RNS.Identity.NAME_HASH_LENGTH // 8
RANDOM_HASH_LENGTH = 10
RATCHET_LENGTH = RNS.Identity.RATCHETSIZE // 8
SIGNATURE_LENGTH = RNS.Identity.SIGLENGTH // 8

KNOWN_ASPECTS = ["lxmf.delivery", "lxmf.propagation", "nomadnetwork.node", "lxst.telephony"]

DISPLAY_NAME = "Zoë Åström 🛰 测试"
NODE_NAME = "Ünïcode Nøde"
PROPAGATION_NODE_NAME = "Vector PN ✉"


def hexlify(value):
    """Return the lowercase hex form of a byte string, or None for None."""
    return None if value is None else bytes(value).hex()


def deterministic_bytes(label, length):
    """Return ``length`` reproducible pseudo-random bytes derived from ``label``."""
    out = b""
    counter = 0
    while len(out) < length:
        out += hashlib.sha256(f"{label}:{counter}".encode("utf-8")).digest()
        counter += 1
    return out[:length]


def write_config(destination_value):
    """Write a Reticulum configuration with no interfaces and no shared instance."""
    config_dir = os.path.join(WORK_DIR, "reticulum")
    os.makedirs(config_dir)
    lines = [
        "[reticulum]",
        "  enable_transport = No",
        "  share_instance = No",
        "  panic_on_interface_error = No",
        "",
        "[logging]",
        "  loglevel = 3",
        "",
    ]
    if destination_value is not None:
        lines += [
            "[stamps]",
            f"  destination_value = {destination_value}",
            f"  destination_cost = {destination_value}",
            "",
        ]
    lines += ["[interfaces]", ""]
    with open(os.path.join(config_dir, "config"), "w", encoding="utf-8") as config_file:
        config_file.write("\n".join(lines))
    return config_dir


class CaptureSocket:
    """Stand-in for a TCP socket that records what the interface writes to it."""

    def __init__(self):
        """Create an empty capture buffer."""
        self.sent = b""

    def sendall(self, data):
        """Record the bytes the interface would put on the wire."""
        self.sent += bytes(data)


def tcp_interface_frame(payload):
    """Frame ``payload`` with the reference TCP interface's own transmit code."""
    interface = TCPInterface.TCPClientInterface.__new__(TCPInterface.TCPClientInterface)
    interface.online = True
    interface.detached = False
    interface.kiss_framing = False
    interface.writing = False
    interface.txb = 0
    interface.socket = CaptureSocket()
    interface.process_outgoing(payload)
    return interface.socket.sent


def hdlc_vectors(sample_packet):
    """Build the HDLC framing vectors, including payloads with reserved bytes."""
    flag = TCPInterface.HDLC.FLAG
    escape = TCPInterface.HDLC.ESC
    payloads = [
        ("empty", b""),
        ("single_zero_byte", b"\x00"),
        ("single_flag_byte", bytes([flag])),
        ("single_escape_byte", bytes([escape])),
        ("flag_and_escape_alternating", bytes([flag, escape, flag, escape])),
        ("escape_then_escaped_flag_value", bytes([escape, flag ^ TCPInterface.HDLC.ESC_MASK])),
        ("escape_then_escaped_escape_value", bytes([escape, escape ^ TCPInterface.HDLC.ESC_MASK])),
        ("reserved_bytes_at_both_ends", bytes([flag]) + b"payload" + bytes([escape])),
        ("double_escape_then_flag", bytes([escape, escape, flag, flag])),
        ("ascii_text", b"Reticulum over TCP"),
        ("all_byte_values", bytes(range(256))),
        ("pseudo_random_600", deterministic_bytes("hdlc", 600)),
        ("announce_packet", sample_packet),
    ]
    return [
        {"name": name, "payload": hexlify(payload), "framed": hexlify(tcp_interface_frame(payload))}
        for name, payload in payloads
    ]


def name_hash_vectors():
    """Return the name hash the reference computes for every known aspect."""
    identity = RNS.Identity()
    result = {}
    for full_name in KNOWN_ASPECTS:
        app_name, *aspects = full_name.split(".")
        destination = RNS.Destination(identity, RNS.Destination.OUT, RNS.Destination.SINGLE, app_name, *aspects)
        result[full_name] = hexlify(destination.name_hash)
    return result


def identity_vector(identity):
    """Describe an identity: public key, identity hash, and its destination hashes."""
    destinations = {}
    for full_name in KNOWN_ASPECTS:
        app_name, *aspects = full_name.split(".")
        destinations[full_name] = hexlify(RNS.Destination.hash(identity, app_name, *aspects))
    return {
        "public_key": hexlify(identity.get_public_key()),
        "identity_hash": hexlify(identity.hash),
        "destination_hashes": destinations,
    }


def packet_fields(raw):
    """Parse ``raw`` with the reference ``RNS.Packet.unpack`` and return the header fields."""
    packet = RNS.Packet(None, raw)
    if not packet.unpack():
        raise ValueError("the reference implementation rejected a generated packet")
    return {
        "raw": hexlify(raw),
        "header_type": packet.header_type + 1,
        "context_flag": packet.context_flag == RNS.Packet.FLAG_SET,
        "transport_type": "transport" if packet.transport_type == RNS.Transport.TRANSPORT else "broadcast",
        "destination_type": packet.destination_type,
        "packet_type": packet.packet_type,
        "hops": packet.hops,
        "transport_id": hexlify(packet.transport_id),
        "destination_hash": hexlify(packet.destination_hash),
        "context": packet.context,
        "data": hexlify(packet.data),
    }


def reference_validation(raw):
    """Validate an announce with ``RNS.Identity.validate_announce``.

    Returns a tuple ``(valid_enforced, valid_relaxed, result)``. The first flag is
    the verdict with the default settings, where a stamp is mandatory. The second
    one is the verdict when stamps are not enforced, which is the plain signature
    and destination hash check. ``result`` is the reference's own validation
    record, or None when the announce is invalid.
    """
    packet = RNS.Packet(None, raw)
    if not packet.unpack():
        raise ValueError("the reference implementation rejected a generated packet")
    valid_enforced = RNS.Identity.validate_announce(packet) is True
    RNS.Identity.announce_invalid_cache.pop(packet.packet_hash, None)

    enforced = RNS.Transport.STAMPS_ENFORCED
    RNS.Transport.STAMPS_ENFORCED = False
    try:
        relaxed_packet = RNS.Packet(None, raw)
        relaxed_packet.unpack()
        valid_relaxed = RNS.Identity.validate_announce(relaxed_packet) is True
    finally:
        RNS.Transport.STAMPS_ENFORCED = enforced

    result = RNS.Identity.announce_valid_cache.get(packet.packet_hash)
    RNS.Identity.announce_invalid_cache.pop(packet.packet_hash, None)
    return valid_enforced, valid_relaxed, result


def emit_announce(destination, app_data=None, path_response=False, stamped=True):
    """Build an announce packet with ``RNS.Destination.announce`` without sending it.

    ``stamped`` selects whether the destination stamp is appended, which is what
    the ``stamp_destinations`` setting of the reference controls. Returns the
    packed raw packet.
    """
    previous = RNS.Transport.STAMP_DESTINATIONS
    RNS.Transport.STAMP_DESTINATIONS = stamped
    try:
        started = time.time()
        packet = destination.announce(app_data=app_data, path_response=path_response, send=False)
        if packet is None:
            raise RuntimeError(f"could not build an announce for {destination}")
        elapsed = time.time() - started
        if elapsed > 1:
            RNS.log(f"Announce for {destination} took {elapsed:.1f}s to build", RNS.LOG_NOTICE)
    finally:
        RNS.Transport.STAMP_DESTINATIONS = previous
    packet.pack()
    return packet.raw


def forward_announce(raw, transport_id, hops):
    """Rebuild an announce the way ``RNS.Transport`` does when it rebroadcasts one.

    This mirrors the announce retransmission code in ``Transport.jobs``: an
    outbound destination carrying the announced identity, a HEADER_2 packet in
    transport mode with the transport node's identity hash, and the hop count of
    the announce table entry.
    """
    packet = RNS.Packet(None, raw)
    packet.unpack()
    announce_identity = RNS.Identity.recall(packet.destination_hash, _no_use=True)
    if announce_identity is None:
        raise RuntimeError("the announced identity is not known, validate the announce first")
    announce_destination = RNS.Destination(
        announce_identity, RNS.Destination.OUT, RNS.Destination.SINGLE, "unknown", "unknown"
    )
    announce_destination.hash = packet.destination_hash
    announce_destination.hexhash = announce_destination.hash.hex()
    new_packet = RNS.Packet(
        announce_destination,
        packet.data,
        RNS.Packet.ANNOUNCE,
        context=packet.context,
        header_type=RNS.Packet.HEADER_2,
        transport_type=RNS.Transport.TRANSPORT,
        transport_id=transport_id,
        context_flag=packet.context_flag,
    )
    new_packet.hops = hops
    new_packet.pack()
    return new_packet.raw


def json_number(value):
    """Return ``value`` unchanged if it is a real number, otherwise None."""
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return None
    return value


def application_fields(aspect, app_data):
    """Decode announce app data with LXMF's own helper functions."""
    fields = {
        "display_name": None,
        "stamp_cost": None,
        "stamp_cost_integer": None,
        "propagation_stamp_cost": None,
    }
    if aspect == "lxmf.delivery":
        fields["display_name"] = LXMF.display_name_from_app_data(app_data)
        cost = LXMF.stamp_cost_from_app_data(app_data)
        fields["stamp_cost"] = json_number(cost)
        if cost is not None:
            # Element 1 is the integer cost that older LXMF versions read.
            fields["stamp_cost_integer"] = json_number(msgpack.unpackb(app_data)[1])
    elif aspect == "lxmf.propagation":
        fields["display_name"] = LXMF.pn_name_from_app_data(app_data)
        fields["propagation_stamp_cost"] = json_number(LXMF.pn_stamp_cost_from_app_data(app_data))
    elif aspect == "nomadnetwork.node" and app_data:
        # A `nomadnetwork.node` destination announces its node name as plain UTF-8 app data.
        fields["display_name"] = app_data.decode("utf-8")
    return fields


def announce_vector(name, description, raw, destination, aspect):
    """Describe one announce packet together with everything the reference derives from it."""
    fields = packet_fields(raw)
    unpacked = RNS.Packet(None, raw)
    unpacked.unpack()
    emitted = RNS.Transport.announce_emitted(unpacked)
    valid_enforced, valid_relaxed, result = reference_validation(raw)
    if not valid_relaxed or result is None:
        raise RuntimeError(f"the reference implementation rejected its own announce: {name}")

    data = bytes.fromhex(fields["data"])
    has_ratchet = fields["context_flag"]
    offset = KEY_LENGTH + NAME_HASH_LENGTH
    random_hash = data[offset:offset + RANDOM_HASH_LENGTH]
    offset += RANDOM_HASH_LENGTH
    ratchet = None
    if has_ratchet:
        ratchet = data[offset:offset + RATCHET_LENGTH]
        offset += RATCHET_LENGTH
    signature = data[offset:offset + SIGNATURE_LENGTH]
    offset += SIGNATURE_LENGTH
    wire_app_data = data[offset:]

    identity = destination.identity
    app_data = result["app_data"]
    stamped = result["lr_cost"] is not None
    signed_data = destination.hash + identity.get_public_key() + destination.name_hash + random_hash
    signed_data += (ratchet or b"") + wire_app_data

    # Cross-check the slices above against the objects that produced the announce.
    assert data[:KEY_LENGTH] == identity.get_public_key()
    assert data[KEY_LENGTH:KEY_LENGTH + NAME_HASH_LENGTH] == destination.name_hash
    assert (ratchet or b"") == result["ratchet"]
    assert RNS.Transport.timebase_from_random_blob(random_hash) == emitted
    assert abs(time.time() - emitted) < 3600
    assert identity.validate(signature, signed_data)
    assert bytes.fromhex(fields["destination_hash"]) == destination.hash

    fields.update({
        "name": name,
        "description": description,
        "aspect": aspect,
        "public_key": hexlify(identity.get_public_key()),
        "identity_hash": hexlify(identity.hash),
        "name_hash": hexlify(destination.name_hash),
        "random_hash": hexlify(random_hash),
        "emitted": emitted,
        "has_ratchet": has_ratchet,
        "ratchet": hexlify(ratchet),
        "signature": hexlify(signature),
        # App data exactly as carried after the signature, stamp included.
        "app_data_wire": hexlify(wire_app_data),
        # App data as the reference hands it to applications, with a valid stamp removed.
        "app_data": hexlify(app_data or b""),
        # True when the reference found a valid destination stamp and removed it.
        "stamped": stamped,
        "stamp": hexlify(result["stamp"]) if stamped else None,
        "stamp_value": result["stamp_value"] if stamped else None,
        "link_request_cost": result["lr_cost"],
        # Verdict with the reference defaults, where announces must carry a valid stamp.
        "valid_with_stamps_enforced": valid_enforced,
        # Verdict of the signature and destination hash check alone.
        "valid": valid_relaxed,
    })
    fields.update(application_fields(aspect, app_data))
    return fields


def derived_vector(base, name, description, raw):
    """Describe a re-headered copy of an announce: same payload, new packet header."""
    fields = dict(base)
    fields.update(packet_fields(raw))
    valid_enforced, valid_relaxed, _ = reference_validation(raw)
    assert fields["data"] == base["data"]
    fields.update({
        "name": name,
        "description": description,
        "valid_with_stamps_enforced": valid_enforced,
        "valid": valid_relaxed,
    })
    return fields


def announce_vectors(identity):
    """Build every announce vector for ``identity``."""
    vectors = []
    lxmf_storage = os.path.join(WORK_DIR, "lxmf-storage")

    def add(name, description, destination, aspect, app_data=None, stamped=True, path_response=False):
        """Emit one announce, describe it, and append it to the result."""
        raw = emit_announce(destination, app_data=app_data, path_response=path_response, stamped=stamped)
        vector = announce_vector(name, description, raw, destination, aspect)
        vectors.append(vector)
        return vector

    # Plain destination without ratchets, as used by applications that do not
    # go through LXMRouter. Created first, so its stamp is reused below.
    plain_delivery = RNS.Destination(identity, RNS.Destination.IN, RNS.Destination.SINGLE, "lxmf", "delivery")
    add("lxmf_delivery_legacy_utf8",
        "lxmf.delivery announce in the legacy format: app data is the display name as plain UTF-8. "
        "No ratchet, stamped.",
        plain_delivery, "lxmf.delivery", app_data="Legacy Nøde".encode("utf-8"))
    add("lxmf_delivery_legacy_utf8_unstamped",
        "Legacy plain UTF-8 lxmf.delivery announce as emitted before destination stamps existed.",
        plain_delivery, "lxmf.delivery", app_data="Legacy Nøde".encode("utf-8"), stamped=False)
    add("lxmf_delivery_no_app_data",
        "lxmf.delivery announce without application data. The only bytes after the signature are the stamp.",
        plain_delivery, "lxmf.delivery")
    add("lxmf_delivery_no_app_data_unstamped",
        "lxmf.delivery announce with nothing at all after the signature.",
        plain_delivery, "lxmf.delivery", stamped=False)
    RNS.Transport.deregister_destination(plain_delivery)

    # The delivery destination LXMF itself creates: ratchets enabled, app data
    # built by LXMRouter.get_announce_app_data.
    router = LXMF.LXMRouter(identity=identity, storagepath=lxmf_storage, name=PROPAGATION_NODE_NAME)
    delivery = router.register_delivery_identity(identity, display_name=DISPLAY_NAME, stamp_cost=8)

    def lxmf_app_data():
        """Return the app data LXMRouter.announce would attach right now."""
        return router.get_announce_app_data(delivery.hash)

    main = add("lxmf_delivery",
               "lxmf.delivery announce built by LXMRouter: non-ASCII display name, stamp cost 8, "
               "ratchet (context flag set), stamped.",
               delivery, "lxmf.delivery", app_data=lxmf_app_data())
    add("lxmf_delivery_unstamped",
        "The same LXMRouter announce without a destination stamp, as older Reticulum versions emit it.",
        delivery, "lxmf.delivery", app_data=lxmf_app_data(), stamped=False)
    add("lxmf_delivery_path_response",
        "LXMRouter announce sent as a path response (packet context PATH_RESPONSE).",
        delivery, "lxmf.delivery", app_data=lxmf_app_data(), path_response=True)

    router.set_inbound_stamp_cost(delivery.hash, 12.5)
    add("lxmf_delivery_fractional_stamp_cost",
        "LXMRouter announce with a fractional stamp cost of 12.5. Element 1 of the app data holds "
        "the rounded-up integer 13, element 3 the exact value.",
        delivery, "lxmf.delivery", app_data=lxmf_app_data())

    router.set_inbound_stamp_cost(delivery.hash, None)
    add("lxmf_delivery_no_stamp_cost",
        "LXMRouter announce with a display name and no stamp cost.",
        delivery, "lxmf.delivery", app_data=lxmf_app_data())

    delivery.display_name = ""
    add("lxmf_delivery_empty_name",
        "LXMRouter announce with an empty display name.",
        delivery, "lxmf.delivery", app_data=lxmf_app_data())

    delivery.display_name = None
    add("lxmf_delivery_nil_name",
        "LXMRouter announce with no display name: the first app data element is nil.",
        delivery, "lxmf.delivery", app_data=lxmf_app_data())

    delivery.display_name = "  Padded\x00 Name  "
    add("lxmf_delivery_padded_name",
        "LXMRouter announce whose display name has surrounding spaces and a NUL byte, "
        "which LXMF strips when reading it.",
        delivery, "lxmf.delivery", app_data=lxmf_app_data())

    node = RNS.Destination(identity, RNS.Destination.IN, RNS.Destination.SINGLE, "nomadnetwork", "node")
    add("nomadnetwork_node",
        "nomadnetwork.node announce: app data is the node name as plain UTF-8. Stamped.",
        node, "nomadnetwork.node", app_data=NODE_NAME.encode("utf-8"))
    add("nomadnetwork_node_unstamped",
        "nomadnetwork.node announce without a destination stamp.",
        node, "nomadnetwork.node", app_data=NODE_NAME.encode("utf-8"), stamped=False)

    telephony = RNS.Destination(identity, RNS.Destination.IN, RNS.Destination.SINGLE, "lxst", "telephony")
    add("lxst_telephony",
        "lxst.telephony announce without application data. Stamped.",
        telephony, "lxst.telephony")

    # LXMRouter.enable_propagation schedules a delayed announce of its own. Generate
    # the stamp of the propagation destination beforehand with a throwaway
    # destination, so that the router finds it in the stamp store and the announces
    # below are built long before the delayed one fires.
    stamp_seed = RNS.Destination(identity, RNS.Destination.IN, RNS.Destination.SINGLE, "lxmf", "propagation")
    emit_announce(stamp_seed)
    RNS.Transport.deregister_destination(stamp_seed)

    router.enable_propagation()
    propagation = router.propagation_destination
    if propagation.stamp is None:
        raise RuntimeError("the propagation destination did not load its stored stamp")
    add("lxmf_propagation",
        "lxmf.propagation announce with app data built by LXMRouter.get_propagation_node_app_data "
        "for an active propagation node. Stamped.",
        propagation, "lxmf.propagation", app_data=router.get_propagation_node_app_data())
    add("lxmf_propagation_unstamped",
        "The same propagation node announce without a destination stamp.",
        propagation, "lxmf.propagation", app_data=router.get_propagation_node_app_data(), stamped=False)

    # Re-headered copies of the main LXMF announce.
    main_raw = bytes.fromhex(main["raw"])
    transport_id = RNS.Identity().hash
    vectors.append(derived_vector(
        main, "lxmf_delivery_header2",
        "The lxmf_delivery announce as a transport node rebroadcasts it: HEADER_2, transport type "
        "TRANSPORT, the transport node's identity hash, 3 hops.",
        forward_announce(main_raw, transport_id, 3)))
    vectors.append(derived_vector(
        main, "lxmf_delivery_hops_7",
        "The lxmf_delivery announce with the hop count rewritten to 7 by Transport.mangle_hops.",
        RNS.Transport.mangle_hops(main_raw, 7)))
    return vectors


def packet_vectors(identity):
    """Build packets that are not announces, for the generic packet parser."""
    vectors = []

    plain = RNS.Destination(None, RNS.Destination.OUT, RNS.Destination.PLAIN, "rnskit", "vectors", "plain")
    packet = RNS.Packet(plain, b"plain payload", create_receipt=False)
    packet.pack()
    fields = packet_fields(packet.raw)
    fields.update({"name": "plain_data", "description": "Unencrypted DATA packet to a PLAIN destination."})
    vectors.append(fields)

    single = RNS.Destination(identity, RNS.Destination.OUT, RNS.Destination.SINGLE, "rnskit", "vectors", "single")
    packet = RNS.Packet(single, b"encrypted payload", create_receipt=False)
    packet.pack()
    fields = packet_fields(packet.raw)
    fields.update({"name": "single_data", "description": "Encrypted DATA packet to a SINGLE destination."})
    vectors.append(fields)

    # Insert the packet into transport the way Transport.outbound does for a
    # destination more than one hop away: HEADER_2, transport type TRANSPORT,
    # and the next hop's identity hash in front of the destination hash.
    next_hop = RNS.Identity().hash
    new_flags = (RNS.Packet.HEADER_2) << 6 | (RNS.Transport.TRANSPORT) << 4 | (packet.flags & 0b00001111)
    new_raw = struct.pack("!B", new_flags) + packet.raw[1:2] + next_hop + packet.raw[2:]
    fields = packet_fields(RNS.Transport.mangle_hops(new_raw, 2))
    fields.update({
        "name": "single_data_header2",
        "description": "The single_data packet inserted into transport: HEADER_2 with the next hop's "
                       "identity hash, 2 hops.",
    })
    vectors.append(fields)

    request = RNS.Destination(None, RNS.Destination.OUT, RNS.Destination.PLAIN, "rnstransport", "path", "request")
    packet = RNS.Packet(request, identity.hash + RNS.Identity.get_random_hash(), create_receipt=False)
    packet.pack()
    fields = packet_fields(packet.raw)
    fields.update({"name": "path_request", "description": "Path request: DATA packet to the PLAIN destination "
                                                          "rnstransport.path.request."})
    vectors.append(fields)
    return vectors



FP = RNS.Stamps.COST_FP
STAMP_LENGTH = RNS.Identity.STAMPLENGTH
STAMPED_NAME = "Stämp Tester ✓"


def stamp_checks(costs, validate):
    """Sort costs by the reference's verdict: those a stamp satisfies and those it does not."""
    verdicts = {"valid_at": [], "invalid_at": []}
    for cost in costs:
        verdicts["valid_at" if validate(cost) else "invalid_at"].append(cost)
    return verdicts


def costs_around(value):
    """Return costs just below, at, and just above a stamp value, plus the reference defaults."""
    value = min(float(value), float(RNS.Transport.STAMP_COST_CAP))
    step = 1 / FP
    costs = [0, value - 1, value - step, value, value + step, value + 1, 15.8, 23.5, 25.0,
             RNS.Transport.STAMP_COST_CAP]
    return sorted({float(cost) for cost in costs if 0 <= cost <= RNS.Transport.STAMP_COST_CAP})


class Proxy:
    """Stand in for an object, with some of its attributes replaced."""

    def __init__(self, target, **overrides):
        """Wrap ``target`` and remember the attributes to replace."""
        self._target = target
        self._overrides = overrides

    def __getattr__(self, name):
        """Return the replacement of an attribute, or the attribute of the wrapped object."""
        overrides = object.__getattribute__(self, "_overrides")
        if name in overrides:
            return overrides[name]
        return getattr(object.__getattribute__(self, "_target"), name)


class PatchedHash:
    """Make the hash function seen by ``RNS.Stamps`` return a chosen digest inside a ``with`` block.

    This feeds hand-made digests to the reference's own ``stamp_value`` and
    ``stamp_valid``, to reach digests that no search would ever find. Only the
    name ``RNS`` inside the ``RNS.Stamps`` module is replaced, so the rest of the
    running Reticulum instance keeps the real hash function.
    """

    def __init__(self, digest):
        """Remember the digest to return."""
        self.digest = digest

    def __enter__(self):
        """Install the replacement."""
        digest = self.digest
        RNS.Stamps.RNS = Proxy(RNS, Identity=Proxy(RNS.Identity, full_hash=lambda data: digest))
        return self

    def __exit__(self, *exc):
        """Restore the real module."""
        RNS.Stamps.RNS = RNS
        return False


def crafted_digest_vectors():
    """Build digests at the edges of the value function and of the targets."""
    tab = RNS.Stamps.TAB
    top = RNS.Stamps.MANTISSA_BITS + 1
    cases = [
        ("zero", 0),
        ("one", 1),
        ("two", 2),
        ("all_ones", (1 << 256) - 1),
        ("top_bit_only", 1 << 255),
        ("shorter_than_mantissa", 0x2d413cccf >> 9),
        ("exactly_mantissa_length_lowest", 1 << (top - 1)),
        ("exactly_mantissa_length_highest", (1 << top) - 1),
        ("one_bit_longer_than_mantissa", 1 << top),
    ]
    for index in (0, 1, 128, 255):
        for zeros in (0, 7, 23, 24, 100, 221):
            shift = 256 - zeros - top
            base = tab[index] << shift
            label = f"tab_{index}_lz_{zeros}"
            cases.append((label, base))
            cases.append((f"{label}_minus_one", base - 1))
            cases.append((f"{label}_plus_one", base + 1))
            cases.append((f"{label}_low_bits_set", base | ((1 << shift) - 1)))
    for cost in (1 / FP, 1, 8, 12.5, 15.8, 23.5, 23.5 + 1 / FP, 25, 39.99, 100):
        target = RNS.Stamps.target_from_cost(cost)
        label = f"target_{RNS.Stamps.cost_to_fp(cost)}"
        cases.append((label, target))
        cases.append((f"{label}_minus_one", target - 1))
        cases.append((f"{label}_plus_one", target + 1))

    vectors = []
    seen = set()
    for name, number in cases:
        if not 0 <= number < (1 << 256) or name in seen:
            continue
        seen.add(name)
        digest = number.to_bytes(32, "big")
        with PatchedHash(digest):
            value = RNS.Stamps.stamp_value(b"material", b"stamp")
            legacy = RNS.Stamps.stamp_value_legacy(b"material", b"stamp")
            checks = stamp_checks(costs_around(value),
                                  lambda cost: RNS.Stamps.stamp_valid(b"stamp", cost, b"material"))
        vectors.append({"name": name, "digest": hexlify(digest), "value": float(value),
                        "leading_zero_bits": legacy, "checks": checks})
    return vectors


def first_stamp_in_counter_order(material, prefix, cost):
    """Find the first stamp ``prefix | counter`` that satisfies ``cost``, counting up from zero.

    This is the search order of ``Stamp.search`` in RNSKit, judged with the
    reference's own target.
    """
    target = RNS.Stamps.target_from_cost(cost)
    counter = 0
    while True:
        stamp = prefix + counter.to_bytes(8, "big")
        if int.from_bytes(hashlib.sha256(material + stamp).digest(), "big") <= target:
            return stamp, counter + 1
        counter += 1


def stamp_vectors():
    """Build the vectors of the stamp primitives in ``RNS.Stamps``."""
    cost_samples = [
        -3, 0, 0.001, 1 / 512, 1 / 256, 0.5, 1, 7.99, 8, 8.001953125, 12.5, 12.502, 15.8, 23.4, 23.498, 23.5,
        23.501, 23.502, 25, 25.0019, 25.002, 39.99, 40, 99.99, 99.998, 100, 100.5, 1000,
    ]
    costs = []
    for cost in cost_samples:
        fixed = RNS.Stamps.cost_to_fp(cost)
        costs.append({
            "cost": cost,
            "fixed_point": fixed,
            "quantized": RNS.Stamps.quantize_cost(cost),
            "cost_bytes": hexlify(RNS.Stamps.cost_to_bytes(cost)),
            # 33 bytes, because the target of a cost of zero is 2^256.
            "target": hexlify(RNS.Stamps.target_from_fp(fixed).to_bytes(33, "big")),
        })

    values = []

    def add_value(name, material, stamp):
        """Record what the reference derives from one material and stamp."""
        workblock = RNS.Stamps.stamp_workblock(material, expand_rounds=0)
        value = RNS.Stamps.stamp_value(workblock, stamp)
        values.append({
            "name": name,
            "material": hexlify(material),
            "stamp": hexlify(stamp),
            "digest": hexlify(RNS.Identity.full_hash(material + stamp)),
            "value": float(value),
            "leading_zero_bits": RNS.Stamps.stamp_value_legacy(workblock, stamp),
            "checks": stamp_checks(costs_around(value), lambda cost: RNS.Stamps.stamp_valid(stamp, cost, workblock)),
        })

    # Arbitrary, unsearched stamps of many shapes.
    lengths = [(0, 14), (0, 0), (1, 1), (32, 14), (41, 14), (42, 14), (50, 14), (55, 32), (90, 14), (90, 32),
               (114, 14), (119, 14), (128, 14), (200, 32), (300, 64)]
    for index, (material_length, stamp_length) in enumerate(lengths):
        add_value(f"random_{material_length}_{stamp_length}",
                  deterministic_bytes(f"stamp-material-{index}", material_length),
                  deterministic_bytes(f"stamp-{index}", stamp_length))
    for index in range(48):
        add_value(f"random_announce_shape_{index}",
                  deterministic_bytes(f"stamp-material-a{index}", 90),
                  deterministic_bytes(f"stamp-a{index}", STAMP_LENGTH))

    # Stamps found by the reference's own generator at low, fractional costs.
    generated = [(6, 14), (7.25, 14), (8, 14), (8.5, 32), (9.75, 14), (10.1, 14), (11.3, 14), (12.5, 14),
                 (13.37, 32), (15.8, 14)]
    for index, (cost, size) in enumerate(generated):
        material = deterministic_bytes(f"generated-material-{index}", 90 if size == 14 else 32)
        stamp, value = RNS.Stamps.generate_stamp(material, cost, expand_rounds=0, size=size)
        if stamp is None or value < RNS.Stamps.quantize_cost(cost):
            raise RuntimeError(f"the reference did not generate a stamp of cost {cost}")
        add_value(f"generated_cost_{cost}_size_{size}", material, stamp)
        values[-1]["generated_for_cost"] = cost

    # The deterministic search order of RNSKit, for layouts that put the counter
    # at different places of the SHA-256 blocks.
    searches = []
    shapes = [(90, 6, 10.3), (32, 6, 9.0), (0, 0, 8.0), (50, 6, 9.5), (119, 6, 8.7), (200, 24, 11.0),
              (41, 6, 9.25), (57, 6, 8.1), (58, 6, 10.0), (1, 0, 12.0)]
    for index, (material_length, prefix_length, cost) in enumerate(shapes):
        material = deterministic_bytes(f"search-material-{index}", material_length)
        prefix = deterministic_bytes(f"search-prefix-{index}", prefix_length)
        stamp, rounds = first_stamp_in_counter_order(material, prefix, cost)
        workblock = RNS.Stamps.stamp_workblock(material, expand_rounds=0)
        assert RNS.Stamps.stamp_valid(stamp, cost, workblock)
        searches.append({
            "material": hexlify(material),
            "prefix": hexlify(prefix),
            "cost": cost,
            "stamp": hexlify(stamp),
            "rounds": rounds,
            "value": float(RNS.Stamps.stamp_value(workblock, stamp)),
        })

    return {
        "constants": {
            "stamp_length": STAMP_LENGTH,
            "ext_payload_marker": RNS.Identity.EXTPAYLOADMARKER,
            "stamp_cost_cap": RNS.Transport.STAMP_COST_CAP,
            "link_cost_cap": RNS.Transport.LINK_COST_CAP,
            "default_destination_cost": 23.5,
            "default_destination_value": 25.0,
            "default_pr_cost": 15.8,
            "default_pr_value": 15.8,
            "default_lr_cost": 12.5,
            "configured_destination_cost": RNS.Transport.DESTINATION_COST,
            "configured_destination_value": RNS.Transport.DESTINATION_VALUE,
            "configured_pr_cost": RNS.Transport.PR_COST,
            "configured_pr_value": RNS.Transport.PR_VALUE,
            "configured_lr_cost": RNS.Transport.LR_COST,
            "stamps_enabled": RNS.Transport.STAMPS_ENABLED,
            "stamps_enforced": RNS.Transport.STAMPS_ENFORCED,
            "mantissa_bits": RNS.Stamps.MANTISSA_BITS,
            "cost_fp_bits": RNS.Stamps.COST_FP_BITS,
            "workblock_expand_rounds": RNS.Stamps.WORKBLOCK_EXPAND_ROUNDS,
            "mantissa_table": [format(entry, "x") for entry in RNS.Stamps.TAB],
            "mantissa_table_digest": RNS.Stamps.TAB_DIGEST,
        },
        "costs": costs,
        "digests": crafted_digest_vectors(),
        "values": values,
        "searches": searches,
    }


def lxmf_app_data_vectors():
    """Build lxmf.delivery announce app data with LXMF's own ``get_announce_app_data``."""
    cases = [
        (STAMPED_NAME, None), (STAMPED_NAME, 8), (STAMPED_NAME, 8.0), (STAMPED_NAME, 12.5), (STAMPED_NAME, 23.7),
        (None, None), ("", None), (None, 16), ("Zero", 0), ("Tiny", 0.001), ("Half step", 1 / 512),
        ("Cap", 100), ("Almost cap", 99.999), ("Negative", -1), ("A" * 64, 99),
    ]
    vectors = []
    for display_name, stamp_cost in cases:
        destination_hash = deterministic_bytes("lxmf-app-data", 16)
        # The method only reads the delivery destination table of the router.
        router = types.SimpleNamespace(delivery_destinations={
            destination_hash: types.SimpleNamespace(display_name=display_name, stamp_cost=stamp_cost),
        })
        app_data = LXMF.LXMRouter.get_announce_app_data(router, destination_hash)
        vectors.append({
            "display_name": display_name,
            "stamp_cost": stamp_cost,
            "app_data": hexlify(app_data),
            "decoded_display_name": LXMF.display_name_from_app_data(app_data),
            "decoded_stamp_cost": json_number(LXMF.stamp_cost_from_app_data(app_data)),
        })
    return vectors


def announce_check(raw, cost):
    """Record how ``validate_announce`` judges an announce at one required stamp cost.

    ``cost`` None stands for the cost the reference picks on its own, which is
    ``RNS.Transport.DESTINATION_COST`` for a packet without a receiving interface.
    """
    def validate(enforced):
        """Validate from scratch, with or without stamp enforcement."""
        RNS.Identity.announce_valid_cache.clear()
        RNS.Identity.announce_invalid_cache.clear()
        previous = RNS.Transport.STAMPS_ENFORCED
        RNS.Transport.STAMPS_ENFORCED = enforced
        try:
            packet = RNS.Packet(None, raw)
            if not packet.unpack():
                raise ValueError("the reference implementation rejected a generated packet")
            verdict = RNS.Identity.validate_announce(packet, signal_stamp=True, required_value=cost)
            result = RNS.Identity.announce_valid_cache.get(packet.packet_hash)
        finally:
            RNS.Transport.STAMPS_ENFORCED = previous
        return verdict, result

    enforced_verdict, _ = validate(True)
    relaxed_verdict, relaxed = validate(False)
    RNS.Identity.announce_valid_cache.clear()
    RNS.Identity.announce_invalid_cache.clear()
    if relaxed_verdict is not True or relaxed is None:
        raise RuntimeError("the reference implementation rejected the signature of its own announce")
    if enforced_verdict is True:
        signal = "valid"
    elif enforced_verdict in ("no_stamp", "invalid_stamp"):
        signal = enforced_verdict
    else:
        raise RuntimeError(f"unexpected verdict {enforced_verdict!r}")
    return {
        "cost": RNS.Transport.DESTINATION_COST if cost is None else cost,
        "reference_default": cost is None,
        # Verdict with stamps enforced, and what the reference signals to Transport.
        "accepted": enforced_verdict is True,
        "signal": signal,
        # What the reference hands to applications when stamps are not enforced.
        "app_data": hexlify(relaxed["app_data"] or b""),
        "stamp_removed": relaxed["lr_cost"] is not None,
        "stamp_value": None if relaxed["stamp_value"] is None else float(relaxed["stamp_value"]),
        "link_request_cost": relaxed["lr_cost"],
    }


def stamp_announce_vector(name, description, raw, identity, full_name, costs):
    """Describe an announce and how the reference judges it at several required costs."""
    packet = RNS.Packet(None, raw)
    packet.unpack()
    offset = KEY_LENGTH + NAME_HASH_LENGTH
    random_hash = packet.data[offset:offset + RANDOM_HASH_LENGTH]
    offset += RANDOM_HASH_LENGTH
    wire_app_data = packet.data[offset + SIGNATURE_LENGTH:]
    assert packet.context_flag == RNS.Packet.FLAG_UNSET
    return {
        "name": name,
        "description": description,
        "raw": hexlify(raw),
        "full_name": full_name,
        "private_key": hexlify(identity.get_private_key()),
        "public_key": hexlify(identity.get_public_key()),
        "destination_hash": hexlify(packet.destination_hash),
        "random_hash": hexlify(random_hash),
        "emitted": RNS.Transport.announce_emitted(packet),
        "app_data_wire": hexlify(wire_app_data),
        "checks": [announce_check(raw, cost) for cost in costs],
    }


def stamp_announce_vectors():
    """Build announces of fresh identities whose stamps sit at chosen values.

    One announce is stamped with the configured (normally default) value. The
    others carry cheap stamps and are judged at required costs around their own
    value, which gives accept and reject verdicts right at the threshold.
    """
    vectors = []
    step = 1 / FP

    def destination_for(identity, value):
        """Create an lxmf.delivery destination whose stamp targets ``value``."""
        previous = RNS.Transport.DESTINATION_VALUE
        RNS.Transport.DESTINATION_VALUE = value
        try:
            destination = RNS.Destination(identity, RNS.Destination.IN, RNS.Destination.SINGLE, "lxmf", "delivery")
            # Building an announce generates the stamp.
            emit_announce(destination)
        finally:
            RNS.Transport.DESTINATION_VALUE = previous
        if destination.stamp is None or destination.stamp_value < RNS.Stamps.quantize_cost(value):
            raise RuntimeError(f"the reference did not stamp a destination at value {value}")
        return destination

    def stamped(destination, app_data):
        """Build a stamped announce with the stamp the destination already has."""
        previous = RNS.Transport.DESTINATION_VALUE
        RNS.Transport.DESTINATION_VALUE = 0
        try:
            return emit_announce(destination, app_data=app_data)
        finally:
            RNS.Transport.DESTINATION_VALUE = previous

    def around(value):
        """Required costs around a stamp value, the reference default last."""
        return [0, value - 1, value - step, value, value + step, value + 1, 23.5, 25.0, 100, None]

    def near(value):
        """The required costs right at a stamp value, the reference default last."""
        return [0, value, value + step, None]

    def lxmf_app_data(display_name, stamp_cost=None):
        """App data for a display name, built by LXMF."""
        router = types.SimpleNamespace(delivery_destinations={
            b"": types.SimpleNamespace(display_name=display_name, stamp_cost=stamp_cost),
        })
        return LXMF.LXMRouter.get_announce_app_data(router, b"")

    # A fresh identity stamped with the configured value: 25.0 unless overridden.
    identity = RNS.Identity()
    destination = destination_for(identity, RNS.Transport.DESTINATION_VALUE)
    raw = stamped(destination, lxmf_app_data(STAMPED_NAME, 8))
    vectors.append(stamp_announce_vector(
        "fresh_identity_configured_value",
        "lxmf.delivery announce of a fresh identity, no ratchet, stamped with the configured destination value.",
        raw, identity, "lxmf.delivery", around(destination.stamp_value)))
    vectors[-1].update({"stamp": hexlify(destination.stamp), "stamp_value": float(destination.stamp_value),
                        "display_name": STAMPED_NAME})

    # Cheap stamps at fractional values.
    for index, value in enumerate((8.0, 9.3, 10.75, 11.5, 12.0, 13.2)):
        identity = RNS.Identity()
        destination = destination_for(identity, value)
        name = f"Weak {index}"
        raw = stamped(destination, lxmf_app_data(name))
        vectors.append(stamp_announce_vector(
            f"weak_stamp_{index}",
            f"lxmf.delivery announce of a fresh identity whose stamp was generated for a value of {value}. "
            "A node with default settings rejects it.",
            raw, identity, "lxmf.delivery", around(destination.stamp_value)))
        vectors[-1].update({"stamp": hexlify(destination.stamp), "stamp_value": float(destination.stamp_value),
                            "display_name": name})

    # Hand-made trailers around one valid cheap stamp, signed by the reference.
    identity = RNS.Identity()
    destination = destination_for(identity, 10.0)
    stamp = destination.stamp
    value = float(destination.stamp_value)
    name = "Crafted".encode("utf-8")
    weakened = bytes([stamp[0] ^ 0x01]) + stamp[1:]
    marker = RNS.Identity.EXTPAYLOADMARKER
    trailers = [
        ("reference_layout", "the layout the reference writes: flags 0, link cost 12.5",
         bytes([marker, 0x00]) + stamp + bytes([0x80, 0x0C])),
        ("nonzero_flags", "a flags byte that is not zero, which the reference ignores",
         bytes([marker, 0x5A]) + stamp + bytes([0x80, 0x0C])),
        ("link_cost_zero", "a link cost of zero",
         bytes([marker, 0x00]) + stamp + bytes([0x00, 0x00])),
        ("link_cost_at_cap", "a link cost of exactly 100",
         bytes([marker, 0x00]) + stamp + bytes([0x00, 0x64])),
        ("link_cost_above_cap", "a link cost of 100 + 1/256, which is not a known format",
         bytes([marker, 0x00]) + stamp + bytes([0x01, 0x64])),
        ("reserved_bit_set", "the reserved top bit of the last byte set",
         bytes([marker, 0x00]) + stamp + bytes([0x80, 0x8C])),
        ("wrong_marker", "a first byte that is not the marker",
         bytes([0xC0, 0x00]) + stamp + bytes([0x80, 0x0C])),
        ("weakened_stamp", "one bit of the stamp flipped",
         bytes([marker, 0x00]) + weakened + bytes([0x80, 0x0C])),
        ("zero_stamp", "a stamp of zeros",
         bytes([marker, 0x00]) + bytes(STAMP_LENGTH) + bytes([0x80, 0x0C])),
    ]
    for label, text, trailer in trailers:
        assert len(trailer) == RNS.Identity.EXTPAYLOADLENGTH
        raw = emit_announce(destination, app_data=name + trailer, stamped=False)
        vectors.append(stamp_announce_vector(
            f"crafted_{label}", f"lxmf.delivery announce in the legacy name format whose app data ends with {text}.",
            raw, identity, "lxmf.delivery", near(value)))
    raw = emit_announce(destination, app_data=(bytes([marker, 0x00]) + stamp + bytes([0x80, 0x0C]))[1:], stamped=False)
    vectors.append(stamp_announce_vector(
        "crafted_seventeen_bytes", "lxmf.delivery announce whose app data is a stamp trailer without its first byte.",
        raw, identity, "lxmf.delivery", near(value)))
    raw = emit_announce(destination, app_data=bytes([marker, 0x00]) + stamp + bytes([0x80, 0x0C]), stamped=False)
    vectors.append(stamp_announce_vector(
        "crafted_trailer_only", "lxmf.delivery announce whose app data is nothing but a stamp trailer.",
        raw, identity, "lxmf.delivery", near(value)))
    return vectors


def identity_key_vector():
    """Export a fresh identity with its private key, for key import and export."""
    identity = RNS.Identity()
    message = "RNSKit signature vector ✍".encode("utf-8")
    reloaded = RNS.Identity.from_bytes(identity.get_private_key())
    assert reloaded.get_public_key() == identity.get_public_key()
    destinations = {}
    for full_name in KNOWN_ASPECTS:
        app_name, *aspects = full_name.split(".")
        destinations[full_name] = hexlify(RNS.Destination.hash(identity, app_name, *aspects))
    return {
        "private_key": hexlify(identity.get_private_key()),
        "public_key": hexlify(identity.get_public_key()),
        "identity_hash": hexlify(identity.hash),
        "destination_hashes": destinations,
        "message": hexlify(message),
        "signature": hexlify(identity.sign(message)),
    }


def identity_file_vectors():
    """Write identity files for fixed private keys with the reference and describe them.

    Each key goes through ``RNS.Identity.to_file`` and back through ``RNS.Identity.from_file``;
    the vector holds the exact file bytes, the text encodings other apps use for the same bytes,
    and the identity hash and ``lxmf.delivery`` destination hash the reference derives.
    """
    keys = [
        ("deterministic_a", deterministic_bytes("rnskit identity file a", KEY_LENGTH)),
        ("deterministic_b", deterministic_bytes("rnskit identity file b", KEY_LENGTH)),
        ("counting", bytes(range(1, 65))),
    ]
    vectors = []
    for name, private_key in keys:
        identity = RNS.Identity.from_bytes(private_key)
        assert identity is not None, name
        path = os.path.join(WORK_DIR, f"{name}.key")
        assert identity.to_file(path)
        with open(path, "rb") as key_file:
            file_bytes = key_file.read()
        assert file_bytes == private_key, name
        reloaded = RNS.Identity.from_file(path)
        assert reloaded.get_public_key() == identity.get_public_key(), name
        vectors.append({
            "name": name,
            "file": hexlify(file_bytes),
            "hex": file_bytes.hex(),
            "base32": base64.b32encode(file_bytes).decode("ascii"),
            "base64": base64.b64encode(file_bytes).decode("ascii"),
            "base64_urlsafe": base64.urlsafe_b64encode(file_bytes).decode("ascii"),
            "public_key": hexlify(identity.get_public_key()),
            "identity_hash": hexlify(identity.hash),
            "lxmf_delivery": hexlify(RNS.Destination.hash(identity, "lxmf", "delivery")),
        })
    return {
        "generator": "tools/gen_vectors.py --identity-files",
        "versions": {"rns": RNS.__version__, "python": platform.python_version()},
        "identity_files": vectors,
    }


def path_request_vectors():
    """Build path requests, stamped by ``RNS.Transport.stamp_path_request``."""
    vectors = []
    transport_id = RNS.Transport.identity.hash
    request_destination = RNS.Destination(None, RNS.Destination.OUT, RNS.Destination.PLAIN,
                                          RNS.Transport.APP_NAME, "path", "request")

    def describe(name, description, data):
        """Pack the payload as ``request_path`` does and record how the reference reads it."""
        packet = RNS.Packet(request_destination, data, packet_type=RNS.Packet.DATA,
                            transport_type=RNS.Transport.BROADCAST, header_type=RNS.Packet.HEADER_1,
                            create_receipt=False)
        packet.pack()
        fields = packet_fields(packet.raw)
        accepted_length = len(data) in (RNS.Transport.PR_STAMPED_LENGTH, RNS.Transport.PR_LENGTH,
                                        RNS.Transport.PR_LEGACY_LENGTH)
        parsed = RNS.Transport.parse_path_request(data) if accepted_length else None
        fields.update({"name": name, "description": description, "parsed": None})
        if parsed is not None:
            destination_hash, parsed_transport_id, tag, ext_payload = parsed
            stamp = None
            value = None
            checks = stamp_checks([], None)
            if ext_payload is not None and ext_payload[0] == RNS.Identity.EXTPAYLOADMARKER:
                stamp = ext_payload[RNS.Transport.PR_EXT_HEADERLENGTH:]
                workblock = RNS.Stamps.stamp_workblock(RNS.Transport.pr_stamp_material(destination_hash, tag),
                                                       expand_rounds=0)
                value = float(RNS.Stamps.stamp_value(workblock, stamp))
                costs = costs_around(value)
                checks = stamp_checks(costs, lambda cost: RNS.Transport.validate_pr_stamp(
                    stamp, destination_hash, tag, required_value=cost))
            fields["parsed"] = {
                "destination_hash": hexlify(destination_hash),
                "transport_id": hexlify(parsed_transport_id),
                "tag": hexlify(tag),
                "ext_flags": None if ext_payload is None else ext_payload[1],
                "stamp": hexlify(stamp),
                "stamp_value": value,
                # Verdict at the cost the reference requires by default.
                "accepted_by_default": bool(stamp is not None and RNS.Transport.validate_pr_stamp(
                    stamp, destination_hash, tag)),
                "checks": checks,
            }
        vectors.append(fields)

    for index in range(4):
        destination_hash = deterministic_bytes(f"path-request-{index}", 16)
        tag, ext_payload = RNS.Transport.stamp_path_request(destination_hash, return_payload=True)
        data = destination_hash + transport_id + tag + ext_payload
        describe(f"stamped_{index}",
                 "Path request stamped by Transport.stamp_path_request with the default value.", data)

    destination_hash = deterministic_bytes("path-request-plain", 16)
    tag = RNS.Identity.get_random_hash()
    _, ext_payload = RNS.Transport.stamp_path_request(destination_hash, tag=tag, return_payload=True)
    stamp = ext_payload[2:]
    describe("unstamped", "Path request in the format of Reticulum before 1.6: no stamp.",
             destination_hash + transport_id + tag)
    describe("legacy", "Path request in the oldest format: no transport identifier, no stamp.",
             destination_hash + tag)
    describe("relayed_unstamped",
             "Unstamped path request as a stamp-aware node relays it: flags 0xFF and a stamp of zeros.",
             destination_hash + transport_id + tag + bytes([RNS.Identity.EXTPAYLOADMARKER, 0xFF]) + bytes(STAMP_LENGTH))
    describe("wrong_marker", "Stamped path request whose extension does not start with the marker byte.",
             destination_hash + transport_id + tag + bytes([0xC0, 0x00]) + stamp)
    describe("weakened_stamp", "Stamped path request with one bit of the stamp flipped.",
             destination_hash + transport_id + tag + bytes([RNS.Identity.EXTPAYLOADMARKER, 0x00])
             + bytes([stamp[0] ^ 0x01]) + stamp[1:])
    describe("stamp_for_other_tag", "Stamped path request whose stamp was made for another tag.",
             destination_hash + transport_id + RNS.Identity.get_random_hash() + ext_payload)
    describe("nonzero_flags", "Stamped path request with a flags byte that is not zero.",
             destination_hash + transport_id + tag + bytes([RNS.Identity.EXTPAYLOADMARKER, 0x5A]) + stamp)
    describe("odd_length", "A payload of 49 bytes, which the reference treats as a protocol violation.",
             destination_hash + transport_id + tag + b"\x00")
    return vectors


def tagged(value):
    """Convert a Python value into a typed JSON description of its MessagePack form."""
    if value is None:
        return {"type": "nil"}
    if isinstance(value, bool):
        return {"type": "bool", "bool": value}
    if isinstance(value, int):
        return {"type": "int", "int": str(value)}
    if isinstance(value, float):
        return {"type": "float", "bits": struct.pack(">d", value).hex()}
    if isinstance(value, str):
        return {"type": "string", "string": value}
    if isinstance(value, (bytes, bytearray)):
        return {"type": "binary", "hex": bytes(value).hex()}
    if isinstance(value, msgpack.Ext):
        return {"type": "ext", "ext_type": value.type, "hex": bytes(value.data).hex()}
    if isinstance(value, (list, tuple)):
        return {"type": "array", "items": [tagged(item) for item in value]}
    if isinstance(value, dict):
        return {"type": "map", "pairs": [{"key": tagged(k), "value": tagged(v)} for k, v in value.items()]}
    raise TypeError(f"no MessagePack description for {type(value)}")


def msgpack_vectors(announces):
    """Build MessagePack vectors with the encoder that RNS and LXMF use themselves."""
    cases = [
        ("nil", None),
        ("true", True),
        ("false", False),
        ("float_1_5", 1.5),
        ("float_zero", 0.0),
        ("float_negative", -2.5e-3),
        ("float_stamp_cost", 12.5),
        ("string_empty", ""),
        ("string_fixstr", "lxmd"),
        ("string_fixstr_31", "a" * 31),
        ("string_str8_32", "b" * 32),
        ("string_str8_255", "c" * 255),
        ("string_str16_256", "d" * 256),
        ("string_unicode", DISPLAY_NAME),
        ("binary_empty", b""),
        ("binary_bin8_1", b"\x7e"),
        ("binary_bin8_255", deterministic_bytes("bin8", 255)),
        ("binary_bin16_256", deterministic_bytes("bin16", 256)),
        ("array_empty", []),
        ("array_fixarray_15", list(range(15))),
        ("array_array16_16", list(range(16))),
        ("array_mixed", [None, True, -1, 1.5, "s", b"b", [1, [2, [3]]], {1: 2}]),
        ("map_empty", {}),
        ("map_fixmap", {0: "1.3.2", 1: b"name", 0xFE: "lxmd"}),
        ("map_fixmap_15", {n: n * n for n in range(15)}),
        ("map_map16_16", {n: str(n) for n in range(16)}),
        ("map_mixed_keys", {"key": 1, b"bin": 2, 3: [4, 5], None: None, True: False}),
        ("map_nested", {1: {2: {3: {4: [5]}}}}),
        ("ext_fixext1", msgpack.Ext(5, b"\x01")),
        ("ext_fixext2", msgpack.Ext(6, b"\x01\x02")),
        ("ext_fixext4", msgpack.Ext(7, deterministic_bytes("ext4", 4))),
        ("ext_fixext8", msgpack.Ext(8, deterministic_bytes("ext8", 8))),
        ("ext_fixext16", msgpack.Ext(9, deterministic_bytes("ext16", 16))),
        ("ext_ext8_3", msgpack.Ext(10, b"\x01\x02\x03")),
        ("ext_ext16_300", msgpack.Ext(127, deterministic_bytes("ext300", 300))),
        ("ext_negative_type", msgpack.Ext(-2, b"\xff")),
        ("lxmf_delivery_app_data_shape", [DISPLAY_NAME.encode("utf-8"), 8, [0], 8.0]),
        ("lxmf_delivery_app_data_nil_name", [None, None, [0], None]),
    ]
    integers = [
        0, 1, 127, 128, 255, 256, 65535, 65536, 2**32 - 1, 2**32, 2**63 - 1, 2**63, 2**64 - 1,
        -1, -32, -33, -128, -129, -32768, -32769, -(2**31), -(2**31) - 1, -(2**63),
    ]
    for number in integers:
        label = f"int_{number}" if number >= 0 else f"int_minus_{-number}"
        cases.append((label, number))

    vectors = [{"name": name, "packed": hexlify(msgpack.packb(value)), "value": tagged(value)}
               for name, value in cases]

    # Single-precision floats are not produced by default, but they are valid input.
    vectors.append({
        "name": "float32_1_5",
        "packed": hexlify(msgpack.packb(1.5, force_float_precision="single")),
        "value": tagged(1.5),
    })

    # Real app data taken from the announces above.
    for announce in announces:
        if announce["name"] in ("lxmf_delivery", "lxmf_delivery_fractional_stamp_cost",
                                "lxmf_delivery_nil_name", "lxmf_propagation"):
            app_data = bytes.fromhex(announce["app_data"])
            vectors.append({
                "name": f"app_data_{announce['name']}",
                "packed": hexlify(app_data),
                "value": tagged(msgpack.unpackb(app_data)),
            })

    # Every vector must survive a round trip through the reference decoder.
    for vector in vectors:
        assert tagged(msgpack.unpackb(bytes.fromhex(vector["packed"]))) == vector["value"], vector["name"]
    return vectors


def main():
    """Parse the command line, generate every vector, and print the JSON document."""
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument(
        "--destination-value", type=float, default=None,
        help="target value and required cost of destination stamps. Defaults to the reference "
             "defaults. Use a small value such as 8 for a quick run while developing.",
    )
    parser.add_argument(
        "--identity-files", action="store_true",
        help="print only the identity file vectors (quick: no Reticulum instance, no stamps).",
    )
    args = parser.parse_args()

    if args.identity_files:
        json.dump(identity_file_vectors(), JSON_OUT, indent=2, ensure_ascii=False, sort_keys=False)
        JSON_OUT.write("\n")
        JSON_OUT.flush()
        return

    started = time.time()
    RNS.Reticulum(configdir=write_config(args.destination_value), loglevel=RNS.LOG_NOTICE)

    # The stamp primitives come first: some of them briefly replace the hash
    # function that RNS.Stamps sees, which must not overlap with stamp generation
    # that LXMF schedules in the background later on.
    stamps = stamp_vectors()

    identity = RNS.Identity()
    announces = announce_vectors(identity)
    sample_packet = bytes.fromhex(next(a for a in announces if a["name"] == "lxmf_delivery")["raw"])

    document = {
        "generator": "tools/gen_vectors.py",
        "versions": {
            "rns": RNS.__version__,
            "lxmf": LXMF.__version__,
            "python": platform.python_version(),
        },
        "generated_at": int(started),
        "settings": {
            "stamps_enabled": RNS.Transport.STAMPS_ENABLED,
            "stamps_enforced": RNS.Transport.STAMPS_ENFORCED,
            "stamp_destinations": RNS.Transport.STAMP_DESTINATIONS,
            "destination_cost": RNS.Transport.DESTINATION_COST,
            "destination_value": RNS.Transport.DESTINATION_VALUE,
            "reference_default_stamp_settings": args.destination_value is None,
            "ext_payload_length": RNS.Identity.EXTPAYLOADLENGTH,
            "ext_payload_marker": RNS.Identity.EXTPAYLOADMARKER,
            "stamp_length": RNS.Identity.STAMPLENGTH,
        },
        "hdlc": hdlc_vectors(sample_packet),
        "name_hashes": name_hash_vectors(),
        "identity": identity_vector(identity),
        "announces": announces,
        "packets": packet_vectors(identity),
        "msgpack": msgpack_vectors(announces),
        "stamps": stamps,
        "lxmf_app_data": lxmf_app_data_vectors(),
        "stamp_announces": stamp_announce_vectors(),
        "identity_keys": identity_key_vector(),
        "path_requests": path_request_vectors(),
    }

    json.dump(document, JSON_OUT, indent=2, ensure_ascii=False, sort_keys=False)
    JSON_OUT.write("\n")
    JSON_OUT.flush()
    RNS.log(f"Generated vectors in {time.time() - started:.1f}s", RNS.LOG_NOTICE)


if __name__ == "__main__":
    main()
