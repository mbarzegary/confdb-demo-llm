#!/usr/bin/env bash
# Create the demo-llm confdb-schema assertion and make it known to this device.
#
#   scripts/02-publish-schema.sh            # --local (default)
#   scripts/02-publish-schema.sh --local    # sign locally, ack on this device; nothing is uploaded
#   scripts/02-publish-schema.sh --store    # sign and upload to the Snap Store, then ack it here
#
# --local is recommended for experiments: Store schemas cannot be deleted.
# Run it again after editing confdb/demo-llm-schema.yaml: the revision is bumped.
# shellcheck source=common.sh
. "$(dirname "$0")/common.sh"
load_config
need python3 ""
mkdir -p "$BUILD_DIR"

MODE="${1:---local}"
RENDER="$REPO_ROOT/scripts/lib/render_assertion.py"
ASSERT="$BUILD_DIR/$SCHEMA_NAME.assert"

known_revision() {
  snap known confdb-schema account-id="$ACCOUNT_ID" name="$SCHEMA_NAME" 2>/dev/null \
    | awk '/^revision:/ {print $2}' | sort -n | tail -n1
}

ack_prerequisites() {
  # snapd only trusts the schema if it knows your account and signing key
  if ! snap known account account-id="$ACCOUNT_ID" | grep -q '^type: account'; then
    info "fetching your account assertion"
    snap known --remote account account-id="$ACCOUNT_ID" > "$BUILD_DIR/account.assert"
    run sudo snap ack "$BUILD_DIR/account.assert"
  fi
  local sha
  sha="$(snap keys | awk -v k="$KEY_NAME" '$1 == k {print $2}')"
  [ -n "$sha" ] || die "key '$KEY_NAME' not found in 'snap keys' (see scripts/01-configure.sh)"
  if ! snap known account-key public-key-sha3-384="$sha" | grep -q '^type: account-key'; then
    info "fetching the account-key assertion for '$KEY_NAME'"
    snap known --remote account-key public-key-sha3-384="$sha" > "$BUILD_DIR/account-key.assert"
    [ -s "$BUILD_DIR/account-key.assert" ] || die "key not registered with the Store: snapcraft register-key $KEY_NAME"
    run sudo snap ack "$BUILD_DIR/account-key.assert"
  fi
}

case "$MODE" in
  --local)
    current="$(known_revision)"
    revision=$(( ${current:-0} + 1 ))
    timestamp="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    info "rendering $SCHEMA_NAME revision $revision"
    python3 "$RENDER" --source "$SCHEMA_SRC" --account "$ACCOUNT_ID" \
      --revision "$revision" --timestamp "$timestamp" --format json > "$BUILD_DIR/$SCHEMA_NAME.json"
    info "signing with key '$KEY_NAME' (you may be asked for its passphrase)"
    snap sign -k "$KEY_NAME" "$BUILD_DIR/$SCHEMA_NAME.json" > "$ASSERT"
    ack_prerequisites
    run sudo snap ack "$ASSERT"
    ;;
  --store)
    python3 "$RENDER" --source "$SCHEMA_SRC" --account "$ACCOUNT_ID" --format store-yaml \
      > "$BUILD_DIR/$SCHEMA_NAME.store.yaml"
    info "uploading via snapcraft (the editor step is automated by scripts/lib/editor_helper.py)"
    export DEMO_LLM_SEGMENT="$BUILD_DIR/$SCHEMA_NAME.store.yaml"
    export EDITOR="$REPO_ROOT/scripts/lib/editor_helper.py"
    run snapcraft edit-confdb-schema "$ACCOUNT_ID" "$SCHEMA_NAME" --key-name="$KEY_NAME"
    snap known --remote confdb-schema account-id="$ACCOUNT_ID" name="$SCHEMA_NAME" > "$ASSERT"
    run sudo snap ack "$ASSERT"
    ;;
  *)
    die "usage: $0 [--local|--store]"
    ;;
esac

bold "schema known to this device:"
snap known confdb-schema account-id="$ACCOUNT_ID" name="$SCHEMA_NAME" | sed -n '1,/^views:/p'
info "next: scripts/03-build.sh"
