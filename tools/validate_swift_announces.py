#!/usr/bin/env python3
# MagHop - Copyright (c) 2026 Valerio Gioia
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

"""Let the Python reference implementation judge announces built by RNSKit.

This is the Swift-to-Python half of the cross-validation of announce stamps.
The Swift test suite writes a JSON file with announces and path requests that it
built, stamped, and signed, together with the verdict it expects from a node
(optional fields that have no value are left out of the file).
This script feeds every raw packet to the real ``RNS`` code and compares.

Usage, from the repository root::

    RNSKIT_STAMP_EXPORT=/tmp/swift-announces.json swift test -Xswiftc -O --filter StampToolTests
    tools/.venv/bin/python tools/validate_swift_announces.py /tmp/swift-announces.json

For every announce the script checks:

* ``RNS.Identity.validate_announce`` with the reference defaults (stamps enforced,
  required cost 23.5), with ``signal_stamp``, and with a required cost of 25;
* the stamp value, the link request cost, the app data, the LXMF display name and
  stamp cost, and the emission time that the reference reads from the announce;
* that the private key loads into ``RNS.Identity`` and gives the same public key,
  identity hash, and destination hash;
* that a transport instance fed the packet through ``RNS.Transport.inbound`` learns
  a path and calls announce handlers for accepted announces only.

Path requests are checked with ``RNS.Transport.parse_path_request`` and
``RNS.Transport.validate_pr_stamp``. Signatures made by RNSKit are verified with
``RNS.Identity.validate``.

The script starts a standalone Reticulum instance in a temporary directory with
no real interfaces and ``share_instance = No``: it opens no sockets, sends
nothing, and never touches ``~/.reticulum``. The exit status is 0 when the
reference agrees with RNSKit on everything, 1 otherwise.
"""

import json
import os
import shutil
import sys
import tempfile
import threading
import time

WORK_DIR = tempfile.mkdtemp(prefix="rnskit-validate-")
os.environ["HOME"] = WORK_DIR

import RNS  # noqa: E402
import LXMF  # noqa: E402
from RNS.Interfaces.Interface import Interface  # noqa: E402

FAILURES = []
CHECKS = 0


def check(condition, label):
    """Count one comparison and record it when the reference disagrees."""
    global CHECKS
    CHECKS += 1
    if not condition:
        FAILURES.append(label)
        print(f"  MISMATCH: {label}")
    return bool(condition)


def write_config():
    """Write a Reticulum configuration with the reference defaults and no interfaces."""
    config_dir = os.path.join(WORK_DIR, "reticulum")
    os.makedirs(config_dir)
    lines = [
        "[reticulum]",
        "  enable_transport = Yes",
        "  share_instance = No",
        "  panic_on_interface_error = No",
        "",
        "[logging]",
        "  loglevel = 3",
        "",
        "[interfaces]",
        "",
    ]
    with open(os.path.join(config_dir, "config"), "w", encoding="utf-8") as config_file:
        config_file.write("\n".join(lines))
    return config_dir


class SinkInterface(Interface):
    """An interface that receives what the script feeds it and transmits nothing."""

    def __init__(self):
        """Create an online interface that only records what Transport would send."""
        super().__init__()
        self.name = "RNSKit cross-validation"
        self.IN = True
        self.OUT = False
        self.online = True
        self.bitrate = 1_000_000
        self.HW_MTU = 1064
        self.sent = []

    def process_outgoing(self, data):
        """Record a transmission instead of performing it."""
        self.sent.append(bytes(data))

    def __str__(self):
        """Name the interface in log lines."""
        return "SinkInterface[" + self.name + "]"


class AnnounceCollector:
    """Announce handler that records the packet hash of every announce Transport delivers."""

    def __init__(self):
        """Receive announces of every aspect, path responses included."""
        self.aspect_filter = None
        self.receive_path_responses = True
        self.received = {}
        self.lock = threading.Lock()

    def received_announce(self, destination_hash, announced_identity, app_data, announce_packet_hash):
        """Record one delivered announce."""
        with self.lock:
            self.received[announce_packet_hash] = (destination_hash, announced_identity, app_data)


