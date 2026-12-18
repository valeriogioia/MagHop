#!/usr/bin/env python3
# MagHop - Copyright (c) 2026 Valerio Gioia
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

"""Interoperability test between `messengerctl` (our LXMF engine) and a desktop
LXMF client.

The client (a desktop LXMF client, PyPI package `sbapp`) runs in this
process exactly as its `--daemon` mode runs it: one core object
with `is_daemon=True`, its own config directory, identity, and message
database. Messages from the client go through its core `send_message` (the
path of its Send button) and `send_latest_telemetry`; two cases
that the client UI cannot produce (a title, and OPPORTUNISTIC delivery to a
peer without ratchets) go through the client's own `LXMRouter` with the fields
the client attaches (`get_message_fields`).

The script runs everything on the loopback interface:

- a private `rnsd` (RNS from the same virtual environment) with one
  TCPServerInterface on 127.0.0.1:PORT and transport enabled;
- the desktop client, connected to it with a TCPClientInterface;
- `messengerctl`, connected to the same port.

Nothing else is configured, so no traffic leaves the machine.

Usage (on the Mac that runs the test, with a Python that has `sbapp`):

    python -m venv ~/venv-lxmf-client
    ~/venv-lxmf-client/bin/pip install sbapp==2.3.2 rns==1.6.2 lxmf==1.3.2
    swift build -c release --product messengerctl
    ~/venv-lxmf-client/bin/python tools/desktop_client_interop.py \
        --messengerctl .build/release/messengerctl --workdir ~/lxmf-client-interop

`--workdir` keeps the state of both clients: our identity (`ours.key`) and
announce stamp (`ours.stamp`), the client's config, identity, and database
(`client/app_storage/`), the configs of both Reticulum instances, the logs
(`rnsd/logfile`, `client.log`, `messengerctl.log`), and the results
(`results.json`). Keep it outside a directory that `tools/remote.sh` syncs,
because rsync --delete would remove the keys. `--fresh` deletes the client's
and rnsd's state first (our key and stamp stay).

The exit code is 0 when every case passed, 1 when a case failed, and 2 when
the setup failed (no connection, no announce).
"""

import argparse
import hashlib
import json
import os
import re
import shutil
import socket
import subprocess
import sys
import threading
import time

import RNS
import LXMF
import RNS.vendor.umsgpack as msgpack
from sbapp.sideband.core import SidebandCore
from sbapp.sideband.sense import Telemeter

CLIENT_NAME = "Desktop Interop \u00e9"
OUR_NAME = "RNSKit Interop \u00fc"
FIELD_NAMES = {value: name for name, value in vars(LXMF).items() if name.startswith("FIELD_")}
STATE_NAMES = {0x00: "generating", 0x01: "outbound", 0x02: "sending", 0x04: "sent", 0x08: "delivered",
               0xFD: "rejected", 0xFE: "cancelled", 0xFF: "failed"}
METHOD_NAMES = {0x01: "opportunistic", 0x02: "direct", 0x03: "propagated", 0x05: "paper"}
REPRESENTATION_NAMES = {0x00: "unknown", 0x01: "packet", 0x02: "resource"}
EVENT_LINE = re.compile(r"^(\d\d:\d\d:\d\d\.\d{3} |LOG |Identity hash|lxmf\.delivery destination|THIS RUN)")
RECEIVED = re.compile(r'^(\S+) RECEIVED from=([0-9a-f]+) signature=(\S+) hash=([0-9a-f]+) title="(.*?)" content="(.*)"$', re.S)


def sha(data):
    """SHA-256 of a str or bytes, as hex."""
    if isinstance(data, str):
        data = data.encode("utf-8")
    return hashlib.sha256(data).hexdigest()


def long_text(size, label):
    """English filler text of exactly `size` bytes."""
    out = ""
    index = 0
    while len(out) < size:
        out += f"({label} {index:04d}) The quick brown fox jumps over the lazy dog on Reticulum. "
        index += 1
    return out[:size]


