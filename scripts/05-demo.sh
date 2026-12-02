#!/usr/bin/env bash
# Guided walkthrough with the mock engine (no model download).
#
#   scripts/05-demo.sh           # run straight through
#   PAUSE=1 scripts/05-demo.sh   # stop after each step
#
# Tip: in a second terminal run scripts/watch-hooks.sh to see every hook fire.
# shellcheck source=common.sh
. "$(dirname "$0")/common.sh"
load_config
M="$MANAGER"

initial_changes="$(LC_ALL=C snap changes)"
first_change="$(printf '%s\n' "$initial_changes" | awk '$1 ~ /^[0-9]+$/ && $1 > max {max=$1} END {print max+0}')"

show_changes() {
  local changes summary failed id
  bold "8. What snapd did during this demo run"
  changes="$(LC_ALL=C snap changes)" || return
  summary="$(printf '%s\n' "$changes" | awk -v first="$first_change" -v prefix="$VIEW_PREFIX/" '
    NR == 1 {print; next}
    $1 ~ /^[0-9]+$/ && $1 + 0 > first && index($0, "confdb through \"" prefix) {print}
  ')" || return
  printf '%s\n' "$summary"
  info "immediate schema rejections may have no change entry; their errors appear above"
  failed="$(printf '%s\n' "$summary" | awk '$2 == "Error" {print $1}')" || return
  while IFS= read -r id; do
    [ -n "$id" ] || continue
    info "tasks and rejection details for failed change $id"
    run snap tasks "$id" || return
  done <<< "$failed"
}

finish() {
  local result=$?
  trap - EXIT
  if ! show_changes; then
    warn "could not display the complete change summary"
    if [ "$result" -eq 0 ]; then result=1; fi
  fi
  if [ "$result" -eq 0 ]; then
    bold "Done. Next: scripts/99-cleanup.sh"
  else
    warn "demo stopped with exit status $result; the summary above covers changes so far"
  fi
  exit "$result"
}
trap finish EXIT

# runs a command that is EXPECTED to fail, and shows snapd's error
expect_fail() {
  printf '\033[2m$ %s\033[0m\n' "$*"
  if "$@"; then warn "expected this to be rejected, but it succeeded"; else info "rejected, as expected"; fi
}

bold "1. Start state: nothing selected, the runner reports 'stopped'"
info "reading the status view makes snapd run the runner's load-view hook"
run sudo "$M" status
pause

bold "2. Add two mock models to the catalog (manager CLI -> admin view)"
run sudo "$M" catalog-add tiny-mock --max-context 4096 --min-memory-mb 64
run sudo "$M" catalog-add huge-mock --max-context 32768 --min-memory-mb 10000000
run sudo "$M" show
pause

bold "3. Select a model: change-view validates, observe-view notifies the runner"
run sudo "$M" use tiny-mock
info "defaults were added by the change-view hook:"
run sudo "$M" show
run sudo "$M" wait-ready --timeout 60
run sudo "$M" status
pause

bold "4. Use the model: prompts go over HTTP, not through confdb"
run sudo "$M" chat "Hello from the confdb demo"
pause

bold "5. Rejected changes (nothing reaches the runner)"
info "schema violation (max 131072), rejected by snapd before any hook runs:"
expect_fail sudo "$M" set context-length=200000
info "context larger than the model allows, rejected by change-view:"
expect_fail sudo "$M" set context-length=8192
info "not enough memory for huge-mock, rejected by change-view:"
expect_fail sudo "$M" use huge-mock
info "unknown model, rejected by change-view:"
expect_fail sudo "$M" use does-not-exist
info "removing the model that is in use, rejected by change-view:"
expect_fail sudo "$M" catalog-rm tiny-mock
pause

bold "6. A valid change: the runner restarts its engine with the new settings"
run sudo "$M" set temperature=0.2
run sudo "$M" wait-ready --timeout 60
run sudo "$M" chat "What temperature are you using?"
pause

bold "7. The admin path: the same data through 'snap set' with the full view ID"
run sudo snap set "$VIEW_PREFIX/admin" settings.enabled=false
sleep 4
run sudo snap get -d "$VIEW_PREFIX/status"
run sudo snap set "$VIEW_PREFIX/admin" settings.enabled=true
run sudo "$M" wait-ready --timeout 60
pause

