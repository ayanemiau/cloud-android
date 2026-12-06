#!/bin/bash
# Run ws-scrcpy in the foreground (launchd keeps it alive). Binds 127.0.0.1 only (see config/ws-scrcpy.yaml).
LOG_TAG=ws-scrcpy
. "$(dirname "$0")/lib.sh"
DIST="$WS_SCRCPY_DIR/dist"
[ -f "$DIST/index.js" ] || { log "ws-scrcpy not built: run ./install.sh"; sleep 30; exit 1; }
# make sure adb server is up before ws-scrcpy's device tracker connects to it
with_timeout 10 "$ADB" start-server >/dev/null 2>&1 || true
export WS_SCRCPY_CONFIG="$ROOT/config/ws-scrcpy.yaml"
cd "$DIST" || exit 1
log "starting ws-scrcpy on 127.0.0.1:$WS_PORT"
exec "$NODE" index.js