def unpack(raw):
    """Parse raw bytes with ``RNS.Packet.unpack``."""
    packet = RNS.Packet(None, raw)
    if not packet.unpack():
        raise ValueError("the reference could not unpack a packet")
    return packet


def validate(raw, signal_stamp=False, required_value=None):
    """Run ``validate_announce`` from scratch and return its verdict and its validation record."""
    RNS.Identity.announce_valid_cache.clear()
    RNS.Identity.announce_invalid_cache.clear()
    packet = unpack(raw)
    verdict = RNS.Identity.validate_announce(packet, signal_stamp=signal_stamp, required_value=required_value)
    return verdict, RNS.Identity.announce_valid_cache.get(packet.packet_hash)


def run_transport_pipeline(announces):
    """Feed every announce to ``RNS.Transport.inbound`` and report which ones Transport delivered."""
    interface = SinkInterface()
    # The reference's own way to attach an interface: it sets the mode, the IFAC
    # size, and registers the interface with Transport.
    RNS.Reticulum.get_instance()._add_interface(interface)
    # No ingress limiting, so that Transport holds no announce back.
    interface.ingress_control = False
    collector = AnnounceCollector()
    RNS.Transport.register_announce_handler(collector)

    hashes = {}
    # Rejected announces go first, so that a path learned from a good announce
    # of the same destination cannot be mistaken for theirs.
    ordered = sorted(announces, key=lambda entry: entry["accepted_by_default"])
    for entry in ordered:
        raw = bytes.fromhex(entry["raw"])
        hashes[entry["name"]] = unpack(raw).packet_hash
        had_path = RNS.Transport.has_path(bytes.fromhex(entry["destination_hash"]))
        RNS.Transport.inbound(raw, interface)
        deadline = time.time() + 3
        while time.time() < deadline:
            with collector.lock:
                if hashes[entry["name"]] in collector.received:
                    break
            if not entry["primary"] and time.time() > deadline - 2.5:
                break
            time.sleep(0.02)
        entry["_had_path_before"] = had_path
        entry["_has_path_after"] = RNS.Transport.has_path(bytes.fromhex(entry["destination_hash"]))
    time.sleep(0.5)
    with collector.lock:
        delivered = dict(collector.received)
    for entry in announces:
        entry["_delivered"] = hashes[entry["name"]] in delivered
    return interface


