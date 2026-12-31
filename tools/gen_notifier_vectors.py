#!/usr/bin/env python3
# MagHop - Copyright (c) 2026 Valerio Gioia
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

"""Generates the vectors of the requests for instant notifications in
Tests/RNSKitTests/Fixtures/notifier_vectors.json with the reference
implementation (RNS 1.6.2): the MessagePack of every request and answer as
`RNS.vendor.umsgpack` writes it, the hash of every request path as
`RNS.Link.request` calculates it, and the address of a service with a known key.

Usage, from the repository root:

    tools/.venv/bin/python tools/gen_notifier_vectors.py [output.json]

Nothing is sent anywhere and no Reticulum instance is started.
"""

import json
import os
import sys

import RNS
import RNS.vendor.umsgpack as msgpack

OUTPUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Tests", "RNSKitTests", "Fixtures", "notifier_vectors.json")

ADDRESS = b"\x11" * 16
CODE = b"\x33" * 32
PRODUCTION, SANDBOX = 0, 1


def request(name, path, data):
    """One request: its path, the hash of the path, and its data."""
    return {"name": name, "path": path, "path_hash": RNS.Identity.truncated_hash(path.encode("utf-8")).hex(), "data": msgpack.packb(data).hex()}


def main():
    """Writes the vectors."""
    service = RNS.Identity.from_bytes(bytes(range(1, 65)))
    vectors = {
        "rns_version": RNS.__version__,
        "service": {
            "public_key": service.get_public_key().hex(),
            "name_hash": RNS.Identity.full_hash(b"maghop.notifier")[:RNS.Identity.NAME_HASH_LENGTH // 8].hex(),
            "destination_hash": RNS.Destination.hash_from_name_and_identity("maghop.notifier", service).hex(),
        },
        "requests": [
            request("link", "/v1/link", [ADDRESS, b"\x22" * 32, CODE, SANDBOX]),
            request("link with the longest token", "/v1/link", [ADDRESS, b"\x22" * 200, CODE, PRODUCTION]),
            request("remove", "/v1/remove", [ADDRESS, CODE]),
            request("silent", "/v1/silent", [[b"\x44" * 32]]),
            request("silent for ten messages", "/v1/silent", [[bytes([number]) * 32 for number in range(10)]]),
        ],
        "answers": [
            {"name": "done", "data": msgpack.packb([0, 0]).hex()},
            {"name": "malformed", "data": msgpack.packb([1, 0]).hex()},
            {"name": "not identified", "data": msgpack.packb([2, 0]).hex()},
            {"name": "too many", "data": msgpack.packb([3, 300]).hex()},
            {"name": "unavailable", "data": msgpack.packb([4, 0]).hex()},
            {"name": "done, with a later element", "data": msgpack.packb([0, 0, "later"]).hex()},
        ],
    }
    with open(sys.argv[1] if len(sys.argv) > 1 else OUTPUT, "w") as file:
        json.dump(vectors, file, indent=2)
        file.write("\n")


if __name__ == "__main__":
    main()
