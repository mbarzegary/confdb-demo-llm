#!/usr/bin/env python3
"""Render confdb/demo-llm-schema.yaml into something snapd or snapcraft accepts.

  --format json        assertion headers + body as JSON, input for `snap sign`
  --format store-yaml  the `views:` and `body:` part, pasted into the template
                       that `snapcraft edit-confdb-schema` opens

The body (storage schema) is normalised to 2-space indentation with sorted
keys, which is the exact layout snapd expects.
"""

import argparse
import json
import shutil
import subprocess
import sys


def load_yaml(path):
    try:
        import yaml  # python3-yaml
        with open(path) as f:
            return yaml.safe_load(f)
    except ImportError:
        if not shutil.which("yq"):
            sys.exit("need python3-yaml or yq to read " + path)
        out = subprocess.run(["yq", "-o=json", path], check=True, capture_output=True, text=True).stdout
        return json.loads(out)


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--source", required=True)
    p.add_argument("--account", required=True)
    p.add_argument("--format", choices=["json", "store-yaml"], default="json")
    p.add_argument("--revision", type=int, default=1)
    p.add_argument("--timestamp", help="UTC, e.g. 2026-12-01T12:00:00Z (json format only)")
    a = p.parse_args()

    data = load_yaml(a.source)
    body = json.dumps(json.loads(data["body"]), indent=2, sort_keys=True)

    if a.format == "json":
        if not a.timestamp:
            sys.exit("--timestamp is required for --format json")
        data["account-id"] = data["authority-id"] = a.account
        data["revision"] = str(a.revision)
        data["timestamp"] = a.timestamp
        data["body"] = body
        json.dump(data, sys.stdout, indent=2)
        print()
    else:
        # JSON is valid YAML, so views can be emitted as JSON flow style
        print("views: " + json.dumps(data["views"], indent=2))
        print("body: |-")
        for line in body.splitlines():
            print("  " + line)


if __name__ == "__main__":
    main()
