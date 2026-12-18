#!/usr/bin/env bash
# MagHop - Copyright (c) 2026 Valerio Gioia
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

# Sync this repository to a remote Mac and run a command there.
#
# Usage:
#   REMOTE_HOST=<ssh destination> tools/remote.sh <task-id> <command...>
#
# Environment:
#   REMOTE_HOST      SSH destination, for example "user@host" or an SSH config alias. Required.
#   REMOTE_SSH_OPTS  Extra SSH options, for example "-p 2222 -i ~/.ssh/id_rsa". Optional.
#
# Each task id gets its own directory on the remote host
# (~/maghop-tasks/<task-id>), so parallel jobs do not
# share build products. Build directories and the Python virtual environment
# stay on the remote host between runs.
set -euo pipefail

: "${REMOTE_HOST:?Set REMOTE_HOST to an SSH destination}"
if [[ $# -lt 2 ]]; then
    echo "usage: REMOTE_HOST=<ssh destination> $0 <task-id> <command...>" >&2
    exit 2
fi

task="$1"
shift
if [[ ! "$task" =~ ^[a-z0-9-]+$ ]]; then
    echo "task id must contain only lowercase letters, digits, and dashes" >&2
    exit 2
fi

root="$(cd "$(dirname "$0")/.." && pwd)"
remote_dir="maghop-tasks/$task"
# shellcheck disable=SC2206
ssh_opts=(-o BatchMode=yes -o ConnectTimeout=8 -o StrictHostKeyChecking=yes ${REMOTE_SSH_OPTS:-})

ssh "${ssh_opts[@]}" "$REMOTE_HOST" "mkdir -p '$remote_dir'"
rsync -az --delete \
    --exclude '.git/' --exclude '.build*/' --exclude '.swiftpm/' --exclude 'tools/.venv/' \
    -e "ssh ${ssh_opts[*]}" \
    "$root/" "$REMOTE_HOST:$remote_dir/"
ssh "${ssh_opts[@]}" "$REMOTE_HOST" "cd '$remote_dir' && $*"
