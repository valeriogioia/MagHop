#!/usr/bin/env bash
# MagHop - Copyright (c) 2026 Valerio Gioia
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

# Take the Mac pictures of the App Store page (store/screenshots/mac).
#
# Usage, from the repository root on a Mac with a Retina display and a logged-in user:
#   tools/mac-store-shots/shots.sh PHOTO [SCENE...]
#
# PHOTO is the picture Maya sends (design/macos/lake.jpg). SCENE limits the run to some file
# names, for example 01-chat. The pictures go to .build-artifacts/mac-store-shots/light. The store page has
# the light theme only; SCHEMES="light dark" also makes the dark pictures, in dark.
#
# The Debug build gets its own bundle identifier, so it never touches the data of another
# MagHop. The mock engine never connects. Run it from 09:41 to 11:30: the newest message is of 09:41,
# and a contact is Active for two hours.
set -euo pipefail

photo="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
shift
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
bundle=com.valeriogioia.maghop.dev-shots
work="$root/.build/mac-store-shots"
output="$root/.build-artifacts/mac-store-shots"
data="$HOME/Library/Containers/$bundle/Data/Library"
store="$data/Application Support/Messenger-Mock"
app="$work/Build/Products/Debug/MagHop.app/Contents/MacOS/MagHop"
schemes="${SCHEMES:-light}"
mkdir -p "$work"

xcodebuild -project "$root/App/MagHop.xcodeproj" -scheme MagHopMac -destination 'platform=macOS' \
    -derivedDataPath "$work" PRODUCT_BUNDLE_IDENTIFIER="$bundle" -quiet build
clang -fobjc-arc -dynamiclib -framework AppKit -framework CoreGraphics -framework ImageIO \
    -framework UserNotifications "$here/capture.m" -o "$work/capture.dylib"

# Runs the app until it took its picture, at most 60 seconds. The arguments with a value come
# first: AppKit reads the arguments in pairs, and a value left alone keeps the window closed.
launch() {
    rm -rf "$data/Caches/Snapshots"
    DYLD_INSERT_LIBRARIES="$work/capture.dylib" "$app" -AppleLanguages '(en-US)' -AppleLocale en_US \
        --display-name 'Sam Rivera' --mock-scenario "$scenario" "$@" --mock-engine --no-notification-prompt \
        >"$work/run.log" 2>&1 &
    local pid=$!
    for _ in $(seq 60); do
        kill -0 "$pid" 2>/dev/null || break
        sleep 1
    done
    kill -9 "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
}

# A first run makes the identity and the store that seed.py fills. It has the app's own two
# demo portraits, so it plays the usual demo network.
rm -rf "$store"
scenario=normal
SHOT_DELAY=12 launch --screen reference-photo
rm -rf "$work/template"
cp -R "$store" "$work/template"

# Takes one scene in every scheme: its file name, then its arguments.
scene() {
    local name="$1" scheme
    shift
    if [[ -n "$only" && " $only " != *" $name "* ]]; then return; fi
    for scheme in $schemes; do
        mkdir -p "$output/$scheme"
        rm -rf "$store"
        cp -R "$work/template" "$store"
        python3 "$here/seed.py" "$store" "$photo" ${heard:+"$heard"}
        SHOT_SCHEME="$scheme" launch "$@"
        cp "$data/Caches/Snapshots/picture.png" "$output/$scheme/$name.png"
        echo "$scheme/$name.png"
    done
}

# Quiet: the mock adds no messages of its own.
scenario=quiet
only="$*"
size=(--window-size 1280x824)
maya=(--open-chat 6d61796163686e6e2a7e10c4b3d95f21)
sofia=(--open-chat b8d5c660c870a602d49651f68540c62b)
scene 01-chat "${size[@]}" "${maya[@]}"
# The details show when Maya was heard, so that fits the chat. They read the path again after 30 s.
# The lower window ends between two lines of the panel.
heard=09:41 SHOT_DELAY=40 scene 02-contact-details --window-size 1280x804 "${maya[@]}" --screen contact
scene 03-contacts "${size[@]}" "${maya[@]}" --screen mac-sheet-contacts
SHOT_END=1 SHOT_DELAY=14 scene 04-video-draft "${size[@]}" --screen video-draft-private
scene 05-connection "${size[@]}" "${maya[@]}" --screen mac-sheet-connection
scene 06-offline-delivery "${size[@]}" "${sofia[@]}"
SHOT_PREVIEW=nameOnly scene 07-notification-previews "${size[@]}" "${maya[@]}" --screen mac-settings-notifications
scene 08-app-lock --window-size 960x640 "${maya[@]}" --screen app-lock-pin
