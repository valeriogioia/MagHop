#!/usr/bin/env bash
# MagHop - Copyright (c) 2026 Valerio Gioia
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

# Starts or stops a local traffic lab on 127.0.0.1: two private rnsd nodes, each behind a
# counting proxy, and one proxy that accepts and closes every connection after 0.04 s.
#
# Usage:
#   RNSD=<path to rnsd> tools/netrate_lab.sh start <dir> <base-port>
#   tools/netrate_lab.sh stop <dir>
#
# Ports: rnsd A on base, rnsd B on base+10; clients connect to
#   good  = base+1  (proxy to rnsd A)
#   good2 = base+11 (proxy to rnsd B)
#   close = base+2  (accepts, closes after 0.04 s)
#   far   = base+3  (proxy to rnsd A with FAR_DELAY seconds more each way, 0.04 by default,
#                    at most FAR_RATE bytes per second, unlimited by default, and without the
#                    frames longer than FAR_MAX_FRAME bytes, all let through by default; a frame
#                    longer than FAR_BREAK_FRAME bytes closes the connection; with
#                    FAR_SMALL_BUFFER=1 it drops frames to the client as a small radio node does;
#                    with FAR_PAUSES=1 it stops for 0.1 to 0.2 s now and then, and loses nothing)
#   far2  = base+13 (proxy to rnsd B with FAR2_DELAY, FAR2_RATE, like far)
# NODE_BITRATE sets the bitrate rnsd A assumes for its interface, from which the reference takes the
# largest link MTU it lets through: 16384 bytes at the default 10 Mbit/s, 1024 at 100000. Its TCP
# interface fails below 62500.
# Logs: <dir>/good.jsonl, <dir>/good2.jsonl, <dir>/close.jsonl, <dir>/far.jsonl, <dir>/rnsd-*.log.
# Nothing listens on another address, and nothing connects outside 127.0.0.1.
set -euo pipefail

command="${1:?start or stop}"
dir="${2:?lab directory}"
here="$(cd "$(dirname "$0")" && pwd)"

stop_lab() {
    if [[ -f "$dir/pids" ]]; then
        while read -r pid; do
            kill "$pid" 2>/dev/null || true
        done < "$dir/pids"
        rm -f "$dir/pids"
    fi
}

case "$command" in
start)
    base="${3:?base port}"
    : "${RNSD:?Set RNSD to the rnsd of RNS 1.6.2}"
    mkdir -p "$dir"
    stop_lab
    : > "$dir/pids"
    for node in a b; do
        port=$base
        [[ $node == b ]] && port=$((base + 10))
        mkdir -p "$dir/rnsd-$node"
        cat > "$dir/rnsd-$node/config" <<EOF
[reticulum]
  enable_transport = Yes
  share_instance = No
  panic_on_interface_error = No

[logging]
  loglevel = 4

[interfaces]
  [[Lab TCP Server]]
    type = TCPServerInterface
    enabled = yes
    listen_ip = 127.0.0.1
    listen_port = $port
$([[ $node == a && -n "${NODE_BITRATE:-}" ]] && echo "    bitrate = $NODE_BITRATE")
EOF
        "$RNSD" --config "$dir/rnsd-$node" > "$dir/rnsd-$node.log" 2>&1 &
        echo $! >> "$dir/pids"
    done
    sleep 3
    python3 "$here/netrate_proxy.py" --label good --listen $((base + 1)) --upstream "$base" --log "$dir/good.jsonl" &
    echo $! >> "$dir/pids"
    python3 "$here/netrate_proxy.py" --label good2 --listen $((base + 11)) --upstream $((base + 10)) --log "$dir/good2.jsonl" &
    echo $! >> "$dir/pids"
    python3 "$here/netrate_proxy.py" --label close --listen $((base + 2)) --close-after 0.04 --log "$dir/close.jsonl" &
    echo $! >> "$dir/pids"
    python3 "$here/netrate_proxy.py" --label far --listen $((base + 3)) --upstream "$base" --delay "${FAR_DELAY:-0.04}" \
        ${FAR_RATE:+--rate "$FAR_RATE"} ${FAR_MAX_FRAME:+--max-frame "$FAR_MAX_FRAME"} \
        ${FAR_BREAK_FRAME:+--break-frame "$FAR_BREAK_FRAME"} ${FAR_SMALL_BUFFER:+--small-buffer} ${FAR_PAUSES:+--pauses} --log "$dir/far.jsonl" &
    echo $! >> "$dir/pids"
    python3 "$here/netrate_proxy.py" --label far2 --listen $((base + 13)) --upstream $((base + 10)) --delay "${FAR2_DELAY:-0.04}" \
        ${FAR2_RATE:+--rate "$FAR2_RATE"} --log "$dir/far2.jsonl" &
    echo $! >> "$dir/pids"
    sleep 1
    echo "lab up in $dir: good=$((base + 1)) good2=$((base + 11)) close=$((base + 2)) far=$((base + 3)) far2=$((base + 13))"
    ;;
stop)
    stop_lab
    echo "lab stopped"
    ;;
*)
    echo "usage: $0 start <dir> <base-port> | stop <dir>" >&2
    exit 2
    ;;
esac
