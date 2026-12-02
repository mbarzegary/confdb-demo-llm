#!/usr/bin/env bash
# Remove the demo snaps (and, by default, the confdb data they used).
#
#   scripts/99-cleanup.sh               # clear confdb data, remove snaps
#   scripts/99-cleanup.sh --keep-data   # only remove snaps
#
# What stays behind:
#   - confdb data you keep is stored by snapd, not by the snaps; it becomes
#     usable again when the snaps are reinstalled and connected
#   - the schema assertion stays known to this device (assertions cannot be
#     removed); a throwaway VM is the cleanest lab
#   - a schema uploaded with --store stays in the Store (no delete command)
# shellcheck source=common.sh
. "$(dirname "$0")/common.sh"
load_config

if [ "${1:-}" != "--keep-data" ] && snap list "$MANAGER" >/dev/null 2>&1; then
  info "clearing settings and catalog (needs the manager: it is the custodian)"
  run sudo snap unset "$VIEW_PREFIX/admin" settings catalog || warn "nothing to clear"
fi

for s in "$RUNNER" "$MANAGER"; do
  if snap list "$s" >/dev/null 2>&1; then run sudo snap remove --purge "$s"; fi
done

info "build artefacts remain in $BUILD_DIR"