def validate_announces(announces):
    """Compare the reference's reading of every announce with what RNSKit expects."""
    accepted = 0
    rejected = 0
    for entry in announces:
        name = entry["name"]
        raw = bytes.fromhex(entry["raw"])
        packet = unpack(raw)
        destination_hash = bytes.fromhex(entry["destination_hash"])
        print(f"announce {name}: {len(raw)} bytes, destination {entry['destination_hash']}")

        # Key import and hashes.
        identity = RNS.Identity.from_bytes(bytes.fromhex(entry["private_key"]))
        check(identity is not None, f"{name}: the private key loads")
        check(identity.get_public_key().hex() == entry["public_key"], f"{name}: public key")
        check(identity.hash.hex() == entry["identity_hash"], f"{name}: identity hash")
        app_name, *aspects = entry["full_name"].split(".")
        check(RNS.Destination.hash(identity, app_name, *aspects) == destination_hash, f"{name}: destination hash")
        check(packet.destination_hash == destination_hash, f"{name}: destination hash in the packet")
        check(packet.packet_type == RNS.Packet.ANNOUNCE, f"{name}: packet type")
        if entry["signature_valid"]:
            check(RNS.Transport.announce_emitted(packet) == entry["emitted"], f"{name}: emission time")

        # Verdicts.
        default_verdict, result = validate(raw)
        signal, _ = validate(raw, signal_stamp=True)
        verdict_25, _ = validate(raw, required_value=25.0)
        previous = RNS.Transport.STAMPS_ENFORCED
        RNS.Transport.STAMPS_ENFORCED = False
        try:
            relaxed_verdict, relaxed = validate(raw)
        finally:
            RNS.Transport.STAMPS_ENFORCED = previous
        RNS.Identity.announce_valid_cache.clear()
        RNS.Identity.announce_invalid_cache.clear()

        signal_name = "valid" if signal is True else ("invalid" if signal is False else signal)
        check((default_verdict is True) == entry["accepted_by_default"],
              f"{name}: accepted with reference defaults: reference {default_verdict!r}, RNSKit {entry['accepted_by_default']}")
        check((verdict_25 is True) == entry["accepted_at_higher_cost"],
              f"{name}: accepted at cost 25: reference {verdict_25!r}, RNSKit {entry['accepted_at_higher_cost']}")
        check(signal_name == entry["signal"], f"{name}: signal: reference {signal_name}, RNSKit {entry['signal']}")
        check((relaxed_verdict is True) == entry["signature_valid"], f"{name}: signature verdict")

        if relaxed is not None:
            reference_value = relaxed["stamp_value"]
            expected_value = entry.get("stamp_value")
            check((reference_value is None and expected_value is None)
                  or (reference_value is not None and expected_value is not None
                      and float(reference_value) == expected_value),
                  f"{name}: stamp value: reference {reference_value}, RNSKit {expected_value}")

        if default_verdict is True:
            accepted += 1
            check(result["stamp"].hex() == entry.get("stamp"), f"{name}: stamp bytes")
            check(result["lr_cost"] == entry.get("link_cost"),
                  f"{name}: link request cost: reference {result['lr_cost']}, RNSKit {entry.get('link_cost')}")
            app_data = result["app_data"]
            if entry["full_name"] == "lxmf.delivery":
                display_name = LXMF.display_name_from_app_data(app_data)
                check(display_name == entry.get("display_name"),
                      f"{name}: display name: reference {display_name!r}, RNSKit {entry.get('display_name')!r}")
                stamp_cost = LXMF.stamp_cost_from_app_data(app_data)
                check(stamp_cost == entry.get("lxmf_stamp_cost"),
                      f"{name}: LXMF stamp cost: reference {stamp_cost!r}, RNSKit {entry.get('lxmf_stamp_cost')!r}")
            else:
                check(app_data.decode("utf-8") == entry.get("display_name"), f"{name}: app data")
            if entry.get("target_value") is not None:
                check(result["stamp_value"] >= entry.get("target_value"), f"{name}: stamp value reaches its target")
            print(f"  accepted: stamp value {result['stamp_value']}, link cost {result['lr_cost']}, "
                  f"accepted at 25: {verdict_25 is True}")
        else:
            rejected += 1
            print(f"  rejected: signal {signal_name}, stamp value {entry.get('stamp_value')}")

        # What a transport instance did with the packet.
        if entry["accepted_by_default"]:
            check(entry["_has_path_after"], f"{name}: Transport knows a path after the announce")
            if entry["primary"]:
                check(entry["_delivered"], f"{name}: Transport delivered the announce to announce handlers")
        else:
            check(not entry["_delivered"], f"{name}: Transport did not deliver the rejected announce")
            check(entry["_has_path_after"] == entry["_had_path_before"],
                  f"{name}: the rejected announce did not create a path")
    return accepted, rejected


