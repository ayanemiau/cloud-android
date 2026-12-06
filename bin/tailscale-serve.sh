#!/bin/bash
# Expose ws-scrcpy (127.0.0.1:$WS_PORT) on this Mac's tailnet name over HTTPS via `tailscale serve`.
# Tailnet-only (this is `serve`, NOT `funnel`): nothing is published to the internet.
#   ./bin/tailscale-serve.sh on | off | status | url
. "$(dirname "$0")/lib.sh"
TS="$TAILSCALE"
[ -x "$TS" ] || { echo "Tailscale not installed ($TS)"; exit 1; }

dns_name() { "$TS" status --json 2>/dev/null | plutil -extract Self.DNSName raw -o - - 2>/dev/null | sed 's/\.$//'; }

case "${1:-status}" in
  on)
    if ! "$TS" status >/dev/null 2>&1; then
      echo "Tailscale is not logged in / not running. Open Tailscale.app and log in first."; exit 1
    fi
    "$TS" serve --bg --https=443 "http://127.0.0.1:$WS_PORT"
    echo "iPhone URL: https://$(dns_name)/?phone"
    ;;
  off)
    "$TS" serve --https=443 off 2>/dev/null || true
    ;;
  url)
    echo "https://$(dns_name)/?phone"
    ;;
  status)
    "$TS" serve status
    ;;
  *) echo "usage: $0 on|off|status|url"; exit 2 ;;
esac
