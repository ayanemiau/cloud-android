#!/bin/bash
# One-screen health report.
. "$(dirname "$0")/lib.sh"
ok() { printf '  \033[32m✔\033[0m %s\n' "$*"; }
bad() { printf '  \033[31m✘\033[0m %s\n' "$*"; }

echo "LaunchAgents"
for a in watchdog ws-scrcpy caffeinate; do
  lbl="$(label "$a")"
  if agent_loaded "$a"; then
    pid="$(launchctl print "gui/$UID_NUM/$lbl" 2>/dev/null | awk '/^\tpid =/ {print $3}')"
    [ -n "$pid" ] && ok "$lbl (pid $pid)" || bad "$lbl loaded but not running"
  else
    bad "$lbl not loaded"
  fi
done

echo "MuMu"
info="$(mumu_info)"
state="$(mumu_field "$info" state)"; port="$(adb_port)"
mumu_player_running && ok "MuMuPlayer running" || bad "MuMuPlayer not running"
[ "$state" = running ] && ok "instance $MUMU_INDEX: $state (adb port $port)" || bad "instance $MUMU_INDEX: ${state:-unknown}"

echo "adb"
serial="127.0.0.1:$port"
st="$(adb_state "$serial")"
[ "$st" = device ] && ok "$serial: device" || bad "$serial: ${st:-not connected}"
if [ "$st" = device ]; then
  n="$(with_timeout 8 "$ADB" -s "$serial" shell 'ps -A -o ARGS' 2>/dev/null | grep -c '^app_process.*com.genymobile.scrcpy.Server')"
  [ "${n:-0}" -ge 1 ] && ok "scrcpy server running on device" || bad "scrcpy server not running on device"
fi

echo "ws-scrcpy"
code="$(curl -s -m 5 -o /dev/null -w '%{http_code}' "http://127.0.0.1:$WS_PORT/")"
[ "$code" = 200 ] && ok "http://127.0.0.1:$WS_PORT/ -> 200" || bad "http://127.0.0.1:$WS_PORT/ -> ${code:-no answer}"
listen="$(lsof -nP -iTCP:"$WS_PORT" -sTCP:LISTEN 2>/dev/null | awk 'NR>1 {print $9}' | sort -u | tr '\n' ' ')"
case "$listen" in
  "127.0.0.1:$WS_PORT ") ok "listening on: $listen(loopback only)";;
  "") bad "not listening";;
  *) bad "listening on: $listen(expected 127.0.0.1 only!)";;
esac

echo "Tailscale"
if [ -x "$TAILSCALE" ]; then
  if "$TAILSCALE" status >/dev/null 2>&1; then
    ok "connected as $("$TAILSCALE" status --json 2>/dev/null | plutil -extract Self.DNSName raw -o - - 2>/dev/null | sed 's/\.$//')"
    if "$TAILSCALE" serve status 2>/dev/null | grep -q "127.0.0.1:$WS_PORT"; then
      ok "serve: $("$ROOT/bin/tailscale-serve.sh" url)"
    else
      bad "tailscale serve not configured (./bin/tailscale-serve.sh on)"
    fi
  else
    bad "not running / not logged in"
  fi
else
  bad "not installed"
fi

echo "Sleep"
pmset -g assertions 2>/dev/null | grep -q "caffeinate" && ok "caffeinate assertion active" || bad "no caffeinate assertion"
pmset -g batt 2>/dev/null | head -1 | grep -q "AC Power" && ok "on AC power" || bad "on battery (system may sleep; -s only applies on AC)"

echo "Firewall"
"$ROOT/bin/firewall.sh" status 2>/dev/null | sed 's/^/  /'
