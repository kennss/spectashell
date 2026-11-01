#!/usr/bin/env python3
# seed.py
# Author: Kennt Kim
# Created: 2026-11-01 · Last updated: 2026-11-01
#
# Purpose: the demo data the website's pictures of the SSH Client show (scripts/site-media/README.md),
# put in a recording simulator's app: hosts in two groups beside the demo host, saved port forwards,
# snippets, a trigger, and a few files of the device's own; its command history emptied. The app is stopped while this runs (shoot.sh).
#
# Usage: scripts/site-media/seed.py <the app's data container>
#
# Notes:
# - The host book and the snippets are the app's own files (Application Support/sdTerm/hosts.json and
#   snippets.json), written in the shapes it writes them (sdTermKit's HostBook and SnippetBook): dates
#   are seconds since 2001, a group's colour a hue or "gray", a snippet's hosts "id:<uuid>".
# - The demo host the app added (studio) and the device's records are kept as they are; what this adds
#   replaces what an earlier run added, found by its fixed ids, so it can run again.
# - Every address is one of 192.0.2.0/24, kept for documentation (RFC 5737): nothing real is named, and
#   nothing answers there. Only studio is connected to.

import json
import sys
import time
import uuid
from pathlib import Path

EPOCH_2001 = 978307200
NOW = time.time() - EPOCH_2001
SEEDED = uuid.UUID("5eed0000-0000-4000-8000-000000000000")


def seeded(name):
    """A fixed id for what this script adds, so a second run replaces the first."""
    return str(uuid.uuid5(SEEDED, name)).upper()


GROUPS = [("Home lab", 160), ("Work", 30)]

# label, address, user, os, kind, group
HOSTS = [
    ("gpu-box", "192.0.2.21", "sam", "ubuntu", "gpu", "Home lab"),
    ("nas", "192.0.2.30", "admin", "truenas", "nas", "Home lab"),
    ("pi-garage", "192.0.2.44", "pi", "raspbian", "raspberryPi", "Home lab"),
    ("api-01", "192.0.2.61", "deploy", "debian", None, "Work"),
    ("web-01", "192.0.2.62", "deploy", "debian", None, "Work"),
    ("db-replica", "192.0.2.70", "postgres", "rocky", "database", "Work"),
]

# host label, remote port, label, starts with the connection
FORWARDS = [
    ("studio", 5173, "aurora dev server", True),
    ("gpu-box", 8188, "ComfyUI", False),
    ("gpu-box", 6006, "TensorBoard", False),
]

# group, name, text
SNIPPETS = [
    ("GPU", "Watch GPU memory", "watch -n1 nvidia-smi"),
    ("GPU", "Tail the training log", "tail -f ~/vit-train/run-14.log"),
    ("Web", "Restart dev server", "npm run dev"),
    ("Web", "Deploy ledger-api", "./deploy.sh"),
    ("Docker", "Clean Docker", "docker system prune -f"),
    ("Logs", "Errors in the last hour", "journalctl -p err --since '1 hour ago'"),
]

# The device's own files, beside the host's in SFTP.
FILES = {
    "aurora-screens/today.png": b"",
    "aurora-screens/radar.png": b"",
    "datasets/imagenet-val-subset.tar": b"\0" * 4096,
    "notes.md": b"# Notes\n\n- run 14: lr 3e-4, cosine\n",
    "release-notes.md": b"# ledger-api 2.4\n\n- faster tests\n",
}


def main(container: Path):
    support = container / "Library/Application Support/sdTerm"
    book_path = support / "hosts.json"
    book = json.loads(book_path.read_text())
    studio = next(h for h in book["hosts"] if h["label"] == "studio")

    ours = {seeded(f"group:{name}") for name, _ in GROUPS} | {seeded(f"host:{h[0]}") for h in HOSTS}
    book["groups"] = [g for g in book.get("groups", []) if g["id"] not in ours]
    book["hosts"] = [h for h in book["hosts"] if h["id"] not in ours]
    for name, hue in GROUPS:
        book["groups"].append({"id": seeded(f"group:{name}"), "name": name, "colour": hue, "jump": "",
                               "created": NOW - 86400 * 20, "modified": NOW - 86400 * 20})
    for label, address, user, os_name, kind, group in HOSTS:
        host = {key: value for key, value in studio.items()
                if key not in ("id", "machine", "groupID", "kind", "os", "system", "platform")}
        host.update({"id": seeded(f"host:{label}"), "label": label, "address": address, "user": user, "port": 22,
                     "os": os_name, "system": "Linux", "machine": "", "groupID": seeded(f"group:{group}"),
                     "created": NOW - 86400 * 18, "modified": NOW - 86400 * 18})
        if kind:
            host["kind"] = kind
        book["hosts"].append(host)

    ids = {h["label"]: h["id"] for h in book["hosts"]}
    book["forwards"] = [f for f in book.get("forwards", [])
                        if f["id"] not in {seeded(f"forward:{h}:{p}") for h, p, _, _ in FORWARDS}]
    for host, port, label, with_connection in FORWARDS:
        book["forwards"].append({"id": seeded(f"forward:{host}:{port}"), "hostID": ids[host], "remotePort": port,
                                 "localPort": 0, "label": label, "startsWithConnection": with_connection,
                                 "created": NOW - 86400 * 9, "modified": NOW - 86400 * 9})
    book_path.write_text(json.dumps(book, indent=2, ensure_ascii=False))

    snippets_path = support / "snippets.json"
    snippets = {"snippets": []}
    for order, (group, name, text) in enumerate(SNIPPETS):
        snippets["snippets"].append({"id": seeded(f"snippet:{name}"), "name": name, "text": text,
                                     "pressReturn": True, "hosts": [], "group": group, "order": float(order),
                                     "created": NOW - 86400 * 7, "modified": NOW - 86400 * 7})
    snippets_path.write_text(json.dumps(snippets, indent=2, ensure_ascii=False))

    # A trigger of the user's own, for the trigger's scene: a run's loss gone to nan.
    triggers_path = support / "triggers.json"
    triggers = json.loads(triggers_path.read_text()) if triggers_path.exists() else {"triggers": []}
    nan = {"id": seeded("trigger:nan"), "name": "Loss is NaN", "pattern": "loss: ?nan", "highlight": True,
           "notify": True, "created": NOW - 86400 * 5, "modified": NOW - 86400 * 5}
    triggers["triggers"] = [t for t in triggers["triggers"] if t["id"] != nan["id"]] + [nan]
    triggers_path.write_text(json.dumps(triggers, indent=2, ensure_ascii=False))

    # History from these recordings' own commands only: the stills' test runs its own.
    (support / "history.json").unlink(missing_ok=True)

    documents = container / "Documents"
    for name, data in FILES.items():
        path = documents / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
    print(f"seed: {len(HOSTS)} hosts in {len(GROUPS)} groups, {len(FORWARDS)} forwards, {len(SNIPPETS)} snippets, "
          f"a trigger, {len(FILES)} files")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("usage: seed.py <the app's data container>")
    main(Path(sys.argv[1]))
