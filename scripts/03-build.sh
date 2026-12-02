#!/usr/bin/env bash
# Build both snaps with your account ID filled in.
#
#   scripts/03-build.sh              # both snaps
#   scripts/03-build.sh runner       # only one (manager | runner)
#   SNAPCRAFT_ARGS=--destructive-mode scripts/03-build.sh   # build without LXD
#
# The sources keep the placeholder YOUR_ACCOUNT_ID; the build happens on a
# copy under BUILD_DIR (default: build/), so your working tree stays clean.
# shellcheck source=common.sh
. "$(dirname "$0")/common.sh"
load_config
need snapcraft "Install it: sudo snap install snapcraft --classic"

[ $# -gt 0 ] || set -- manager runner

for t in "$@"; do
  case "$t" in manager|runner) ;; *) die "unknown snap '$t' (manager | runner)";; esac
  src="$REPO_ROOT/$t"
  work="$BUILD_DIR/src/$t"
  info "preparing $t in $work"
  rm -rf "$work"
  mkdir -p "$work"
  cp -a --no-preserve=ownership "$src/." "$work/"
  sed -i "s/YOUR_ACCOUNT_ID/$ACCOUNT_ID/g" "$work/snap/snapcraft.yaml"
  chmod +x "$work"/snap/hooks/* "$work"/src/bin/*
  # shellcheck disable=SC2086  # SNAPCRAFT_ARGS may hold several flags
  ( cd "$work" && run snapcraft pack ${SNAPCRAFT_ARGS:-} && mv -f ./*.snap "$BUILD_DIR/" )
done

ls -1 "$BUILD_DIR"/*.snap
info "next: scripts/04-install.sh"
