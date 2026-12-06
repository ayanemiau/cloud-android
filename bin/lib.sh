#!/bin/bash
# Shared helpers. Source me: . "$(dirname "$0")/lib.sh"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../config/settings.env
. "$ROOT/config/settings.env"
export PATH="/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
LOG_DIR="$ROOT/logs"
STATE_DIR="$ROOT/state"
mkdir -p "$LOG_DIR" "$STATE_DIR"
UID_NUM="$(id -u)"

log() { printf '%s [%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "${LOG_TAG:-sa}" "$*"; }

# run with a timeout (macOS has no coreutils `timeout`): with_timeout SECS cmd...
with_timeout() { local t="$1"; shift; perl -e 'alarm shift; exec @ARGV or exit 127' "$t" "$@"; }

# JSON field from `mumutool info N`  ->  mumu_field adb_port
mumu_info() { with_timeout 15 "$MUMUTOOL" info "$MUMU_INDEX" 2>/dev/null; }
mumu_field() {
  local json="$1" key="$2"
  printf '%s' "$json" | plutil -extract "return.$key" raw -o - - 2>/dev/null
}

mumu_player_running() { pgrep -xq MuMuPlayer; }
mumu_emulator_running() { pgrep -f "MuMuEmulator --index $MUMU_INDEX( |$)" >/dev/null; }

adb_port() {
  local p
  p="$(mumu_field "$(mumu_info)" adb_port)"
  [[ "$p" =~ ^[0-9]+$ ]] && echo "$p" || echo "$MUMU_ADB_PORT_FALLBACK"
}

adb_state() { with_timeout 8 "$ADB" -s "$1" get-state 2>/dev/null || true; }

label() { echo "$LABEL_PREFIX.$1"; }
agent_loaded() { launchctl print "gui/$UID_NUM/$(label "$1")" >/dev/null 2>&1; }

truncate_big_logs() {
  local f
  for f in "$LOG_DIR"/*.log; do
    [ -f "$f" ] || continue
    if [ "$(stat -f %z "$f")" -gt "$LOG_MAX_BYTES" ]; then
      tail -c 200000 "$f" > "$f.tmp" && cat "$f.tmp" > "$f" && rm -f "$f.tmp"
    fi
  done
}