def jsonable(value, limit=48):
    """A JSON-friendly copy of a field value (bytes as shortened hex)."""
    if isinstance(value, bytes):
        text = value.hex()
        return text if len(value) <= limit else f"{text[:limit * 2]}... ({len(value)} bytes)"
    if isinstance(value, (list, tuple)):
        return [jsonable(item, limit) for item in value]
    if isinstance(value, dict):
        return {str(FIELD_NAMES.get(key, key)) if isinstance(key, int) else str(key): jsonable(item, limit)
                for key, item in value.items()}
    if isinstance(value, float) or isinstance(value, int) or isinstance(value, str) or value is None:
        return value
    return repr(value)


def describe_fields(fields):
    """Field ids with names and short values."""
    out = {}
    for key, value in (fields or {}).items():
        name = f"0x{key:02X} {FIELD_NAMES.get(key, 'UNKNOWN')}" if isinstance(key, int) else repr(key)
        if key == LXMF.FIELD_TELEMETRY and isinstance(value, bytes):
            try:
                out[name] = {"bytes": len(value), "decoded": jsonable(Telemeter.from_packed(value).read_all())}
            except Exception as error:
                out[name] = {"bytes": len(value), "decode_error": str(error)}
        else:
            out[name] = jsonable(value)
    return out


def free_port():
    """A free TCP port on the loopback interface."""
    with socket.socket() as probe:
        probe.bind(("127.0.0.1", 0))
        return probe.getsockname()[1]


class Ctl:
    """Runs messengerctl and collects its event lines."""

    def __init__(self, path, port, workdir):
        self.lines = []
        self.lock = threading.Lock()
        self.log = open(os.path.join(workdir, "messengerctl.log"), "w", encoding="utf-8")
        self.process = subprocess.Popen(
            [path, "127.0.0.1", str(port), "--identity", os.path.join(workdir, "ours.key"),
             "--name", OUR_NAME, "--stamp-file", os.path.join(workdir, "ours.stamp")],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, encoding="utf-8")
        threading.Thread(target=self._read, daemon=True).start()

    def _read(self):
        for raw in self.process.stdout:
            line = raw.rstrip("\n")
            self.log.write(line + "\n")
            self.log.flush()
            with self.lock:
                if self.lines and not EVENT_LINE.match(line):
                    self.lines[-1] += "\n" + line  # a message text with line breaks
                else:
                    self.lines.append(line)

    def command(self, line):
        """Writes one command line."""
        self.process.stdin.write(line + "\n")
        self.process.stdin.flush()

    def wait(self, predicate, timeout, start=0):
        """The first line from index `start` that matches, or None after `timeout` seconds."""
        deadline = time.time() + timeout
        while time.time() < deadline:
            with self.lock:
                snapshot = self.lines[start:]
            for line in snapshot:
                if predicate(line):
                    return line
            time.sleep(0.2)
        return None

    def mark(self):
        """The index of the next line."""
        with self.lock:
            return len(self.lines)

    def stop(self):
        """Quits messengerctl."""
        try:
            self.command("quit")
            self.process.wait(timeout=15)
        except Exception:
            self.process.kill()
        self.log.close()


