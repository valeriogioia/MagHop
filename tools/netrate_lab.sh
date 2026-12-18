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
# Logs: <dir>/good.jsonl, <dir>/good2.jsonl, <dir>/close.jsonl, <dir>/rnsd-*.log.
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
    sleep 1
    echo "lab up in $dir: good=$((base + 1)) good2=$((base + 11)) close=$((base + 2))"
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
