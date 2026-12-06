#!/bin/bash
# Start everything now (agents also start automatically at login once installed).
. "$(dirname "$0")/lib.sh"
LA_DIR="$HOME/Library/LaunchAgents"
for a in caffeinate ws-scrcpy watchdog; do
  lbl="$(label "$a")"
  plist="$LA_DIR/$lbl.plist"
  [ -f "$plist" ] || { echo "$lbl not installed — run ./install.sh"; exit 1; }
  if agent_loaded "$a"; then
    launchctl kickstart "gui/$UID_NUM/$lbl"
  else
    launchctl bootstrap "gui/$UID_NUM" "$plist"
  fi
  echo "started $lbl"
done
