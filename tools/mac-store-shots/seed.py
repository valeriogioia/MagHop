#!/usr/bin/env python3
# MagHop - Copyright (c) 2026 Valerio Gioia
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.
"""Writes the demo conversations of the store pictures (Mac, iPhone and iPad) into the mock store.

Usage: seed.py STORE PHOTO [CLOCK]  (STORE is Messenger-Mock after a run with --screen reference-photo)
CLOCK, for example 09:41, is when Maya was last heard; without it she was heard just now.
With SEED_CHAT=video in the environment Maya's chat asks for the clip of --screen video-sent,
with "chats" Noor's chat has a longer talk (iPad), and with "contacts" the people of the demo network,
who write in the contacts-empty board, stay out of Chats.
Everything is invented: names, addresses and texts. The network is the mock's, which never connects.
"""
import base64
import datetime
import hashlib
import json
import os
import shutil
import sys
import uuid

store, photo = sys.argv[1:3]
maya_clock = sys.argv[3] if len(sys.argv) > 3 else None


def b64(data):
    """Bytes as the store writes them."""
    return base64.b64encode(data).decode()


def load(name):
    """Reads a JSON file of the store."""
    with open(os.path.join(store, name)) as file:
        return json.load(file)


def dump(name, value):
    """Writes a JSON file of the store."""
    with open(os.path.join(store, name), "w") as file:
        json.dump(value, file, ensure_ascii=False)


MAYA = bytes.fromhex("6d61796163686e6e2a7e10c4b3d95f21")
RELAY = "XnodDDsvSai2xNLg8aPF5w=="
own = next(r["author"] for r in load("reactions.json")["reactions"] if base64.b64decode(r["author"]) != MAYA)
now = datetime.datetime.now()


def ms(date):
    """A date as milliseconds since 1970."""
    return date.timestamp() * 1000


def at(clock, day=0):
    """A time of today (day 0) or of `day` days ago."""
    h, m = map(int, clock.split(":"))
    return ms(now.replace(hour=h, minute=m, second=12, microsecond=0) - datetime.timedelta(days=day))


def heard_at(heard):
    """When a person was last heard, from minutes ago or from (clock, days ago)."""
    return at(*heard) if isinstance(heard, tuple) else ms(now) - heard * 60_000


# name: (address, last heard as for heard_at, unread, status, conversation)
# A message is (who, day, clock, text, extras); "me" is ours.
people = {
    "Maya Chen": (MAYA, (maya_clock, 0) if maya_clock else 0.3, 0, "At the lake until Sunday 🏔️", [
        ("me", 0, "09:29", "Can’t wait for Saturday! What should I bring?", {}),
        ("in", 0, "09:31", "Just warm clothes. I’ll cook.", {"react": [("me", "😍")]}),
        ("me", 0, "09:33", "Deal. I’ll bring the camera too.", {"reply": 1, "react": [("in", "❤️")]}),
        ("in", 0, "09:38", "This is the cabin.", {"photo": True, "react": [("me", "❤️")]}),
        ("me", 0, "09:41", "What a view! See you on Saturday.", {}),
    ]),
    "Noor Ali": ("95e368c2b85653cf7eb787bf8cddf01f", 4, 2, None, [
        ("in", 0, "09:34", "I found the book you were looking for!", {}),
        ("in", 0, "09:35", "Shall I bring it tonight?", {}),
    ]),
    "Kai Nakamura": ("b21600c2380982ae61f18882d54f3b26", 9, 0, None, [
        ("in", 0, "09:12", "Got the tickets. Row F! 🎉", {}),
    ]),
    "Sofia García": ("b8d5c660c870a602d49651f68540c62b", ("08:42", 1), 0, None, [
        ("in", 1, "08:31", "Could you water my plants while I’m away?", {}),
        ("me", 1, "08:34", "Sure! Where do you keep the keys?", {}),
        ("in", 1, "08:36", "Noor has them 🪴", {"react": [("me", "👍")]}),
        ("in", 1, "08:42", "Boarding now. I’ll be offline until tomorrow.", {}),
        ("me", 0, "08:47", "All done, the plants look happy.", {"stored": True}),
        ("me", 0, "08:48", "Message me when you land!", {"stored": True}),
    ]),
    "Eli Brooks": ("21c45d3883d3cc96d2102278c1ffa8dc", 45, 0, None, [
        ("in", 1, "21:05", "Thursday at eight works for me.", {}),
    ]),
    "Ada Wilson": ("4aed60d8955a6bf470424240b6f4f641", 1500, 0, None, [
        ("in", 1, "17:20", "Thank you for the flowers! 💐", {}),
    ]),
    "Zoë Åström": ("0c1f5a7be2d94f3086c7a1b4d9e83562", 45, 0, "Back on Monday", [
        ("in", 1, "12:44", "I’ll send you the recipe later 🍋", {}),
    ]),
    "Inés Vidal": ("61085eb94111541c545bc013f1c74613", 2900, 0, None, [
        ("in", 2, "19:02", "See you in Lisbon in March!", {}),
    ]),
}

