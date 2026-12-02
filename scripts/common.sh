# shellcheck shell=bash disable=SC2034  # variables are used by the scripts that source this file
# Shared helpers for the numbered scripts. Source it, don't run it.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="${BUILD_DIR:-$REPO_ROOT/build}"
CONFIG="$REPO_ROOT/config.env"
SCHEMA_NAME="demo-llm"
SCHEMA_SRC="$REPO_ROOT/confdb/demo-llm-schema.yaml"
MANAGER="demo-llm-manager"
RUNNER="demo-llm-runner"

bold() { printf '\033[1m%s\033[0m\n' "$*"; }
info() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mwarning:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; exit 1; }

# print a command, then run it
run() { printf '\033[2m$ %s\033[0m\n' "$*"; "$@"; }

need() { command -v "$1" >/dev/null 2>&1 || die "'$1' is required. $2"; }

load_config() {
  [ -f "$CONFIG" ] || die "config.env not found: run scripts/01-configure.sh first"
  # shellcheck source=/dev/null
  . "$CONFIG"
  : "${ACCOUNT_ID:?ACCOUNT_ID missing in config.env}"
  : "${KEY_NAME:?KEY_NAME missing in config.env}"
  VIEW_PREFIX="$ACCOUNT_ID/$SCHEMA_NAME"
}

# wait for Enter between demo steps when PAUSE=1
pause() { if [ "${PAUSE:-0}" = 1 ]; then read -r -p "press Enter to continue " _; fi; }
