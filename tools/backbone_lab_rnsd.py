#!/usr/bin/env python3
# MagHop - Copyright (c) 2026 Valerio Gioia
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

"""Runs the reference `rnsd` (RNS 1.6.2) on macOS with a BackboneInterface, for the local lab.

BackboneInterface uses `select.epoll`, which exists only on Linux. This launcher puts a small
stand-in built on `select.poll` in its place before RNS loads, and changes nothing else: the
backbone's own code, including its fast-flapping IP block (sessions shorter than
`fast_flapping_threshold`, 20 s by default; more than `fast_flapping_grace`, 5, block the IP
for `fast_flapping_block_time`, 12 h), runs unmodified.

Usage (inside the virtual environment that has `rns` installed):

    tools/.venv/bin/python tools/backbone_lab_rnsd.py --config <dir> [rnsd options]

For the lab only: the configuration should listen on 127.0.0.1.
"""

import select
import sys

if not hasattr(select, "epoll"):
    class PollEpoll:
        """The subset of `select.epoll` that BackboneInterface uses, on `select.poll`."""

        def __init__(self, *args, **kwargs):
            self._poll = select.poll()

        def register(self, fd, eventmask=select.POLLIN):
            """Watches `fd` for `eventmask`."""
            self._poll.register(fd, eventmask)

        def modify(self, fd, eventmask):
            """Changes the events watched on `fd`."""
            self._poll.modify(fd, eventmask)

        def unregister(self, fd):
            """Stops watching `fd`."""
            self._poll.unregister(fd)

        def poll(self, timeout=-1, maxevents=-1):
            """Waits up to `timeout` seconds and returns (fd, events) pairs."""
            milliseconds = None if timeout is None or timeout < 0 else int(timeout * 1000)
            return self._poll.poll(milliseconds)

        def close(self):
            """Nothing to release."""

    select.epoll = PollEpoll
    select.EPOLLIN = select.POLLIN
    select.EPOLLOUT = select.POLLOUT
    select.EPOLLHUP = select.POLLHUP

import socket  # noqa: E402

import RNS.vendor.platformutils as platformutils  # noqa: E402
from RNS.Interfaces import BackboneInterface as backbone  # noqa: E402
from RNS.Utilities import rnsd  # noqa: E402  (after the stand-in)


def linux_for(function):
    """Runs `function` with the platform check answering Linux, only for its own duration."""
    def wrapper(*args, **kwargs):
        original = platformutils.is_linux
        platformutils.is_linux = lambda: True
        try:
            return function(*args, **kwargs)
        finally:
            platformutils.is_linux = original
    return wrapper


# The constructor refuses other systems; nothing else in the backbone needs Linux except
# socket options that macOS lacks, which are skipped (they tune dead-peer detection only).
backbone.BackboneInterface.__init__ = linux_for(backbone.BackboneInterface.__init__)


def set_timeouts_available(self):
    """`set_timeouts_linux` with the options macOS has."""
    self.socket.setsockopt(socket.SOL_SOCKET, socket.SO_KEEPALIVE, 1)
    for name, value in (("TCP_KEEPINTVL", backbone.BackboneClientInterface.TCP_PROBE_INTERVAL),
                        ("TCP_KEEPCNT", backbone.BackboneClientInterface.TCP_PROBES)):
        if hasattr(socket, name):
            self.socket.setsockopt(socket.IPPROTO_TCP, getattr(socket, name), int(value))


backbone.BackboneClientInterface.set_timeouts_linux = set_timeouts_available

if __name__ == "__main__":
    sys.argv[0] = "rnsd"
    rnsd.main()
