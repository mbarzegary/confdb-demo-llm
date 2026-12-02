#!/usr/bin/env bash
# Follow the hook logs of both snaps and the runner daemon, side by side.
# Run it in a second terminal while you use the demo.
# shellcheck source=common.sh
. "$(dirname "$0")/common.sh"
info "Ctrl+C to stop"
sudo touch "/var/snap/$MANAGER/common/hooks.log" "/var/snap/$RUNNER/common/hooks.log"
exec sudo tail -n 0 -F "/var/snap/$MANAGER/common/hooks.log" "/var/snap/$RUNNER/common/hooks.log"
