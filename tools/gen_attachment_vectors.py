#!/usr/bin/env python3
# MagHop - Copyright (c) 2026 Valerio Gioia
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

"""Generates the attachment field vectors in
Tests/RNSKitTests/Fixtures/attachment_vectors.json from the reference
implementations (RNS 1.6.2, LXMF 1.3.2).

Usage, from the repository root:

    tools/.venv/bin/python tools/gen_attachment_vectors.py [output.json]

Each vector is an LXMF message with text and the attachment fields that
Other LXMF clients write: FIELD_IMAGE as [format, bytes], FIELD_FILE_ATTACHMENTS as a
list of [name, bytes] pairs and FIELD_AUDIO as [mode, bytes]. The message is
packed by LXMessage.pack for DIRECT delivery and read back by
LXMessage.unpack_from_bytes before it is written. Ed25519 signatures are
deterministic, so RNSKit must produce the packed bytes exactly.

The "lenient" vectors are packed by hand, with the names and the format as
binary instead of strings and with malformed entries, as a careless peer might
send them; the reference reads them, and RNSKit must keep the valid entries.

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
from gen_lxmf_vectors import deterministic_bytes, hexlify, identity_from_label  # noqa: E402

OUTPUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Tests", "RNSKitTests", "Fixtures", "attachment_vectors.json")


def field_description(fields):
    """The attachment fields of a message in a JSON-friendly form."""
    out = {}
    if LXMF.FIELD_IMAGE in fields:
        fmt, data = fields[LXMF.FIELD_IMAGE]
        out["image"] = {"format": fmt if isinstance(fmt, str) else fmt.decode("utf-8"), "data": hexlify(data)}
    if LXMF.FIELD_FILE_ATTACHMENTS in fields:
        out["files"] = [{"name": n if isinstance(n, str) else n.decode("utf-8"), "data": hexlify(d)}
                        for n, d in fields[LXMF.FIELD_FILE_ATTACHMENTS]]
    if LXMF.FIELD_AUDIO in fields:
        mode, data = fields[LXMF.FIELD_AUDIO]
        out["audio"] = {"mode": mode, "data": hexlify(data)}
    return out


def message_vectors():
    vectors = []
    sender = identity_from_label("attachment-sender")
    recipient = identity_from_label("attachment-recipient")
    source = RNS.Destination(sender, RNS.Destination.OUT, RNS.Destination.SINGLE, "lxmf", "delivery")
    destination = RNS.Destination(recipient, RNS.Destination.OUT, RNS.Destination.SINGLE, "lxmf", "delivery")
    RNS.Identity.remember(None, source.hash, sender.get_public_key(), None)
    RNS.Identity.remember(None, destination.hash, recipient.get_public_key(), None)

    image = deterministic_bytes("image", 700)
    notes = "Follow the north shore to the wooden bridge.\n".encode("utf-8") * 3
    track = deterministic_bytes("gpx", 1300)
    voice = deterministic_bytes("voice", 420)
    cases = [
        ("image_caption", "This is the cabin by the lake.", 1796900100.25,
         {LXMF.FIELD_IMAGE: ["jpg", image]}),
        ("files_no_text", "", 1796900101.5,
         {LXMF.FIELD_FILE_ATTACHMENTS: [["Trail notes.txt", notes], ["North ridge ✓.gpx", track], ["empty.bin", b""]]}),
        ("mixed", "The cabin and the route.", 1796900102.75,
         {LXMF.FIELD_FILE_ATTACHMENTS: [["Trail notes.txt", notes]],
          LXMF.FIELD_IMAGE: ["webp", image],
          LXMF.FIELD_AUDIO: [LXMF.AM_OPUS_OGG, voice]}),
        ("codec2_audio", "One more thing…", 1796900103.0,
         {LXMF.FIELD_AUDIO: [LXMF.AM_CODEC2_1200, voice[:96]]}),
    ]
    for name, content, timestamp, fields in cases:
        message = LXMessage(destination, source, content, "", fields=fields, desired_method=LXMessage.DIRECT)
        message.timestamp = timestamp
        message.pack()
        unpacked = LXMessage.unpack_from_bytes(message.packed, original_method=LXMessage.DIRECT)
        assert unpacked.signature_validated
        assert unpacked.hash == message.hash
        assert unpacked.content_as_string() == content
        assert unpacked.fields == fields
        vectors.append({
            "name": name,
            "sender_private_key": hexlify(sender.get_private_key()),
            "source_hash": hexlify(source.hash),
            "destination_hash": hexlify(destination.hash),
            "timestamp": timestamp,
            "content": content,
            "fields": field_description(fields),
            "payload": hexlify(message.packed[96:]),
            "message_hash": hexlify(message.hash),
            "packed": hexlify(message.packed),
            "packed_length": len(message.packed),
        })
    return vectors


def lenient_vectors():
    """Field maps packed by hand, with binary names and malformed entries."""
    image = deterministic_bytes("lenient-image", 40)
    cases = [
        ("binary_names", {
            LXMF.FIELD_IMAGE: [b"image/PNG", image],
            LXMF.FIELD_FILE_ATTACHMENTS: [[b"notes.txt", b"hello"], ["../../etc/passwd", b"x"]],
            LXMF.FIELD_AUDIO: [LXMF.AM_OPUS_OGG, b"\x01\x02"],
        }, {
            "image": {"format": "png", "data": hexlify(image)},
            "files": [{"name": "notes.txt", "data": hexlify(b"hello")}, {"name": "_.._etc_passwd", "data": hexlify(b"x")}],
            "audio": {"mode": LXMF.AM_OPUS_OGG, "data": "0102"},
        }, 0),
        ("malformed_entries", {
            LXMF.FIELD_IMAGE: ["jpg"],
            LXMF.FIELD_FILE_ATTACHMENTS: [["ok.txt", b"ok"], ["no bytes"], 7, [None, b"x"]],
            LXMF.FIELD_AUDIO: ["opus", b"\x00"],
            LXMF.FIELD_TELEMETRY: b"\x00",
        }, {
            "files": [{"name": "ok.txt", "data": hexlify(b"ok")}],
        }, 5),
        ("files_not_a_list", {
            LXMF.FIELD_FILE_ATTACHMENTS: {"name": b"x"},
        }, {}, 1),
    ]
    vectors = []
    for name, fields, expected, dropped in cases:
        vectors.append({
            "name": name,
            "fields_msgpack": hexlify(msgpack.packb(fields)),
            "expected": expected,
            "dropped_entries": dropped,
        })
    return vectors


def main():
    output = sys.argv[1] if len(sys.argv) > 1 else OUTPUT
    work = tempfile.mkdtemp(prefix="rnskit-attachment-vectors-")
    try:
        with open(os.path.join(work, "config"), "w") as config:
            config.write("[reticulum]\n  enable_transport = No\n  share_instance = No\n\n[logging]\n  loglevel = 2\n\n[interfaces]\n")
        RNS.Reticulum(configdir=work, loglevel=RNS.LOG_ERROR)
        vectors = {
            "generator": "tools/gen_attachment_vectors.py",
            "versions": {"rns": RNS.__version__, "lxmf": LXMF.__version__, "python": sys.version.split()[0]},
            "constants": {
                "field_file_attachments": LXMF.FIELD_FILE_ATTACHMENTS,
                "field_image": LXMF.FIELD_IMAGE,
                "field_audio": LXMF.FIELD_AUDIO,
                "audio_modes": {k: v for k, v in vars(LXMF).items() if k.startswith("AM_")},
            },
            "messages": message_vectors(),
            "lenient": lenient_vectors(),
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
