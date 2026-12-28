#!/usr/bin/env bash
# MagHop - Copyright (c) 2026 Valerio Gioia
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

# Take the iPhone and iPad pictures of the App Store page (store/screenshots/iphone-… and ipad-13).
#
# Usage, from the repository root:
#   tools/ios-store-shots/shots.sh DEVICE PHOTO OUTPUT [SCENE...]
#
# DEVICE is a booted simulator of your own, without another MagHop you need: its app data is
# replaced. The Debug app must be installed. PHOTO is the picture Maya sends, 1080 x 720
# (design/shared/chat/cabin.jpg). SCENE limits the run to some file names, for example 01-conversation.
# The conversations are those of the Mac pictures (tools/mac-store-shots/seed.py). The mock engine
# never connects. The app runs in a time zone in which it is 9:41, as in the status bar.
# clean.py turns the raw pictures into the files of the store.
set -euo pipefail

device="$1"
photo="$(cd "$(dirname "$2")" && pwd)/$(basename "$2")"
mkdir -p "$3"
output="$(cd "$3" && pwd)"
shift 3
only="$*"
bundle=com.valeriogioia.maghop
here="$(cd "$(dirname "$0")" && pwd)"
data="$(xcrun simctl get_app_container "$device" "$bundle" data)/Library"
store="$data/Application Support/Messenger-Mock"
template="$output/.template"
# A slow Mac needs more: seconds before the first look, and after the picture stopped changing.
delay="${SHOT_DELAY:-8}"
settle="${SHOT_SETTLE:-6}"
minimum=125000
pad=""
if [[ "$(xcrun simctl getenv "$device" SIMULATOR_MODEL_IDENTIFIER)" == iPad* ]]; then
    # Screens open as sheets some seconds after the app has connected.
    pad=yes
    minimum=150000
    delay="${SHOT_DELAY:-25}"
fi

# Sets `zone` to the offset in minutes at which it is 9:41 now, or `minute` past nine.
find_zone() {
    local minutes=$((10#$(date -u +%H) * 60 + 10#$(date -u +%M)))
    zone=$((9 * 60 + ${minute:-41} - minutes))
    if ((zone < -720)); then zone=$((zone + 1440)); fi
}

# The zone as the app reads it (GMT+0137) or, with "posix", as Python does (reversed sign).
zone_name() {
    local sign=+ other=- size=$zone
    if ((zone < 0)); then sign=-; other=+; size=$((-zone)); fi
    if [[ "${1:-}" == posix ]]; then
        printf 'XXX%s%02d:%02d' "$other" $((size / 60)) $((size % 60))
    else
        printf 'GMT%s%02d%02d' "$sign" $((size / 60)) $((size % 60))
    fi
}

# Launches the app and takes the picture once the app has loaded and stopped changing.
launch() {
    local file="$1" size=0 previous=-1
    shift
    SIMCTL_CHILD_TZ="$(zone_name)" "$here/../sim-launch.sh" "$device" --no-notification-prompt \
        --display-name 'Sam Rivera' "$@" >/dev/null
    sleep "$delay"
    for _ in $(seq 60); do
        xcrun simctl io "$device" screenshot --type=png "$file" >/dev/null 2>&1
        size=$(stat -f %z "$file")
        # The loading screen is almost empty, so its file is small.
        if ((size > minimum && size == previous)); then break; fi
        previous=$size
        sleep 3
    done
    sleep "$settle"
    xcrun simctl io "$device" screenshot --type=png "$file" >/dev/null 2>&1
}

stop() { xcrun simctl terminate "$device" "$bundle" >/dev/null 2>&1 || true; }

# A first run makes the identity and the store that seed.py fills, with the two demo portraits.
if [[ ! -d "$template" ]]; then
    stop
    find_zone
    launch "$output/.template.png" --reset-data --screen reference-photo
    # The portraits arrive some seconds after the app has connected.
    for _ in $(seq 60); do
        portraits=("$store/ProfilePhotos"/peer-*.jpg)
        if ((${#portraits[@]} >= 2)); then break; fi
        sleep 3
    done
    sleep 3
    stop
    # An identity that has announced has no note under its contact card.
    sed -i '' 's/"announceHistoryComplete" *: *true/"announceHistoryComplete":false/' "$store/inbox.json"
    cp -R "$store" "$template"
fi

# Takes one scene: its file name, then its arguments.
scene() {
    local name="$1"
    shift
    if [[ -n "$only" && " $only " != *" $name "* ]]; then return; fi
    stop
    find_zone
    rm -rf "$store"
    cp -R "$template" "$store"
    TZ="$(zone_name posix)" python3 "$here/../mac-store-shots/seed.py" "$store" "$photo"
    launch "$output/$name.png" --mock-scenario quiet "$@"
    echo "$name.png"
}

noor=95e368c2b85653cf7eb787bf8cddf01f
maya=6d61796163686e6e2a7e10c4b3d95f21
sofia=b8d5c660c870a602d49651f68540c62b
# First a screen that is no chat: the app opens again on the chat it was left on. On iPhone
# "Up to date" shows over the list about ten seconds after launch; the picture waits for its end.
# The contact card says that it is offline until the app has connected.
delay=$((delay + 16)) scene 04-my-contact-card --screen my-card
if [[ -n "$pad" ]]; then
    # Chats stand beside a conversation on iPad, so it opens one other than Maya's.
    SEED_CHAT=chats scene 02-chats --open-chat "$noor"
else
    delay=16 scene 02-chats --screen refresh-up-to-date
fi
scene 01-conversation --open-chat "$maya"
# The clip is sent some seconds after launch: start early enough to stay before 9:42.
minute=39 SEED_CHAT=video scene 03-video --screen video-sent
scene 05-app-lock --screen app-lock-locked
# This board changes nobody, so Contacts shows the people of seed.py.
SEED_CHAT=contacts scene 06-contacts --screen contacts-empty
scene 07-stored-for-delivery --open-chat "$sofia"
scene 08-notification-previews --screen notification-previews
stop