class DesktopClient:
    """The client's core, run as its `--daemon` mode runs it, with observers."""

    def __init__(self, workdir, port, fresh):
        self.observed = []
        self.outbound = []
        self.lock = threading.Lock()
        app_dir = os.path.join(workdir, "client")
        rns_dir = os.path.join(workdir, "client-rns")
        if fresh:
            shutil.rmtree(app_dir, ignore_errors=True)
            shutil.rmtree(rns_dir, ignore_errors=True)
        os.makedirs(rns_dir, exist_ok=True)
        with open(os.path.join(rns_dir, "config"), "w") as config:
            config.write(
                "[reticulum]\n  enable_transport = No\n  share_instance = No\n"
                "[logging]\n  loglevel = 4\n"
                "[interfaces]\n  [[rnsd]]\n    type = TCPClientInterface\n    enabled = yes\n"
                f"    target_host = 127.0.0.1\n    target_port = {port}\n")
        self.log = open(os.path.join(workdir, "client.log"), "w", encoding="utf-8")
        self.core = SidebandCore(None, config_path=app_dir, is_client=False, verbose=True,
                                 is_daemon=True, rns_config_path=rns_dir)
        self.core.version_str = "v2.3.2 interop"
        config = self.core.config
        config["display_name"] = CLIENT_NAME
        config["start_announce"] = True
        config["lxmf_require_stamps"] = False
        config["lxmf_inbound_stamp_cost"] = None
        config["telemetry_enabled"] = True
        config["telemetry_send_to_trusted"] = True
        config["telemetry_s_information"] = True
        config["telemetry_s_information_text"] = "The client interop telemetry"
        config["telemetry_s_fixed_location"] = True
        config["telemetry_s_fixed_latlon"] = [0.0, 0.0]
        config["telemetry_s_fixed_altitude"] = 0.0
        self.core.save_configuration(no_thread=True)
        # Observers only: they record what arrives, then call the client's own code.
        original_delivery = self.core.lxmf_delivery
        def delivery(message):
            self._observe(message)
            original_delivery(message)
        self.core.lxmf_delivery = delivery
        self.core._log_handler = self._log
        self.core.start()
        router = self.core.message_router
        original_outbound = router.handle_outbound
        def handle_outbound(lxm):
            with self.lock:
                self.outbound.append(lxm)
            return original_outbound(lxm)
        router.handle_outbound = handle_outbound

    def _log(self, message):
        self.log.write(message + "\n")
        self.log.flush()

    def _observe(self, message):
        content = message.content
        entry = {
            "hash": message.hash.hex(),
            "source": message.source_hash.hex(),
            "title": message.title.decode("utf-8", "replace"),
            "content_sha256": sha(content),
            "content_length": len(content),
            "content_preview": content[:80].decode("utf-8", "replace"),
            "fields": describe_fields(message.fields),
            "signature_validated": message.signature_validated,
            "unverified_reason": message.unverified_reason,
            "method": METHOD_NAMES.get(message.method, message.method),
            "transport_encryption": message.transport_encryption,
            "stamp_checked": getattr(message, "stamp_checked", None),
            "stamp_valid": getattr(message, "stamp_valid", None),
            "stamp_value": getattr(message, "stamp_value", None),
            "ratchet_id": message.ratchet_id.hex() if message.ratchet_id else None,
        }
        with self.lock:
            self.observed.append(entry)

    @property
    def destination(self):
        """The client's lxmf.delivery destination hash."""
        return self.core.lxmf_destination.hash

    def wait_observed(self, content_sha, timeout):
        """The observation of a received message with this content, or None."""
        deadline = time.time() + timeout
        while time.time() < deadline:
            with self.lock:
                for entry in self.observed:
                    if entry["content_sha256"] == content_sha:
                        return entry
            time.sleep(0.2)
        return None

    def last_outbound(self, since):
        """The newest outbound LXMessage handed to the router after index `since`."""
        with self.lock:
            return self.outbound[-1] if len(self.outbound) > since else None

    def outbound_count(self):
        with self.lock:
            return len(self.outbound)

    def db_row(self, message_hash):
        """What the client stored for a message: state, method, title, fields, extras."""
        row = self.core.message(message_hash)
        if row is None:
            return None
        return {
            "state": STATE_NAMES.get(row["state"], row["state"]),
            "method": METHOD_NAMES.get(row["method"], row["method"]),
            "title": row["title"].decode("utf-8", "replace") if isinstance(row["title"], bytes) else row["title"],
            "content_sha256": sha(row["content"]),
            "fields": describe_fields(row["lxm"].fields),
            "extras": jsonable(row["extras"]),
        }