if os.environ.get("SEED_CHAT") == "video":
    people["Maya Chen"] = people["Maya Chen"][:4] + ([
        ("me", 0, "09:22", "Good morning! I’m on my way to the cabin.", {}),
        ("in", 0, "09:25", "Take the lake trail, it’s the prettiest one.", {"react": [("me", "👍")]}),
        ("me", 0, "09:30", "Isn’t the bridge closed?", {}),
        ("in", 0, "09:33", "I’m not sure. Can you have a look?", {}),
    ],)

if os.environ.get("SEED_CHAT") == "chats":
    people["Noor Ali"] = people["Noor Ali"][:4] + ([
        ("in", 1, "18:02", "How was the market?", {}),
        ("me", 1, "18:05", "Lovely! I got the last sunflowers 🌻", {"react": [("in", "😍")]}),
        ("in", 1, "18:06", "Lucky you! They sell out by ten.", {}),
        ("me", 1, "18:09", "Did you ever see that old bird guide at the bookshop?", {}),
        ("in", 1, "18:11", "Not yet. I’ll ask them tomorrow morning.", {"react": [("me", "🙏")]}),
        ("me", 1, "18:12", "Thank you, you’re the best!", {}),
    ] + people["Noor Ali"][4],)

for name in ("Attachments", "conversations"):
    shutil.rmtree(os.path.join(store, name), ignore_errors=True)
os.makedirs(os.path.join(store, "conversations"))
peers, reactions, seen, contacts, statuses = [], [], [], [], []
for index, (name, (address, heard, unread, status, talk)) in enumerate(people.items()):
    peer = address if isinstance(address, bytes) else bytes.fromhex(address)
    key, messages = b64(peer), []
    hashes = [b64(hashlib.sha256(f"{name} {i}".encode()).digest()) for i in range(len(talk))]
    for i, (who, day, clock, text, extra) in enumerate(talk):
        t = at(clock, day)
        m = {"id": str(uuid.uuid4()).upper(), "peer": key, "title": "", "text": text, "date": t, "orderedAt": t}
        if who == "in":
            m |= {"direction": "inbound", "signature": "valid", "route": "direct", "senderDate": t,
                  "receivedAt": t + 2000, "orderedAt": t + 2000, "messageHash": hashes[i]}
            seen.append(hashes[i])
        else:
            m |= {"direction": "outbound", "requestsReceipt": False, "outboundHash": hashes[i],
                  "retryStartedAt": t, "retryUntil": t + 86_400_000}
            if extra.get("stored"):
                m |= {"delivery": {"storedForDelivery": {"at": t + 4000}}, "route": "propagated",
                      "storedOnRelay": RELAY, "storedOnRelayAt": t + 4000}
            else:
                m |= {"delivery": {"delivered": {"at": t + 3000}}, "route": "direct",
                      "confirmation": {"source": "deliveryProof", "confirmedAt": t + 3000}}
        if "reply" in extra:
            m["reply"] = {"messageHash": hashes[extra["reply"]], "quote": talk[extra["reply"]][3]}
        if extra.get("photo"):
            a = str(uuid.uuid4()).upper()
            folder = os.path.join(store, "Attachments", m["id"])
            os.makedirs(folder)
            shutil.copy(photo, os.path.join(folder, a))
            size = os.path.getsize(photo)
            m |= {"encodedSize": size + 150, "attachments": [{
                "id": a, "kind": "image", "name": "Photo.jpg", "format": "jpg", "size": size, "isRemoved": False,
                "usability": "ready", "orientation": 1, "pixelWidth": 1080, "pixelHeight": 720}]}
        for author, emoji in extra.get("react", []):
            r = {"peer": key, "target": hashes[i], "author": own if author == "me" else key, "emoji": emoji, "sentAt": t + 60_000}
            if author == "in":
                r["messageHash"] = b64(hashlib.sha256(f"reaction {name} {i}".encode()).digest())
            reactions.append(r)
        messages.append(m)
    dump(f"conversations/{peer.hex()}.json", messages)
    peers.append({"destination": key, "displayName": name, "hops": 1 + index % 3, "unreadCount": unread,
                  "lastHeard": heard_at(heard), "lastMessageAt": messages[-1]["orderedAt"],
                  "identityHash": b64(hashlib.sha256(name.encode()).digest()[:16]),
                  "announcePacket": b64(b"mock-announce" + peer)})
    contacts.append({"destination": key, "savedAt": at("12:00", 30) + index * 1000})
    if status:
        statuses.append({"peer": key, "text": status, "heardAt": heard_at(heard)})

