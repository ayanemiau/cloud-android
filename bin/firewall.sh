#!/bin/bash
# Block inbound network connections to MuMu (its adbd listens on *:16384 / *:5555 with no auth).
# Loopback (127.0.0.1) is not filtered by the macOS application firewall, so local adb keeps working.
#
#   sudo ./bin/firewall.sh apply    # enable app firewall + block MuMu apps (saves previous state)
#   sudo ./bin/firewall.sh revert   # restore previous global state + remove MuMu entries
#   ./bin/firewall.sh status
set -euo pipefail

FW=/usr/libexec/ApplicationFirewall/socketfilterfw
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
STATE_DIR="$ROOT/state"
STATE_FILE="$STATE_DIR/firewall.prev"
APPS=(
  "/Applications/MuMuPlayer.app/Contents/MacOS/MuMuEmulator.app"
  "/Applications/MuMuPlayer.app"
)

need_root() { [ "$(id -u)" -eq 0 ] || { echo "run with sudo: sudo $0 $1" >&2; exit 1; }; }

case "${1:-status}" in
  apply)
    need_root apply
    mkdir -p "$STATE_DIR"
    if [ ! -f "$STATE_FILE" ]; then
      if $FW --getglobalstate | grep -q "enabled"; then echo on > "$STATE_FILE"; else echo off > "$STATE_FILE"; fi
      chown "${SUDO_UID:-0}:${SUDO_GID:-0}" "$STATE_DIR" "$STATE_FILE" 2>/dev/null || true
    fi
    $FW --setglobalstate on
    for a in "${APPS[@]}"; do
      [ -e "$a" ] || continue
      $FW --add "$a" >/dev/null || true
      $FW --blockapp "$a"
    done
    ;;
  revert)
    need_root revert
    for a in "${APPS[@]}"; do
      $FW --remove "$a" >/dev/null 2>&1 || true
    done
    if [ -f "$STATE_FILE" ] && [ "$(cat "$STATE_FILE")" = "off" ]; then
      $FW --setglobalstate off
    fi
    rm -f "$STATE_FILE"
    ;;
  status)
    $FW --getglobalstate
    for a in "${APPS[@]}"; do $FW --getappblocked "$a" 2>/dev/null || true; done
    ;;
  *) echo "usage: $0 apply|revert|status" >&2; exit 2 ;;
esac
