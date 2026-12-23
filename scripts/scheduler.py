#!/usr/bin/env python3
"""Dispatch due one-shot SWRF500M schedule entries exactly once."""
import datetime as dt
import hashlib
import json
import os
import subprocess
import sys
import urllib.error
import urllib.request
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parents[1]
SCHEDULE = ROOT / "config/schedule.yml"
STATE = ROOT / "state/dispatched.json"
OWNER = os.environ["GITHUB_REPOSITORY"].split("/")[0]
REPO = os.environ["GITHUB_REPOSITORY"].split("/")[1]
TOKEN = os.environ["GH_TOKEN"]
API = f"https://api.github.com/repos/{OWNER}/{REPO}"


def api_post(url, payload):
    req = urllib.request.Request(
        url, data=json.dumps(payload).encode(),
        headers={"Accept": "application/vnd.github+json",
                 "Authorization": f"Bearer {TOKEN}",
                 "X-GitHub-Api-Version": "2022-11-28",
                 "Content-Type": "application/json"},
        method="POST")
    try:
        with urllib.request.urlopen(req, timeout=30) as response:
            return response.status
    except urllib.error.HTTPError as exc:
        body = exc.read().decode(errors="replace")
        raise RuntimeError(f"GitHub API {exc.code}: {body}") from exc


def main():
    now = dt.datetime.now(dt.timezone.utc)
    config = yaml.safe_load(SCHEDULE.read_text()) or {}
    entries = config.get("entries") or []
    STATE.parent.mkdir(parents=True, exist_ok=True)
    state = json.loads(STATE.read_text()) if STATE.exists() else {"dispatched": {}}
    dispatched = state.setdefault("dispatched", {})
    changed = False

    for entry_index, entry in enumerate(entries):
        if not entry or not entry.get("enabled", True):
            continue
        stamp = str(entry.get("datetime_utc", "")).replace("Z", "+00:00")
        try:
            due = dt.datetime.fromisoformat(stamp)
            if due.tzinfo is None:
                due = due.replace(tzinfo=dt.timezone.utc)
            due = due.astimezone(dt.timezone.utc)
        except ValueError:
            print(f"Skipping invalid datetime_utc: {stamp}", file=sys.stderr)
            continue

        key_source = json.dumps({"index": entry_index, "entry": entry}, sort_keys=True)\n        key = hashlib.sha256(key_source.encode()).hexdigest()[:20]
        if key in dispatched:
            continue
        age = (now - due).total_seconds()
        if age < 0:
            continue
        if age > 600:
            dispatched[key] = {"status": "expired", "datetime_utc": due.isoformat(),
                               "checked_utc": now.isoformat()}
            changed = True
            print(f"Expired missed schedule entry: {due.isoformat()}")
            continue

        area = entry.get("area") or {}
        inputs = {"scheduled_for_utc": due.strftime("%Y-%m-%dT%H:%M:%SZ"),
                  "schedule_key": key}
        if area:
            inputs.update({"center_lat": str(area["center_lat"]),
                           "center_lon": str(area["center_lon"]),
                           "square_half_width_mi": str(area.get("square_half_width_mi", 10))})
        print(f"Dispatching forecast for {due.isoformat()} ({'manual area' if area else 'MRMS max scan'})")
        api_post(f"{API}/actions/workflows/forecast.yml/dispatch",
                 {"ref": "main", "inputs": inputs})
        dispatched[key] = {"status": "dispatched", "datetime_utc": due.isoformat(),
                           "dispatched_utc": now.isoformat()}
        changed = True

    if changed:
        STATE.write_text(json.dumps(state, indent=2) + "\n")
        subprocess.run(["git", "config", "user.name", "github-actions[bot]"], check=True)
        subprocess.run(["git", "config", "user.email",
                        "41898282+github-actions[bot]@users.noreply.github.com"], check=True)
        subprocess.run(["git", "add", "state/dispatched.json"], cwd=ROOT, check=True)
        # A no-op commit is harmless; avoid failing when another process has already
        # recorded the same state.
        result = subprocess.run(["git", "commit", "-m", "Record dispatched SWRF500M schedule entries"],
                                cwd=ROOT, capture_output=True, text=True)
        if result.returncode == 0:
            subprocess.run(["git", "push"], cwd=ROOT, check=True)
        elif "nothing to commit" not in result.stdout + result.stderr:
            raise RuntimeError(result.stderr)
    else:
        print("No schedule entries due.")


if __name__ == "__main__":
    main()
