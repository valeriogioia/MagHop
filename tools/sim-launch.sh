#!/usr/bin/env bash
# MagHop - Copyright (c) 2026 Valerio Gioia
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

# Launches the app in an iOS simulator with the mock engine, unless --real-engine is given.
#
# Usage:
#   tools/sim-launch.sh <device> [--real-engine] [simctl launch options] [app arguments...]
#
# Agents and scripts must launch the app with this wrapper, never with `xcrun simctl launch`
# directly: every launch and kill of the real engine is a short session for the servers it
# reaches, and a public hub (Python BackboneInterface) blocks the whole home network for 12 h
# after a few of them. The mock engine never connects.
#
# With --real-engine the app runs its real engine. Simulator builds still refuse public hubs
# unless RETICULUM_ALLOW_PUBLIC_HUBS=1 is set in the app's environment; this wrapper passes it
# on (as SIMCTL_CHILD_RETICULUM_ALLOW_PUBLIC_HUBS) only when it is set here. Use local rnsd
# instances for tests.
#
# Environment:
#   BUNDLE_ID  the app's bundle id (default: com.valeriogioia.maghop)
set -euo pipefail

if [[ $# -lt 1 ]]; then
    echo "usage: $0 <device> [--real-engine] [simctl launch options] [app arguments...]" >&2
    exit 2
fi
device="$1"
shift
bundle="${BUNDLE_ID:-com.valeriogioia.maghop}"

real=0
simctl_options=()
app_arguments=()
for argument in "$@"; do
    case "$argument" in
    --real-engine) real=1 ;;
    --mock-engine) ;;  # Added below anyway.
    --console|--console-pty|--stdout=*|--stderr=*|--terminate-running-process|-w|--wait-for-debugger)
        simctl_options+=("$argument") ;;
    *) app_arguments+=("$argument") ;;
    esac
done
if [[ $real -eq 0 ]]; then
    app_arguments=(--mock-engine "${app_arguments[@]+"${app_arguments[@]}"}")
else
    echo "sim-launch: real engine; public hubs stay refused unless RETICULUM_ALLOW_PUBLIC_HUBS=1" >&2
    if [[ "${RETICULUM_ALLOW_PUBLIC_HUBS:-}" == "1" ]]; then
        export SIMCTL_CHILD_RETICULUM_ALLOW_PUBLIC_HUBS=1
    fi
fi
exec xcrun simctl launch "${simctl_options[@]+"${simctl_options[@]}"}" "$device" "$bundle" \
    "${app_arguments[@]+"${app_arguments[@]}"}"
