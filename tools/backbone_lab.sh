#!/usr/bin/env bash
# MagHop - Copyright (c) 2026 Valerio Gioia
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

# Starts or stops a local backbone lab on 127.0.0.1: two reference rnsd (RNS 1.6.2), each with a
# BackboneInterface (fast-flapping IP block on, default values), behind counting proxies.
#
# Usage:
#   PY=<python of the venv with rns> tools/backbone_lab.sh start <dir> <base-port> [cut-seconds]
#   tools/backbone_lab.sh stop <dir>
#   PY=... tools/backbone_lab.sh status <dir> <a|b>     # rnstatus -T -b of one node
#
# Ports (clients connect to the proxies):
#   stable  = base+1   proxy to backbone A (base)
#   cut     = base+2   proxy to backbone A that closes every session after cut-seconds (default 8)
#   stable2 = base+11  proxy to backbone B (base+10)
#   cut2    = base+12  proxy to backbone B that closes every session after cut-seconds
# Logs: <dir>/<label>.jsonl (tools/netrate_proxy.py) and <dir>/rnsd-<node>/logfile.
# The proxies connect from 127.0.0.1, so the backbones see one client IP, like one public IP.
set -euo pipefail

command="${1:?start, stop or status}"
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
    cut="${4:-8}"
    : "${PY:?Set PY to the python of a venv with rns 1.6.2}"
    mkdir -p "$dir"
    stop_lab
    : > "$dir/pids"
    for node in a b; do
        port=$base
        [[ $node == b ]] && port=$((base + 10))
        rm -rf "$dir/rnsd-$node"
        mkdir -p "$dir/rnsd-$node"
        cat > "$dir/rnsd-$node/config" <<CONF
[reticulum]
  enable_transport = Yes
  share_instance = Yes
  shared_instance_port = $((port + 5))
  instance_control_port = $((port + 6))
  panic_on_interface_error = No

[logging]
  loglevel = 7

[interfaces]
  [[Lab Backbone]]
    type = BackboneInterface
    enabled = yes
    listen_on = 127.0.0.1
    port = $port
CONF
        PYTHONUNBUFFERED=1 "$PY" "$here/backbone_lab_rnsd.py" --config "$dir/rnsd-$node" > "$dir/rnsd-$node.out" 2>&1 < /dev/null &
        echo $! >> "$dir/pids"
    done
    sleep 4
    for spec in "stable $((base + 1)) $base" "stable2 $((base + 11)) $((base + 10))"; do
        set -- $spec
        python3 "$here/netrate_proxy.py" --label "$1" --listen "$2" --upstream "$3" --log "$dir/$1.jsonl" > /dev/null 2>&1 < /dev/null &
        echo $! >> "$dir/pids"
    done
    for spec in "cut $((base + 2)) $base" "cut2 $((base + 12)) $((base + 10))"; do
        set -- $spec
        python3 "$here/netrate_proxy.py" --label "$1" --listen "$2" --upstream "$3" --cut-after "$cut" --log "$dir/$1.jsonl" > /dev/null 2>&1 < /dev/null &
        echo $! >> "$dir/pids"
    done
    sleep 1
    echo "lab up in $dir: stable=$((base + 1)) cut=$((base + 2)) stable2=$((base + 11)) cut2=$((base + 12)) (cut after $cut s)"
    ;;
stop)
    stop_lab
    echo "lab stopped"
    ;;
status)
    node="${3:?a or b}"
    : "${PY:?Set PY to the python of a venv with rns 1.6.2}"
    "$(dirname "$PY")/rnstatus" --config "$dir/rnsd-$node" -T -b -a
    ;;
*)
    echo "usage: $0 start <dir> <base-port> [cut-seconds] | stop <dir> | status <dir> <a|b>" >&2
    exit 2
    ;;
esac
