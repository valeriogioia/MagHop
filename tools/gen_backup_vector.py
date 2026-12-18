#!/usr/bin/env python3
# MagHop - Copyright (c) 2026 Valerio Gioia
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

"""Generate the fixed test vectors of the identity backup file format, versions 1 and 2.

This is an independent implementation of the format described in
``Sources/MessengerCore/Backup/IdentityBackupFormat.swift``. The delivery address
comes from the Python reference implementation (``RNS.Identity.from_bytes`` and
``RNS.Destination.hash``); the encryption uses ``hashlib.pbkdf2_hmac`` and the
``cryptography`` package's AES-GCM. The output is a JSON document; the Swift tests
``IdentityBackupFormatTests`` (version 1) and ``BlockListBackupTests`` (version 2)
hold the same values.

Version 2 adds the identity's blocked destinations to the encrypted payload: a
two-byte count, then the 16-byte hashes in strictly ascending order.

Usage (inside the virtual environment that has ``rns`` and ``cryptography`` installed)::

    tools/.venv/bin/python tools/gen_backup_vector.py

Without those packages, ``--offline`` uses the address the reference derived for the
fixed key (recorded below) and AES-GCM from the system's CommonCrypto on macOS, so the
vectors can still be checked against a second implementation of the cipher.
"""

import ctypes
import ctypes.util
import hashlib
import json
import struct
import sys
import unicodedata

MAGIC = b"RNSIDBK\x00"
KDF_PBKDF2_SHA256 = 1
AEAD_AES_256_GCM = 1

PRIVATE_KEY = bytes(range(64))
# Written precomposed here; the Swift test passes "e" + U+0301 to check NFC normalization.
PASSWORD = "Reticulum backup café \U0001F511"
SALT = bytes(range(0xA0, 0xC0))
NONCE = bytes(range(0xD0, 0xDC))
ITERATIONS = 10_000
CREATED_AT = 1_800_000_000
# The lxmf.delivery address RNS derives for PRIVATE_KEY (checked by the online run).
KNOWN_ADDRESS = bytes.fromhex("fae321c442e3c9bdcd7a3e79d850e03c")
# The blocked destinations of the version 2 vector, given out of order and with a
# duplicate: the payload stores them deduplicated and sorted.
BLOCKED = [
    bytes.fromhex("ffeeddccbbaa99887766554433221100"),
    bytes.fromhex("00112233445566778899aabbccddeeff"),
    bytes.fromhex("7f000000000000000000000000000001"),
    bytes.fromhex("00112233445566778899aabbccddeeff"),
]


def delivery_address(offline):
    """The lxmf.delivery destination hash of PRIVATE_KEY."""
    if offline:
        return KNOWN_ADDRESS
    import RNS

    identity = RNS.Identity.from_bytes(PRIVATE_KEY)
    return RNS.Destination.hash(identity, "lxmf", "delivery")


def aes_gcm_seal(key, nonce, plaintext, associated, offline):
    """AES-256-GCM: the ciphertext followed by the 16-byte tag."""
    if not offline:
        from cryptography.hazmat.primitives.ciphers.aead import AESGCM

        return AESGCM(key).encrypt(nonce, plaintext, associated)
    library = ctypes.CDLL(ctypes.util.find_library("System"))
    function = library.CCCryptorGCMOneshotEncrypt
    function.restype = ctypes.c_int32
    out = ctypes.create_string_buffer(len(plaintext))
    tag = ctypes.create_string_buffer(16)
    status = function(
        ctypes.c_uint32(0),  # kCCAlgorithmAES
        key, ctypes.c_size_t(len(key)),
        nonce, ctypes.c_size_t(len(nonce)),
        associated, ctypes.c_size_t(len(associated)),
        plaintext, ctypes.c_size_t(len(plaintext)),
        out, tag, ctypes.c_size_t(16),
    )
    if status != 0:
        raise RuntimeError(f"CommonCrypto GCM failed: {status}")
    return out.raw + tag.raw


def vector(version, address, offline):
    """The inputs and expected file bytes of one format version."""
    payload = struct.pack(">B", version) + PRIVATE_KEY + address + struct.pack(">q", CREATED_AT)
    blocked = []
    if version >= 2:
        blocked = sorted({b for b in BLOCKED if len(b) == 16 and b != address})
        payload += struct.pack(">H", len(blocked)) + b"".join(blocked)
    password = unicodedata.normalize("NFC", PASSWORD).encode("utf-8")
    key = hashlib.pbkdf2_hmac("sha256", password, SALT, ITERATIONS, dklen=32)
    header = (
        MAGIC
        + struct.pack(">HBIB", version, KDF_PBKDF2_SHA256, ITERATIONS, len(SALT))
        + SALT
        + struct.pack(">B", AEAD_AES_256_GCM)
        + NONCE
        + struct.pack(">I", len(payload))
    )
    sealed = aes_gcm_seal(key, NONCE, payload, header, offline)
    return {
        "version": version,
        "private_key": PRIVATE_KEY.hex(),
        "delivery_address": address.hex(),
        "blocked_destinations": [b.hex() for b in blocked],
        "password_nfc_utf8": password.hex(),
        "salt": SALT.hex(),
        "nonce": NONCE.hex(),
        "iterations": ITERATIONS,
        "created_at": CREATED_AT,
        "derived_key": key.hex(),
        "file": (header + sealed).hex(),
    }


def main():
    """Print the vectors of versions 1 and 2 as JSON."""
    offline = "--offline" in sys.argv[1:]
    address = delivery_address(offline)
    print(json.dumps({"v1": vector(1, address, offline), "v2": vector(2, address, offline)}, indent=2))


if __name__ == "__main__":
    main()
