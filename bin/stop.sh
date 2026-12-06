#!/bin/bash
# Stop everything until the next login (or ./bin/start.sh). LaunchAgents stay installed.
#   ./bin/stop.sh          stop watchdog, ws-scrcpy, caffeinate (MuMu keeps running)
#   ./bin/stop.sh --mumu   ...and also shut down the MuMu Android instance
. "$(dirname "$0")/lib.sh"
for a in watchdog ws-scrcpy caffeinate; do   # watchdog first so it doesn't restart the others
  lbl="$(label "$a")"
  launchctl bootout "gui/$UID_NUM/$lbl" 2>/dev/null && echo "stopped $lbl"
done
if [ "${1:-}" = "--mumu" ]; then
  with_timeout 30 "$MUMUTOOL" close "$MUMU_INDEX" >/dev/null && echo "MuMu instance $MUMU_INDEX closed"
fi
