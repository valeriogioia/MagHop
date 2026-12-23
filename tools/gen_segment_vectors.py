#!/usr/bin/env python3
# MagHop - Copyright (c) 2026 Valerio Gioia
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

"""Generates the vectors in Tests/RNSKitTests/Fixtures/segment_vectors.json
from the reference implementation (RNS 1.6.2): resources larger than
`Resource.MAX_EFFICIENT_SIZE`, which RNS.Resource splits into segments.

Usage, from the repository root:

    tools/.venv/bin/python tools/gen_segment_vectors.py [output.json]

It reuses the link of tools/gen_resource_vectors.py (same keys, same derived
key) and covers, for every segment of each case:

- the advertisement the reference sender packs (split flag, "d" the size of
  the whole resource, "i" the segment index, "l" the number of segments, "o"
  the hash of the first segment), and the packet that carries it;
- the resource hash, random hash, transfer size, part count, the SHA-256 of
  the parts and the first and last part, the expected proof and the proof packet;
- for the first segment, the part request the reference receiver sends;
- for the compressed case, every part, so the tests can feed the
  reference's own bzip2 streams to the receiver.

One case runs on the same link with an MTU of 16384 bytes, as two nodes agree on over TCP.

The segments after the first are prepared the way the reference prepares
them once the previous segment is proved (`Resource.__prepare_next_segment`).
The randomness the reference draws (random prefix, random hash, token IV) is
replaced by deterministic bytes, so the vectors are reproducible.

Nothing is sent anywhere: a Reticulum instance is started with no interfaces
in a temporary directory, and every packet the reference tries to send is captured.
"""

import json
import os
import shutil
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import RNS  # noqa: E402
import RNS.vendor.umsgpack as umsgpack  # noqa: E402
from gen_resource_vectors import (  # noqa: E402
    Capture, build_link, deterministic_bytes, fixed_iv, fixed_random_hashes, hexlify, parse, sha256, text_data,
)

OUTPUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Tests", "RNSKitTests", "Fixtures", "segment_vectors.json")


def segment_case(capture, initiator, responder, name, data, metadata, compress, store_parts, mtu=500):
    """Every segment of one resource sent by the destination, and the first request of the reference receiver."""
    for end in (initiator, responder):
        end.mtu = mtu
        end.update_mdu()
    segments = []
    resource = None
    index = 1
    while True:
        prefix = deterministic_bytes(f"{name}-{index}-prefix", 4)
        random_hash = deterministic_bytes(f"{name}-{index}-random-hash", 4)
        iv = deterministic_bytes(f"{name}-{index}-iv", 16)
        capture.take()
        with fixed_iv(iv), fixed_random_hashes([prefix, random_hash]):
            if resource is None:
                resource = RNS.Resource(data, responder, metadata=metadata, advertise=False, auto_compress=compress)
            else:
                resource._Resource__prepare_next_segment()
                resource = resource.next_segment
        assert resource.segment_index == index and resource.split

        advertisement = RNS.ResourceAdvertisement(resource).pack()
        with fixed_iv(deterministic_bytes(f"{name}-{index}-adv-iv", 16)):
            adv_packet = RNS.Packet(responder, advertisement, context=RNS.Packet.RESOURCE_ADV)
            adv_packet.pack()
        parts = b"".join(part.raw for part in resource.parts)
        proof = RNS.Packet(initiator, resource.hash + resource.expected_proof, packet_type=RNS.Packet.PROOF, context=RNS.Packet.RESOURCE_PRF)
        proof.pack()
        unpacked = umsgpack.unpackb(advertisement)

        segment = {
            "index": index,
            "prefix": hexlify(prefix),
            "random_hash": hexlify(random_hash),
            "iv": hexlify(iv),
            "hash": hexlify(resource.hash),
            "original_hash": hexlify(resource.original_hash),
            "expected_proof": hexlify(resource.expected_proof),
            "compressed": resource.compressed,
            "transfer_size": resource.size,
            "part_count": len(resource.parts),
            "flags": unpacked["f"],
            "advertisement_plaintext": hexlify(advertisement),
            "advertisement": hexlify(adv_packet.raw),
            "parts_sha256": sha256(parts),
            # Parts of 16 kB would only swell the file: their hash is enough.
            "first_part": hexlify(resource.parts[0].raw) if mtu == 500 else None,
            "last_part": hexlify(resource.parts[-1].raw) if mtu == 500 else None,
            "parts": [hexlify(part.raw) for part in resource.parts] if store_parts else None,
            "proof": hexlify(proof.raw),
            "request_plaintext": None,
        }

        if index == 1:
            # The reference receiver accepts the first advertisement and asks for the first window.
            received = parse(adv_packet.raw, initiator)
            received.plaintext = initiator.decrypt(received.data)
            with fixed_iv(deterministic_bytes(f"{name}-req-iv", 16)):
                incoming = RNS.Resource.accept(received)
            requests = [p for p in capture.take() if p.context == RNS.Packet.RESOURCE_REQ]
            assert incoming is not None and incoming.split and len(requests) == 1
            segment["request_plaintext"] = hexlify(initiator.decrypt(parse(requests[0].raw).data))
            incoming.cancel()
            capture.take()

        segments.append(segment)
        if index == resource.total_segments:
            break
        index += 1

    return {
        "name": name,
        "mtu": mtu,
        "mdu": responder.mdu,
        "data_kind": "text" if compress else "random",
        "data_label": name.replace("_", "-"),
        "data_length": len(data),
        "data_sha256": sha256(data),
        "metadata": hexlify(umsgpack.packb(metadata)) if metadata is not None else None,
        "total_size": resource.total_size,
        "segment_count": resource.total_segments,
        "segments": segments,
    }


def main():
    output = sys.argv[1] if len(sys.argv) > 1 else OUTPUT
    work = tempfile.mkdtemp(prefix="rnskit-segment-vectors-")
    try:
        with open(os.path.join(work, "config"), "w") as config:
            config.write("[reticulum]\n  enable_transport = No\n  share_instance = No\n\n[logging]\n  loglevel = 2\n\n[interfaces]\n")
        RNS.Reticulum(configdir=work, loglevel=RNS.LOG_CRITICAL)
        capture = Capture()
        RNS.Transport.outbound = capture
        initiator, responder, _, _, link = build_link(capture)
        # Preparing megabytes of segments takes seconds: keep the link watchdogs from closing the links meanwhile.
        for end in (initiator, responder):
            end.keepalive = end.stale_time = 1e9
        cases = [
            # Three segments of random data with metadata: the first segment carries the metadata.
            segment_case(capture, initiator, responder, "random_metadata",
                         deterministic_bytes("random-metadata", 2_500_000), {"name": "big.bin", "size": 2_500_000}, False, False),
            # Two segments of text, each compressed on its own with bzip2.
            segment_case(capture, initiator, responder, "text_compressed",
                         text_data(20_000), None, True, True),
            # Two segments of random data in parts of 16348 bytes.
            segment_case(capture, initiator, responder, "random_large_mtu",
                         deterministic_bytes("random-large-mtu", 1_300_000), None, False, False, mtu=16384),
        ]
        vectors = {
            "generator": "tools/gen_segment_vectors.py",
            "versions": {"rns": RNS.__version__, "python": sys.version.split()[0]},
            "max_efficient_size": RNS.Resource.MAX_EFFICIENT_SIZE,
            "link_id": link["link_id"],
            "derived_key": link["derived_key"],
            "mtu": link["mtu"],
            "mdu": link["mdu"],
            "cases": cases,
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
