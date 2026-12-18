#!/usr/bin/env python3
# MagHop - Copyright (c) 2026 Valerio Gioia
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

"""Summarizes the logs of `tools/netrate_proxy.py`: counts, rates, and bursts per server.

Usage:
    netrate_report.py [--from T0] [--to T1] [--scale F] log1.jsonl [log2.jsonl ...]

For each label it prints the TCP connections, the packets the client sent by kind, the
bytes, the rate per hour, and the most packets of each kind within any 60 s. With
--scale F the run compressed time by F (one real minute stands for F minutes), and the
rate is also given per virtual hour. It also lists the gaps between connection attempts,
so a reconnect backoff can be checked.
"""

import argparse
import json
from collections import Counter, defaultdict

KINDS = ["tunnel_synthesis", "announce", "path_request", "link_request", "link_data", "data", "proof", "link_proof", "keepalive", "malformed"]


def max_in_window(times, window=60.0):
    """The largest number of events within any `window` seconds."""
    times = sorted(times)
    best = 0
    start = 0
    for end in range(len(times)):
        while times[end] - times[start] > window:
            start += 1
        best = max(best, end - start + 1)
    return best


def main():
    """Reads the logs and prints one block per label."""
    parser = argparse.ArgumentParser()
    parser.add_argument("--from", dest="start", type=float)
    parser.add_argument("--to", dest="end", type=float)
    parser.add_argument("--scale", type=float, default=1.0)
    parser.add_argument("--json", action="store_true", help="print one JSON summary per label")
    parser.add_argument("logs", nargs="+")
    args = parser.parse_args()

    events = defaultdict(list)
    for path in args.logs:
        with open(path) as handle:
            for line in handle:
                try:
                    event = json.loads(line)
                except ValueError:
                    continue
                if event.get("ev") == "listening":
                    continue
                if args.start is not None and event["t"] < args.start:
                    continue
                if args.end is not None and event["t"] > args.end:
                    continue
                events[event["label"]].append(event)

    for label, items in sorted(events.items()):
        items.sort(key=lambda e: e["t"])
        start = args.start if args.start is not None else items[0]["t"]
        end = args.end if args.end is not None else items[-1]["t"]
        span = max(end - start, 1e-6)
        connects = [e["t"] for e in items if e["ev"] == "connect"]
        frames = [e for e in items if e["ev"] == "frame"]
        kinds = Counter(e["kind"] for e in frames)
        times = defaultdict(list)
        for e in frames:
            times[e["kind"]].append(e["t"])
        up = sum(e.get("up", 0) for e in items if e["ev"] == "close")
        # Bytes of connections still open at the end are the sum of their frames.
        open_bytes = sum(e["size"] for e in frames)
        closes = [e for e in items if e["ev"] == "close"]
        durations = [e["duration"] for e in closes]
        gaps = [round(b - a, 2) for a, b in zip(connects, connects[1:])]
        summary = {
            "label": label,
            "span_s": round(span, 1),
            "scale": args.scale,
            "connections": len(connects),
            "connections_per_hour": round(len(connects) / span * 3600, 1),
            "packets": {k: kinds.get(k, 0) for k in KINDS if kinds.get(k, 0)},
            "per_hour": {k: round(kinds.get(k, 0) / span * 3600, 1) for k in KINDS if kinds.get(k, 0)},
            "per_virtual_hour": {k: round(kinds.get(k, 0) / span * 3600 / args.scale, 1) for k in KINDS if kinds.get(k, 0)},
            "max_per_60s": {k: max_in_window(v) for k, v in times.items()},
            "client_bytes": max(up, open_bytes),
            "client_bytes_without_keepalives": sum(e["size"] for e in frames if e["kind"] != "keepalive"),
            "connect_gaps_s": gaps[:60],
            "short_connections": sum(1 for d in durations if d < 1),
        }
        if args.json:
            print(json.dumps(summary))
            continue
        print(f"== {label}: {summary['span_s']} s observed" + (f" (time scale x{args.scale:g})" if args.scale != 1 else ""))
        print(f"   TCP connections: {summary['connections']} ({summary['connections_per_hour']}/h),"
              f" shorter than 1 s: {summary['short_connections']}")
        for kind in KINDS:
            count = kinds.get(kind, 0)
            if not count:
                continue
            line = f"   {kind:13s} {count:6d}  {summary['per_hour'][kind]:8.1f}/h  max {summary['max_per_60s'][kind]}/60s"
            if args.scale != 1:
                line += f"  {summary['per_virtual_hour'][kind]:8.1f}/virtual h"
            print(line)
        print(f"   client bytes: {summary['client_bytes']} ({summary['client_bytes_without_keepalives']} without keepalives)")
        if gaps:
            print(f"   gaps between connections (s): {gaps[:40]}{' ...' if len(gaps) > 40 else ''}")


if __name__ == "__main__":
    main()
