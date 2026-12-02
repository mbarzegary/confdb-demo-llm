#!/usr/bin/env bash
# Install the locally built snaps and connect their confdb plugs.
#
# Locally built snaps are installed with --dangerous: they have no publisher,
# so confdb plugs do NOT auto-connect. We connect them by hand here.
# (Snaps from the Store auto-connect when published by the schema's account.)
# shellcheck source=common.sh
. "$(dirname "$0")/common.sh"
load_config

# shellcheck disable=SC2012  # snap file names are simple
latest() { ls -1t "$BUILD_DIR"/"$1"_*.snap 2>/dev/null | head -n1; }
manager_snap="$(latest "$MANAGER")"; runner_snap="$(latest "$RUNNER")"
[ -n "$manager_snap" ] && [ -n "$runner_snap" ] || die "snaps not found in $BUILD_DIR: run scripts/03-build.sh"

# the manager first: it is the custodian the runner's first read needs
run sudo snap install --dangerous "$manager_snap"
run sudo snap install --dangerous "$runner_snap"

for plug in llm-admin llm-runtime llm-status; do
  run sudo snap connect "$MANAGER:$plug"
done
for plug in llm-runtime llm-status llm-status-provider; do
  run sudo snap connect "$RUNNER:$plug"
done

bold "connections"
snap connections "$MANAGER" | grep -E 'Interface|confdb' || true
snap connections "$RUNNER"  | grep -E 'Interface|confdb' || true
info "next: scripts/05-demo.sh"
