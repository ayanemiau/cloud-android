#!/bin/bash
# selfhost-android watchdog — run by launchd (KeepAlive). Every $WATCHDOG_INTERVAL s it makes sure that:
#   1. Tailscale app is running
#   2. MuMuPlayer + Android instance $MUMU_INDEX are running (starts them if not)
#   3. adb is connected to the instance (reconnects; restarts adb server if stuck)
#   4. the scrcpy server is alive on the device (restarts ws-scrcpy if not)
#   5. ws-scrcpy answers on 127.0.0.1:$WS_PORT (restarts it if not)
LOG_TAG=watchdog
. "$(dirname "$0")/lib.sh"

last_mumu_open=0
last_ws_restart=0
last_trunc=0
adb_fail=0
ws_fail=0
scrcpy_missing=0

restart_ws_scrcpy() {
  local reason="$1" now
  now=$(date +%s)
  if (( now - last_ws_restart < 60 )); then return; fi
  last_ws_restart=$now
  if agent_loaded ws-scrcpy; then
    log "restarting ws-scrcpy: $reason"
    launchctl kickstart -k "gui/$UID_NUM/$(label ws-scrcpy)" || log "kickstart failed"
  else
    log "ws-scrcpy agent not loaded (wanted restart: $reason)"
  fi
}

ensure_mumu() {
  local now info state
  now=$(date +%s)
  if mumu_emulator_running; then
    last_mumu_open=0   # booted: a later crash gets handled on the next tick, not after the cooldown
    installer_warned=0
    return 0
  fi
  if pgrep -xq MuMuInstaller; then
    # MuMu's updater/installer runs on launch after an update or an unclean exit and may wait for a click.
    if [ "${installer_warned:-0}" = 0 ]; then
      log "MuMuInstaller (update/repair) is running -> waiting; it may need a click on the Mac (see README)"
      installer_warned=1
    fi
    return 1
  fi
  if (( now - last_mumu_open < MUMU_OPEN_COOLDOWN )); then
    # Our last `open` may have been ignored (MuMuPlayer not ready yet): if the instance still reports
    # stopped/unknown after 20 s, retry now instead of waiting out the whole cooldown.
    state="$(mumu_field "$(mumu_info)" state)"
    if (( now - last_mumu_open < 20 )) || { [ -n "$state" ] && [ "$state" != stopped ]; }; then
      return 1  # still booting from our last attempt
    fi
  fi
  last_mumu_open=$now
  if ! mumu_player_running; then
    log "MuMuPlayer not running -> launching"
    open -g -a "$MUMU_APP" || log "open MuMuPlayer failed"
    for _ in $(seq 1 30); do mumu_player_running && break; sleep 1; done
  fi
  # wait until MuMuPlayer can report the instance state (`open` is ignored before that)
  for _ in $(seq 1 30); do
    [ -n "$(mumu_field "$(mumu_info)" state)" ] && break
    pgrep -xq MuMuInstaller && return 1
    sleep 1
  done
  info="$(mumu_info)"
  state="$(mumu_field "$info" state)"
  log "MuMu instance $MUMU_INDEX not running (state=${state:-unknown}) -> mumutool open $MUMU_INDEX"
  with_timeout 30 "$MUMUTOOL" open "$MUMU_INDEX" >/dev/null 2>&1 || log "mumutool open failed"
  return 1
}

ensure_adb() {
  local serial="$1" st
  st="$(adb_state "$serial")"
  if [ "$st" = "device" ]; then
    if (( adb_fail > 0 )); then log "adb $serial back online"; fi
    adb_fail=0
    return 0
  fi
  adb_fail=$((adb_fail + 1))
  log "adb $serial state='${st:-none}' (fail #$adb_fail) -> reconnect"
  with_timeout 5 "$ADB" disconnect "$serial" >/dev/null 2>&1 || true
  with_timeout 10 "$ADB" connect "$serial" 2>&1 | sed 's/^/    adb: /'
  if (( adb_fail % 6 == 0 )); then
    log "adb still failing -> restarting adb server"
    with_timeout 10 "$ADB" kill-server >/dev/null 2>&1 || true
    with_timeout 10 "$ADB" start-server >/dev/null 2>&1 || true
    with_timeout 10 "$ADB" connect "$serial" 2>&1 | sed 's/^/    adb: /'
    restart_ws_scrcpy "adb server restarted"
  fi
  [ "$(adb_state "$serial")" = "device" ]
}

check_scrcpy_server() {
  local serial="$1" booted n
  booted="$(with_timeout 8 "$ADB" -s "$serial" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')"
  [ "$booted" = "1" ] || { scrcpy_missing=0; return; }
  n="$(with_timeout 8 "$ADB" -s "$serial" shell 'ps -A -o ARGS' 2>/dev/null | grep -c '^app_process.*com.genymobile.scrcpy.Server')"
  if [ "${n:-0}" -ge 1 ]; then
    scrcpy_missing=0
  else
    scrcpy_missing=$((scrcpy_missing + 1))
    if (( scrcpy_missing >= 3 )); then
      restart_ws_scrcpy "scrcpy server missing on device for $((scrcpy_missing * WATCHDOG_INTERVAL))s"
      scrcpy_missing=0
    fi
  fi
}

check_ws_scrcpy() {
  if curl -fsS -m 5 -o /dev/null "http://127.0.0.1:$WS_PORT/"; then
    ws_fail=0
  else
    ws_fail=$((ws_fail + 1))
    if (( ws_fail >= 3 )); then
      restart_ws_scrcpy "HTTP check failed ${ws_fail}x"
      ws_fail=0
    fi
  fi
}

# Publish the current adb serial for the phone page (/?phone reads it): MuMu's adb port can change on restart.
publish_device() {
  local f="$WS_SCRCPY_DIR/dist/public/selfhost-device.json" body
  body="{\"udid\":\"$1\"}"
  [ -d "$(dirname "$f")" ] || return
  if [ "$(cat "$f" 2>/dev/null)" != "$body" ]; then
    printf '%s' "$body" > "$f.tmp" && mv "$f.tmp" "$f"
    log "published device $1"
  fi
}

log "watchdog started (pid $$, interval ${WATCHDOG_INTERVAL}s)"
while true; do
  if [ -d "$TAILSCALE_APP" ] && ! pgrep -xq Tailscale; then
    log "Tailscale not running -> launching"
    open -g -a "$TAILSCALE_APP" || true
  fi

  if ensure_mumu; then
    serial="127.0.0.1:$(adb_port)"
    if ensure_adb "$serial"; then
      publish_device "$serial"
      check_scrcpy_server "$serial"
    fi
  fi

  check_ws_scrcpy

  now=$(date +%s)
  if (( now - last_trunc > 600 )); then truncate_big_logs; last_trunc=$now; fi
  sleep "$WATCHDOG_INTERVAL"
done
