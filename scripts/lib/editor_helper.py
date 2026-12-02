#!/usr/bin/env python3
"""Non-interactive "editor" for `snapcraft edit-confdb-schema`.

snapcraft opens the schema template in $EDITOR. This helper is used as that
editor: it keeps the template's header lines (account-id, name, revision...)
and replaces everything from `views:` / `body:` onward with the rendered
segment in $DEMO_LLM_SEGMENT.

If snapcraft's template format changes, run the command without this helper
and paste build/demo-llm.store.yaml by hand.
"""

import os
import sys

target = sys.argv[-1]
segment_path = os.environ.get("DEMO_LLM_SEGMENT")
if not segment_path:
    sys.exit("DEMO_LLM_SEGMENT is not set")

with open(target) as f:
    template = f.read().splitlines()
with open(segment_path) as f:
    segment = f.read().rstrip("\n")

head = []
for line in template:
    if line.startswith("views:") or line.startswith("body:"):
        break
    head.append(line)

with open(target, "w") as f:
    f.write("\n".join(head + [segment]) + "\n")
