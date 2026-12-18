#!/usr/bin/env bash
# MagHop - Copyright (c) 2026 Valerio Gioia
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

# Simulates rapid process kills of the engine against a local Python rnsd 1.6.2 with a
# BackboneInterface (fast-flapping block at its defaults: more than 5 sessions under 20 s block
# the IP for 12 h), and reports whether the backbone blocked 127.0.0.1.
#
# Usage:
#   PY=<python of a venv with rns 1.6.2> tools/hubguard_bench.sh <messengerctl> <dir> <base-port> \
#       [kills] [kill-after-seconds] [messengerctl options...]
#
# Each run starts a fresh backbone (tools/backbone_lab.sh, node a on <base-port>), a fresh
# identity and hub guard file, then <kills> times (default 10): spawns messengerctl against the
# backbone, kills it with SIGKILL after <kill-after-seconds> (default 3), waits 1 s. It prints
# the flaps the backbone counted, whether it blocked the IP, and the engine's own lines about
# short sessions, pauses and public hubs. Only for 127.0.0.1.
#
# With PREBLOCK=1, six 1-second TCP sessions from another client (like another app or computer
# on the same network) get the IP blocked before the runs, to see how the engine meets a block.
set -euo pipefail

ctl="${1:?messengerctl binary}"
dir="${2:?work directory}"
base="${3:?base port}"
kills="${4:-10}"
after="${5:-3}"
shift $(( $# < 5 ? $# : 5 ))
here="$(cd "$(dirname "$0")" && pwd)"
: "${PY:?Set PY to the python of a venv with rns 1.6.2}"

rm -rf "$dir"
mkdir -p "$dir"
PY="$PY" "$here/backbone_lab.sh" start "$dir/lab" "$base" > /dev/null
trap '"$here/backbone_lab.sh" stop "$dir/lab" > /dev/null' EXIT

if [[ "${PREBLOCK:-0}" == "1" ]]; then
    python3 - "$base" <<'PY'
import socket, sys, time
for _ in range(6):
    s = socket.create_connection(("127.0.0.1", int(sys.argv[1])))
    time.sleep(1)
    s.close()
    time.sleep(0.5)
PY
    sleep 1
fi

for run in $(seq 1 "$kills"); do
    "$ctl" 127.0.0.1 "$base" --identity "$dir/identity" --name Bench "$@" < /dev/null > "$dir/run-$run.log" 2>&1 &
    pid=$!
    sleep "$after"
    kill -9 "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
    sleep 1
done
sleep 1

log="$dir/lab/rnsd-a.out"
flaps=$(grep -c "is fast flapping" "$log" || true)
blocked=$(grep -c "Ignoring further connections from 127.0.0.1" "$log" || true)
refused=$(grep -c "Ignoring incoming connection from fast-flapping IP" "$log" || true)
connected=$( (grep -l "SERVER .* connected\|CONNECTION connected" "$dir"/run-*.log 2>/dev/null || true) | wc -l | tr -d ' ')
echo "kills=$kills kill_after=${after}s runs_connected=$connected backbone_flaps=$flaps refused_while_blocked=$refused blocked=$([[ $blocked -gt 0 ]] && echo yes || echo no)"
grep -h "SHORT SESSION\|Not connecting\|PUBLIC HUB\|HUB GUARD\|blocked by hub" "$dir"/run-*.log | sed -e 's/^LOG [0-9:.]* /  /' -e 's/until [0-9:.]*/until <t>/' | sort | uniq -c | sort -rn | head -12 || true
exit 0