def wait_until(predicate, timeout, step=0.5):
    """Polls `predicate` until it returns a true value or `timeout` passes."""
    deadline = time.time() + timeout
    while time.time() < deadline:
        value = predicate()
        if value:
            return value
        time.sleep(step)
    return None


def run(args):
    """Runs the whole test and returns the exit code."""
    workdir = os.path.abspath(os.path.expanduser(args.workdir))
    os.makedirs(workdir, exist_ok=True)
    port = args.port or free_port()
    rnsd_dir = os.path.join(workdir, "rnsd")
    if args.fresh:
        shutil.rmtree(rnsd_dir, ignore_errors=True)
    os.makedirs(rnsd_dir, exist_ok=True)
    with open(os.path.join(rnsd_dir, "config"), "w") as config:
        config.write(
            "[reticulum]\n  enable_transport = Yes\n  share_instance = No\n  panic_on_interface_error = No\n"
            "[logging]\n  loglevel = 5\n"
            "[interfaces]\n  [[Loopback TCP]]\n    type = TCPServerInterface\n    enabled = yes\n"
            f"    listen_ip = 127.0.0.1\n    listen_port = {port}\n")
    rnsd_path = os.path.join(os.path.dirname(sys.executable), "rnsd")
    rnsd = subprocess.Popen([rnsd_path, "--config", rnsd_dir, "-s"], stdout=subprocess.DEVNULL, stderr=subprocess.STDOUT)
    results = {"client_version": "2.3.2", "rns": RNS.__version__ if hasattr(RNS, "__version__") else None,
               "port": port, "cases": [], "announces": {}}
    ctl = None
    try:
        if not wait_until(lambda: _port_open(port), 20):
            print("rnsd did not start", file=sys.stderr)
            return 2
        client = DesktopClient(workdir, port, args.fresh)
        ctl = Ctl(args.messengerctl, port, workdir)
        line = ctl.wait(lambda l: l.startswith("lxmf.delivery destination:"), 30)
        if line is None:
            print("messengerctl did not start", file=sys.stderr)
            return 2
        ours = bytes.fromhex(line.split(":", 1)[1].strip())
        theirs = client.destination
        results["our_destination"] = ours.hex()
        results["client_destination"] = theirs.hex()
        print(f"rnsd on 127.0.0.1:{port}; ours {ours.hex()}; client {theirs.hex()}", flush=True)

        # Both sides must hear the other's announce first.
        if not wait_until(lambda: RNS.Identity.recall(ours), args.announce_timeout):
            print("The client never heard our announce", file=sys.stderr)
            return 2
        peer_line = ctl.wait(lambda l: f"PEER {theirs.hex()}" in l, args.announce_timeout)
        if peer_line is None:
            print("messengerctl never heard the client's announce", file=sys.stderr)
            return 2
        results["announces"]["client_seen_by_us"] = peer_line
        results["announces"]["client_app_data"] = client.core.message_router.get_announce_app_data(theirs).hex()
        our_app_data = RNS.Identity.recall_app_data(ours)
        results["announces"]["our_app_data"] = our_app_data.hex() if our_app_data else None
        results["announces"]["our_app_data_decoded"] = jsonable(msgpack.unpackb(our_app_data)) if our_app_data else None
        results["announces"]["our_name_seen_by_client"] = LXMF.display_name_from_app_data(our_app_data)
        results["announces"]["our_stamp_cost_seen_by_client"] = LXMF.stamp_cost_from_app_data(our_app_data)
        results["announces"]["our_compression_support_seen_by_client"] = LXMF.compression_support_from_app_data(our_app_data)
        results["announces"]["client_peer_display_name_for_us"] = client.core.peer_display_name(ours)

        cases = results["cases"]
        timeout = args.case_timeout

        def from_client(name, text, how="send_message", title="", method=None, shown=True):
            """Sends one message from the client and checks what our client reports."""
            print(f"- {name}", flush=True)
            start = ctl.mark()
            before = client.outbound_count()
            if how == "send_message":
                ok = client.core.send_message(text, ours, False)
            elif how == "telemetry":
                # The client sends telemetry only when it changed since the last successful send.
                client.core.config["telemetry_s_information_text"] = f"The client interop telemetry {time.time():.0f}"
                client.core.update_telemetry()
                ok = client.core.send_latest_telemetry(to_addr=ours)
            else:  # The client's router, with the fields the client attaches
                destination = RNS.Destination(RNS.Identity.recall(ours), RNS.Destination.OUT,
                                              RNS.Destination.SINGLE, "lxmf", "delivery")
                lxm = LXMF.LXMessage(destination, client.core.lxmf_destination, text, title=title,
                                     desired_method=method, fields=client.core.get_message_fields(ours) or {})
                client.core.message_router.handle_outbound(lxm)
                ok = True
            lxm = wait_until(lambda: client.last_outbound(before), 10, 0.1)
            case = {"case": name, "direction": "The client -> ours", "how": how, "send_result": ok}
            if lxm is None:
                case.update(outcome="FAIL", reason="The client did not hand a message to its router")
                cases.append(case)
                return case
            message_hash = lxm.hash.hex()
            case["hash"] = message_hash
            case["fields_sent"] = describe_fields(lxm.fields)
            case["title_sent"] = lxm.title.decode("utf-8", "replace")
            received = ctl.wait(lambda l: f"hash={message_hash}" in l and " RECEIVED " in l, timeout if shown else 10, start)
            delivered = wait_until(lambda: lxm.state in (LXMF.LXMessage.DELIVERED, LXMF.LXMessage.FAILED,
                                                         LXMF.LXMessage.REJECTED), timeout)
            case["client_state"] = STATE_NAMES.get(lxm.state, lxm.state)
            case["client_method"] = METHOD_NAMES.get(lxm.method, lxm.method)
            case["client_representation"] = REPRESENTATION_NAMES.get(lxm.representation, lxm.representation)
            case["packed_size"] = len(lxm.packed) if lxm.packed else None
            problems = []
            if not shown:
                ignored = ctl.wait(lambda l: message_hash in l and "carries no text" in l, 5, start)
                case["our_handling"] = ignored.split(" ", 2)[2] if ignored else None
                if received is not None:
                    problems.append("our client showed a message without text")
                if ignored is None:
                    problems.append("no log line about the ignored message")
            elif received is None:
                problems.append("our client reported no RECEIVED event")
            else:
                match = RECEIVED.match(received)
                if match is None:
                    problems.append("RECEIVED line not parsed")
                else:
                    _, source, signature, _, got_title, got_content = match.groups()
                    case["our_signature"] = signature
                    case["our_title"] = got_title
                    case["our_content_sha256_matches"] = sha(got_content) == sha(lxm.content)
                    case["our_content_length"] = len(got_content.encode("utf-8"))
                    if source != theirs.hex():
                        problems.append(f"source {source}")
                    if signature != "valid":
                        problems.append(f"signature {signature}")
                    if not case["our_content_sha256_matches"]:
                        problems.append("content differs")
                    if got_title != lxm.title.decode("utf-8"):
                        problems.append("title differs")
            if lxm.state != LXMF.LXMessage.DELIVERED:
                problems.append(f"The client state {case['client_state']} (no delivery proof)")
            row = client.db_row(lxm.hash)
            case["client_db"] = row
            case["outcome"] = "PASS" if not problems else "FAIL"
            if problems:
                case["reason"] = "; ".join(problems)
            cases.append(case)
            print(f"  {case['outcome']} {case.get('reason', '')}", flush=True)
            return case

        def from_ours(name, text, stamp_cost=None):
            """Sends one message with messengerctl and checks what the client stores."""
            print(f"- {name}", flush=True)
            start = ctl.mark()
            ctl.command(f"send {theirs.hex()} {text}")
            command = ctl.wait(lambda l: " COMMAND send " in l, 10, start)
            case = {"case": name, "direction": "ours -> client", "content_length": len(text.encode("utf-8"))}
            if command is None:
                case.update(outcome="FAIL", reason="messengerctl did not accept the command")
                cases.append(case)
                return case
            short_id = command.split(" COMMAND send ")[1].split()[0]
            outcome_line = ctl.wait(lambda l: f"OUTBOUND {short_id} " in l and ("DELIVERED" in l or "FAILED" in l),
                                    timeout, start)
            observed = client.wait_observed(sha(text), 5 if outcome_line else 1)
            case["our_outcome"] = outcome_line.split(f"OUTBOUND {short_id} ", 1)[1] if outcome_line else "no outcome"
            case["our_events"] = [l.split(" ", 1)[1] for l in ctl.lines[start:] if f"OUTBOUND {short_id}" in l]
            case["client_received"] = observed
            problems = []
            if not outcome_line or "DELIVERED" not in outcome_line:
                problems.append(f"our client: {case['our_outcome']}")
            if observed is None:
                problems.append("The client did not deliver the message to its app")
            else:
                case["client_db"] = client.db_row(bytes.fromhex(observed["hash"]))
                if not observed["signature_validated"]:
                    problems.append(f"The client signature not validated ({observed['unverified_reason']})")
                if observed["source"] != ours.hex():
                    problems.append("source differs")
                if stamp_cost is not None and not observed["stamp_valid"]:
                    problems.append("stamp not valid")
            case["outcome"] = "PASS" if not problems else "FAIL"
            if problems:
                case["reason"] = "; ".join(problems)
            cases.append(case)
            print(f"  {case['outcome']} {case.get('reason', '')}", flush=True)
            return case

        emoji = "Emoji test: \U0001F44B\U0001F3FD \U0001F9D1\u200D\U0001F680 \U0001F1EE\U0001F1F9 \u2764\uFE0F done"
        combining = "Combining marks: e\u0301 n\u0303 a\u0308 o\u0328\u0304 Z\u0335\u0321 done"
        rtl = "RTL test: \u05e9\u05dc\u05d5\u05dd and \u0645\u0631\u062d\u0628\u0627 inside English text"

        # The client -> ours.
        from_client("short text (Send button)", "Hello from the client, a short text.")
        from_client("short text, OPPORTUNISTIC (router)", "Short opportunistic message from the client's router.",
                      how="router", method=LXMF.LXMessage.OPPORTUNISTIC)
        from_client("multi-line text", "First line from the client\nSecond line\nThird line")
        from_client("long text 6 KB", long_text(6000, "sb6k"))
        from_client("long text 16 000 B", long_text(16000, "sb16k"))
        from_client("long text 40 KB (above our send limit)", long_text(40000, "sb40k"))
        from_client("unicode emoji", emoji)
        from_client("unicode combining marks", combining)
        from_client("unicode RTL", rtl)
        from_client("title (router, client fields)", "Message with a title from the client's router.",
                      how="router", title="Interop title \u2713", method=LXMF.LXMessage.DIRECT)
        from_client("markdown renderer field", "#!md\n**Bold** and _italic_ text from the client.")
        from_client("BBCode renderer field", "[b]Bold[/b] text from the client.")
        client.core.trusted_conversation(ours)
        client.core.send_telemetry_in_conversation(ours)
        client.core.update_telemetry()
        from_client("telemetry + appearance, trusted (ticket when due)", "Message with telemetry from the client.")
        from_client("telemetry-only message (empty text)", "", how="telemetry", shown=False)
        client.core.untrusted_conversation(ours)
        client.core.no_telemetry_in_conversation(ours)

        # Ours -> the client.
        from_ours("short text", "Hello from RNSKit, a short text.")
        from_ours("long text 6 KB", long_text(6000, "us6k"))
        from_ours("long text 16 000 B", long_text(16000, "us16k"))
        from_ours("unicode emoji", emoji + " (ours)")
        from_ours("unicode combining marks", combining + " (ours)")
        from_ours("unicode RTL", rtl + " (ours)")

        # Inbound stamp cost on the client.
        print(f"- The client requires stamp cost {args.stamp_cost}", flush=True)
        client.core.config["lxmf_require_stamps"] = True
        client.core.config["lxmf_inbound_stamp_cost"] = args.stamp_cost
        client.core.save_configuration(no_thread=True)
        start = ctl.mark()
        client.core.lxmf_announce()
        stamped_peer = ctl.wait(lambda l: f"PEER {theirs.hex()}" in l, 60, start)
        results["announces"]["client_stamped_seen_by_us"] = stamped_peer
        results["announces"]["client_stamped_app_data"] = client.core.message_router.get_announce_app_data(theirs).hex()
        results["announces"]["client_stamped_app_data_decoded"] = jsonable(
            msgpack.unpackb(client.core.message_router.get_announce_app_data(theirs)))
        time.sleep(2)
        from_ours(f"short text, stamp cost {args.stamp_cost}", "Stamped short text from RNSKit.", args.stamp_cost)
        from_ours(f"long text 6 KB, stamp cost {args.stamp_cost}", long_text(6000, "us6k-stamped"), args.stamp_cost)
        results["client_enforces_stamps"] = getattr(client.core.message_router, "_enforce_stamps", None)
        client.core.config["lxmf_require_stamps"] = False
        client.core.config["lxmf_inbound_stamp_cost"] = None
        client.core.save_configuration(no_thread=True)
        client.core.lxmf_announce()
        time.sleep(3)

        results["announces"]["client_announce_rows"] = jsonable(
            [a for a in (client.core._db_announces() or []) if a["dest"] == ours])
        failed = [case for case in cases if case["outcome"] != "PASS"]
        print("\n{:<52} {:<18} {}".format("case", "direction", "outcome"))
        for case in cases:
            print("{:<52} {:<18} {} {}".format(case["case"], case["direction"], case["outcome"], case.get("reason", "")))
        return 1 if failed else 0
    finally:
        with open(os.path.join(workdir, "results.json"), "w", encoding="utf-8") as out:
            json.dump(results, out, indent=2, ensure_ascii=False)
        if ctl is not None:
            ctl.stop()
        rnsd.terminate()
        try:
            rnsd.wait(timeout=10)
        except subprocess.TimeoutExpired:
            rnsd.kill()


def _port_open(port):
    """Whether something listens on 127.0.0.1:port."""
    try:
        with socket.create_connection(("127.0.0.1", port), timeout=1):
            return True
    except OSError:
        return False


def main():
    """Parses the arguments, runs the test, and exits with its code."""
    parser = argparse.ArgumentParser(description="Desktop LXMF client <-> messengerctl interoperability test")
    parser.add_argument("--messengerctl", required=True, help="path of the messengerctl binary")
    parser.add_argument("--workdir", required=True, help="state and log directory (keep it outside synced folders)")
    parser.add_argument("--port", type=int, default=0, help="TCP port of the private rnsd (default: a free one)")
    parser.add_argument("--stamp-cost", type=int, default=8, help="inbound stamp cost the client requires in phase 2")
    parser.add_argument("--case-timeout", type=float, default=120, help="seconds to wait for each message")
    parser.add_argument("--announce-timeout", type=float, default=600, help="seconds to wait for the first announces")
    parser.add_argument("--fresh", action="store_true", help="delete the client's and rnsd's state first")
    args = parser.parse_args()
    code = run(args)
    sys.stdout.flush()
    os._exit(code)


if __name__ == "__main__":
    main()
