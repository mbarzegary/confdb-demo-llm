#!/usr/bin/env bash
# Check the machine is ready for the demo and enable the confdb feature flag.
# shellcheck source=common.sh
. "$(dirname "$0")/common.sh"

bold "snapd"
run snap version
info "confdb is experimental and changes between releases: use the newest snapd."
info "If something fails later, try: sudo snap refresh snapd --edge"

bold "confdb feature flag"
if [ "$(snap get system experimental.confdb 2>/dev/null || true)" != "true" ]; then
  run sudo snap set system experimental.confdb=true
fi
info "experimental.confdb=$(snap get system experimental.confdb)"

bold "tools"
need snapcraft "Install it: sudo snap install snapcraft --classic"
need python3 "Install it: sudo apt install python3"
need curl "Install it: sudo apt install curl"
if python3 -c 'import yaml' 2>/dev/null; then
  info "YAML parser: python3-yaml"
elif command -v yq >/dev/null 2>&1; then
  info "YAML parser: yq"
else
  die "need python3-yaml or yq to render the schema: sudo apt install python3-yaml (or sudo snap install yq)"
fi
info "snapcraft $(snapcraft --version 2>/dev/null | awk '{print $2}')"

bold "build backend"
if snap list lxd >/dev/null 2>&1; then
  info "LXD is installed (snapcraft's default build backend)"
else
  warn "LXD not found. Install and initialise it (sudo snap install lxd && sudo lxd init --auto),"
  warn "or build with SNAPCRAFT_ARGS=--destructive-mode on a throwaway Ubuntu 24.04 machine."
fi

bold "store login (needed for your account ID and signing key)"
if snapcraft whoami >/dev/null 2>&1; then
  snapcraft whoami | grep -E '^(username|id):' || true
else
  warn "not logged in: run 'snapcraft login'"
fi

info "next: scripts/01-configure.sh"
