#!/usr/bin/env python3
# MagHop - Copyright (c) 2026 Valerio Gioia
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

"""Generate vectors of the host side of the RNode protocol from the Python reference.

The script lets the real ``RNodeInterface`` of the ``rns`` package write its commands and
packets into a recording object instead of a serial port. No device, socket or Reticulum
instance is opened. It also records the bitrate the reference calculates for some settings.

Usage (inside the virtual environment that has ``rns`` installed)::

    tools/.venv/bin/python tools/gen_rnode_vectors.py > Tests/RNSKitTests/Fixtures/rnode_vectors.json
"""

import hashlib
import json
import sys

# RNS logs to stdout: keep that for the JSON document.
JSON_OUT = sys.stdout
sys.stdout = sys.stderr

import RNS  # noqa: E402
from RNS.Interfaces.RNodeInterface import KISS, RNodeInterface  # noqa: E402


class Recorder:
    """Stands in for the serial port and keeps what is written."""

    def __init__(self):
        """Create an empty recorder."""
        self.data = b""

    def write(self, data):
        """Keep the bytes and report them as written."""
        self.data += data
        return len(data)


def interface(**settings):
    """Return a reference interface with the given attributes and no device behind it."""
    radio = object.__new__(RNodeInterface)
    radio.serial = Recorder()
    radio.name = "vectors"
    for name, value in settings.items():
        setattr(radio, name, value)
    return radio


def settings_vector(frequency, bandwidth, txpower, sf, cr, st_alock, lt_alock):
    """Return the commands the reference writes for some settings, and its bitrate."""
    radio = interface(
        frequency=frequency, bandwidth=bandwidth, txpower=txpower, sf=sf, cr=cr,
        st_alock=st_alock, lt_alock=lt_alock, r_sf=sf, r_cr=cr, r_bandwidth=bandwidth,
    )
    radio.setFrequency()
    radio.setBandwidth()
    radio.setTXPower()
    radio.setSpreadingFactor()
    radio.setCodingRate()
    radio.setSTALock()
    radio.setLTALock()
    radio.updateBitrate()
    return {
        "frequency": frequency, "bandwidth": bandwidth, "tx_power": txpower,
        "spreading_factor": sf, "coding_rate": cr,
        "short_airtime_limit": round(st_alock * 100), "long_airtime_limit": round(lt_alock * 100),
        "commands": radio.serial.data.hex(), "bitrate": radio.bitrate,
    }


def packet_vector(name, payload):
    """Return the frame the reference writes for one packet."""
    radio = interface(
        online=True, interface_ready=True, flow_control=False, id_callsign=None, first_tx=None, txb=0,
    )
    radio.process_outgoing(payload)
    return {"name": name, "payload": payload.hex(), "framed": radio.serial.data.hex()}


def random_bytes(length):
    """Return the same pseudo-random bytes at each run."""
    return hashlib.shake_256(b"rnode").digest(length)


def main():
    """Print the document."""
    leaving = interface()
    leaving.setRadioState(KISS.RADIO_STATE_OFF)
    leaving.leave()
    document = {
        "versions": {"rns": RNS.__version__},
        "settings": [
            settings_vector(867200000, 125000, 7, 8, 5, 33.0, 1.5),
            settings_vector(869525000, 125000, 27, 9, 5, 0.0, 10.0),
            settings_vector(868000000, 250000, 14, 11, 8, 0.0, 1.0),
            # Values whose bytes need escaping: 0xC0 and 0xDB.
            settings_vector(0x33C0DBC0, 0x0003DBC0, 14, 7, 6, 1.92, 2.19),
        ],
        "packets": [
            packet_vector("one byte", b"\x00"),
            packet_vector("reserved bytes", bytes([0xC0, 0xDB, 0xDC, 0xDD, 0xC0, 0xC0, 0xDB, 0xDB])),
            packet_vector("every byte", bytes(range(256))),
            packet_vector("Reticulum MTU", random_bytes(500)),
            packet_vector("longest", random_bytes(508)),
        ],
        "leaving": leaving.serial.data.hex(),
    }
    json.dump(document, JSON_OUT, indent=2)
    JSON_OUT.write("\n")


if __name__ == "__main__":
    main()