dump("peers.json", peers)
dump("reactions.json", {"unverified": [], "seen": [], "reactions": reactions, "pending": []})
dump("seen-messages.json", seen)
dump(f"contacts-{base64.b64decode(own).hex()}.json", contacts)
dump("statuses.json", load("statuses.json") | {"publicStatuses": statuses, "received": []})
settings = load("settings.json")
server = settings["servers"][0] | {"name": "Prometheus One", "host": "1.maghop.app", "port": 4242}
settings |= {"servers": [server], "endpoint": {"host": server["host"], "port": 4242}, "nodeName": server["name"]}
dump("settings.json", settings)
# Who was heard through the server, for the active people of Connection.
dump("heard.json", {"servers": [{"id": server["id"], "peers": [{"destination": p["destination"], "heardAt": p["lastHeard"]} for p in peers]}]})
# Maya's app is known to send delivery receipts.
dump("receipts.json", {"support": [{"destination": b64(MAYA), "since": at("12:00", 30)}], "queued": [], "pending": [],
                       "answered": [], "sentTimes": [], "introducedAt": at("12:00", 40)})
if os.environ.get("SEED_CHAT") == "contacts":
    # DemoNetwork.peers in MockMessengerEngine.swift.
    demo = ("a1c3e5f7091b2d3f41536577899bbdcf", "b2d4f6081a2c3e4052647688aaccee01", "c3e5071a2b3c4d5e6f708192a3b4c5d6",
            "d4f6182a3b4c5d6e7f8091a2b3c4d5e6", "260aa8b323a08ba6afec41262701077e", "e3d185ed67fd403da17679540299474e",
            "4101176bd3347ec61a00555ff661740b")
    dump("blocked.json", {"version": 1, "owner": own, "entries": [
        {"destination": b64(bytes.fromhex(address)), "blockedAt": at("12:00", 30)} for address in demo]})
# The demo portraits, drawn by the app, for two people.
profiles = load("profiles.json")
photos = os.path.join(store, "ProfilePhotos")
for old, name in zip(sorted(os.listdir(photos)), ("Kai Nakamura", "Ada Wilson")):
    peer = bytes.fromhex(people[name][0])
    source = b64(bytes.fromhex(old[5:-4]))
    os.rename(os.path.join(photos, old), os.path.join(photos, f"peer-{peer.hex()}.jpg"))
    for entry in profiles["received"]:
        if entry["peer"] == source:
            entry["peer"] = b64(peer)
profiles["support"] = []
dump("profiles.json", profiles)
