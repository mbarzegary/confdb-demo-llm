"""Small helpers shared by the demo-llm-manager hooks and CLI.

Everything goes through snapctl, so this only works inside the snap
(hooks, apps, or `snap run --shell demo-llm-manager.sh`).
"""

import datetime
import json
import os
import subprocess
import sys

LOG_FILE = os.path.join(os.environ.get("SNAP_COMMON", "/tmp"), "hooks.log")


def log(msg):
    """Append a line to $SNAP_COMMON/hooks.log and print it (shows in `snap tasks`)."""
    who = os.environ.get("SNAP_INSTANCE_NAME", "?")
    line = f"{datetime.datetime.now().isoformat(timespec='seconds')} [{who}] {msg}"
    print(line, file=sys.stderr)
    try:
        with open(LOG_FILE, "a") as f:
            f.write(line + "\n")
    except OSError:
        pass


def view_get(plug, path=None, previous=False):
    """Return the data visible through a confdb plug as a Python object.

    Returns {} (or None for a path) when nothing is stored yet.
    """
    cmd = ["snapctl", "get", "--view"]
    if previous:
        cmd.append("--previous")
    cmd += ["-d", f":{plug}"]
    proc = subprocess.run(cmd, capture_output=True, text=True)
    if proc.returncode != 0 or not proc.stdout.strip():
        data = {}
    else:
        data = json.loads(proc.stdout)
    if path is None:
        return data
    for part in path.split("."):
        if not isinstance(data, dict) or part not in data:
            return None
        data = data[part]
    return data


def view_set(plug, values):
    """Set several paths at once; values are sent as JSON (-t)."""
    args = [f"{path}={json.dumps(value)}" for path, value in values.items()]
    subprocess.run(["snapctl", "set", "--view", "-t", f":{plug}"] + args, check=True)


def view_unset(plug, *paths):
    subprocess.run(["snapctl", "unset", "--view", f":{plug}"] + list(paths), check=True)


def fail(msg):
    """Reject the ongoing confdb transaction (only valid in change-view hooks)."""
    log(f"REJECT: {msg}")
    subprocess.run(["snapctl", "fail", msg])
    sys.exit(1)