def validate_path_requests(path_requests):
    """Compare the reference's reading of every path request with what RNSKit expects."""
    accepted = 0
    request_destination = RNS.Destination(None, RNS.Destination.OUT, RNS.Destination.PLAIN,
                                          RNS.Transport.APP_NAME, "path", "request")
    for entry in path_requests:
        name = entry["name"]
        raw = bytes.fromhex(entry["raw"])
        packet = unpack(raw)
        check(packet.destination_hash == request_destination.hash, f"{name}: addressed to rnstransport.path.request")
        check(packet.packet_type == RNS.Packet.DATA, f"{name}: packet type")
        check(packet.destination_type == RNS.Destination.PLAIN, f"{name}: destination type")
        check(packet.header_type == RNS.Packet.HEADER_1, f"{name}: header type")
        check(len(packet.data) == RNS.Transport.PR_STAMPED_LENGTH, f"{name}: payload length")
        destination_hash, transport_id, tag, ext_payload = RNS.Transport.parse_path_request(packet.data)
        check(destination_hash.hex() == entry["destination_hash"], f"{name}: destination hash")
        check(transport_id.hex() == entry["transport_id"], f"{name}: transport id")
        check(tag.hex() == entry["tag"], f"{name}: tag")
        check(ext_payload[0] == RNS.Identity.EXTPAYLOADMARKER and ext_payload[1] == 0, f"{name}: extension header")
        stamp = ext_payload[RNS.Transport.PR_EXT_HEADERLENGTH:]
        check(stamp.hex() == entry.get("stamp"), f"{name}: stamp bytes")
        workblock = RNS.Stamps.stamp_workblock(RNS.Transport.pr_stamp_material(destination_hash, tag), expand_rounds=0)
        value = float(RNS.Stamps.stamp_value(workblock, stamp))
        verdict = RNS.Transport.validate_pr_stamp(stamp, destination_hash, tag)
        check(value == entry.get("stamp_value"), f"{name}: stamp value: reference {value}, RNSKit {entry.get('stamp_value')}")
        check(verdict == entry["accepted_by_default"],
              f"{name}: accepted with reference defaults: reference {verdict}, RNSKit {entry['accepted_by_default']}")
        accepted += 1 if verdict else 0
        print(f"path request {name}: stamp value {value}, accepted {verdict}")
    return accepted


def validate_signatures(signatures):
    """Verify signatures made by RNSKit with identities loaded from its private keys."""
    for index, entry in enumerate(signatures):
        identity = RNS.Identity.from_bytes(bytes.fromhex(entry["private_key"]))
        message = bytes.fromhex(entry["message"])
        check(identity.get_public_key().hex() == entry["public_key"], f"signature {index}: public key")
        check(identity.validate(bytes.fromhex(entry["signature"]), message), f"signature {index}: verifies")
        check(not identity.validate(bytes.fromhex(entry["signature"]), message + b"!"), f"signature {index}: is bound")


def main():
    """Read the export of the Swift test suite and compare it with the reference."""
    if len(sys.argv) != 2:
        print(__doc__)
        return 2
    with open(sys.argv[1], "r", encoding="utf-8") as export_file:
        export = json.load(export_file)

    RNS.Reticulum(configdir=write_config(), loglevel=RNS.LOG_NOTICE)
    print(f"reference: RNS {RNS.__version__}, LXMF {LXMF.__version__}; stamps enforced: "
          f"{RNS.Transport.STAMPS_ENFORCED}, destination cost {RNS.Transport.DESTINATION_COST}, "
          f"path request cost {RNS.Transport.PR_COST}")
    if not (RNS.Transport.STAMPS_ENABLED and RNS.Transport.STAMPS_ENFORCED and RNS.Transport.DESTINATION_COST == 23.5):
        print("this script expects the reference defaults")
        return 2

    announces = export["announces"]
    interface = run_transport_pipeline(announces)
    accepted, rejected = validate_announces(announces)
    accepted_requests = validate_path_requests(export["path_requests"])
    validate_signatures(export["signatures"])
    print(f"frames that Transport queued for retransmission on the sink interface: {len(interface.sent)}")

    print()
    print(f"announces: {len(announces)} judged, {accepted} accepted and {rejected} rejected by the reference")
    print(f"path requests: {len(export['path_requests'])} judged, {accepted_requests} accepted by the reference")
    print(f"signatures: {len(export['signatures'])} verified")
    print(f"checks: {CHECKS}, mismatches: {len(FAILURES)}")
    for failure in FAILURES:
        print(f"  MISMATCH: {failure}")
    return 1 if FAILURES else 0


if __name__ == "__main__":
    status = main()
    sys.stdout.flush()
    shutil.rmtree(WORK_DIR, ignore_errors=True)
    # Skip the exit handlers of Reticulum: nothing here is worth persisting.
    os._exit(status)
