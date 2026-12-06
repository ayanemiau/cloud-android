#!/bin/bash
# selfhost-android uninstaller.
#   ./uninstall.sh           remove LaunchAgents, stop services, turn off tailscale serve, revert firewall
#   ./uninstall.sh --purge   ...and also: uninstall Homebrew packages that install.sh added,
#                            delete the ws-scrcpy checkout/build, logs, state, and scrcpy-server.jar on the device
# Nothing outside this folder is left behind except what you chose to keep. MuMu's own settings are never modified.
set -uo pipefail
LOG_TAG=uninstall
. "$(cd "$(dirname "$0")" && pwd)/bin/lib.sh"

PURGE=0
[ "${1:-}" = "--purge" ] && PURGE=1
AGENTS=(watchdog ws-scrcpy caffeinate)
LA_DIR="$HOME/Library/LaunchAgents"
step() { printf '\n==> %s\n' "$*"; }

step "LaunchAgents"
for a in "${AGENTS[@]}"; do
  lbl="$(label "$a")"
  launchctl bootout "gui/$UID_NUM/$lbl" 2>/dev/null && echo "  unloaded $lbl"
  rm -f "$LA_DIR/$lbl.plist"
done
pkill -f "$WS_SCRCPY_DIR/dist" 2>/dev/null || true
pkill -f "ws-scrcpy/dist.*index.js" 2>/dev/null || true

step "Tailscale serve"
if [ -x "$TAILSCALE" ] && "$TAILSCALE" serve status 2>/dev/null | grep -q "127.0.0.1:$WS_PORT"; then
  "$TAILSCALE" serve --https=443 off && echo "  https:443 -> 127.0.0.1:$WS_PORT removed"
else
  echo "  nothing to remove"
fi

step "Firewall"
if [ -f "$STATE_DIR/firewall.prev" ]; then
  echo "  reverting (needs your password)"
  sudo "$ROOT/bin/firewall.sh" revert
else
  echo "  not applied by us — nothing to revert"
fi

step "adb"
serial="127.0.0.1:$(adb_port)"
if [ "$PURGE" = 1 ] && [ "$(adb_state "$serial")" = device ]; then
  with_timeout 10 "$ADB" -s "$serial" shell rm -f /data/local/tmp/scrcpy-server.jar && echo "  removed scrcpy-server.jar from device"
fi
[ -x "$ADB" ] && with_timeout 5 "$ADB" disconnect "$serial" >/dev/null 2>&1
[ -x "$ADB" ] && with_timeout 5 "$ADB" kill-server >/dev/null 2>&1
echo "  disconnected, adb server stopped"

if [ "$PURGE" = 1 ]; then
  step "Homebrew packages installed by install.sh"
  if [ -s "$STATE_DIR/installed-by-us.txt" ]; then
    while IFS=: read -r kind name; do
      [ -n "$name" ] || continue
      echo "  brew uninstall $name"
      if [ "$kind" = cask ]; then brew uninstall --cask "$name"; else brew uninstall "$name"; fi
    done < "$STATE_DIR/installed-by-us.txt"
  else
    echo "  none recorded"
  fi
  step "Build, logs, state"
  rm -rf "$WS_SCRCPY_DIR" "$LOG_DIR" "$STATE_DIR"
  echo "  removed. You can now delete $ROOT itself."
fi

step "Done"
echo "Not changed by this project (nothing to restore): pmset / energy settings, MuMu settings, router."
