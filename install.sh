#!/bin/bash
# selfhost-android installer. Idempotent: safe to run again.
#   ./install.sh               install deps (if missing), build ws-scrcpy, load LaunchAgents, enable tailscale serve
#   ./install.sh --no-agents   build only, don't touch launchd
set -euo pipefail
LOG_TAG=install
. "$(cd "$(dirname "$0")" && pwd)/bin/lib.sh"

NO_AGENTS=0
[ "${1:-}" = "--no-agents" ] && NO_AGENTS=1
AGENTS=(caffeinate ws-scrcpy watchdog)
LA_DIR="$HOME/Library/LaunchAgents"
INSTALLED="$STATE_DIR/installed-by-us.txt"
touch "$INSTALLED"

step() { printf '\n==> %s\n' "$*"; }

# ---------------------------------------------------------------- preflight
step "Preflight"
[ "$(uname)" = Darwin ] || { echo "macOS only"; exit 1; }
command -v brew >/dev/null || { echo "Homebrew is required: https://brew.sh"; exit 1; }
[ -x "$MUMUTOOL" ] || { echo "MuMu Pro not found at $MUMU_APP"; exit 1; }
echo "ok"

# ---------------------------------------------------------------- repo hooks
# secret/personal-info guard for anyone committing to this repo (see .githooks/pre-commit)
if git -C "$ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  git -C "$ROOT" config core.hooksPath .githooks
fi

# ---------------------------------------------------------------- dependencies
brew_dep() { # kind name check-path
  local kind="$1" name="$2" path="$3"
  if [ -e "$path" ]; then echo "  $name: present"; return; fi
  echo "  $name: installing via Homebrew"
  if [ "$kind" = cask ]; then brew install --cask "$name" || return 1; else brew install "$name" || return 1; fi
  grep -qx "$kind:$name" "$INSTALLED" || echo "$kind:$name" >> "$INSTALLED"
}
step "Dependencies"
brew_dep cask android-platform-tools "$ADB"
brew_dep formula node@22 "$NODE"
brew_dep cask tailscale-app "$TAILSCALE_APP" \
  || echo "  WARN: Tailscale install failed (its pkg installer needs your password: run ./install.sh in Terminal)"

# ---------------------------------------------------------------- ws-scrcpy
step "ws-scrcpy (pinned ${WS_SCRCPY_COMMIT:0:7} + local patches)"
if [ ! -d "$WS_SCRCPY_DIR/.git" ]; then
  git clone https://github.com/NetrisTV/ws-scrcpy.git "$WS_SCRCPY_DIR"
fi
stamp="$( (echo "$WS_SCRCPY_COMMIT"; cat "$ROOT"/patches/*.patch) | shasum | cut -c1-16)"
if [ "$(cat "$STATE_DIR/build.stamp" 2>/dev/null)" = "$stamp" ] && [ -f "$WS_SCRCPY_DIR/dist/index.js" ]; then
  echo "  already built ($stamp)"
else
  git -C "$WS_SCRCPY_DIR" fetch --quiet origin "$WS_SCRCPY_COMMIT" 2>/dev/null || true
  git -C "$WS_SCRCPY_DIR" reset --quiet --hard "$WS_SCRCPY_COMMIT"
  for p in "$ROOT"/patches/*.patch; do
    echo "  applying $(basename "$p")"
    git -C "$WS_SCRCPY_DIR" apply "$p"
  done
  (
    export PATH="$(dirname "$NODE"):$PATH"
    cd "$WS_SCRCPY_DIR"
    npm ci --no-audit --no-fund
    npm run dist
    cd dist && npm install --omit=dev --no-audit --no-fund
  )
  echo "$stamp" > "$STATE_DIR/build.stamp"
fi

# ---------------------------------------------------------------- launchd
if [ "$NO_AGENTS" = 0 ]; then
  step "LaunchAgents ($LA_DIR)"
  mkdir -p "$LA_DIR"
  for a in "${AGENTS[@]}"; do
    lbl="$(label "$a")"
    dst="$LA_DIR/$lbl.plist"
    launchctl bootout "gui/$UID_NUM/$lbl" 2>/dev/null || true
    sed "s#__ROOT__#$ROOT#g" "$ROOT/launchagents/$a.plist.in" > "$dst"
    plutil -lint -s "$dst"
    launchctl bootstrap "gui/$UID_NUM" "$dst"
    echo "  loaded $lbl"
  done
fi

# ---------------------------------------------------------------- tailscale serve
step "Tailscale serve (tailnet-only HTTPS -> 127.0.0.1:$WS_PORT)"
if [ -x "$TAILSCALE" ] && "$TAILSCALE" status >/dev/null 2>&1; then
  "$ROOT/bin/tailscale-serve.sh" on || echo "  tailscale serve failed — see README (HTTPS certificates must be enabled in the admin console)"
else
  open -g -a "$TAILSCALE_APP" 2>/dev/null || true
  echo "  Tailscale is not logged in yet. Open Tailscale from the menu bar, log in, then run:"
  echo "      $ROOT/bin/tailscale-serve.sh on"
fi

# ---------------------------------------------------------------- firewall (optional, sudo)
step "Firewall (blocks LAN access to MuMu's unauthenticated adb)"
if "$ROOT/bin/firewall.sh" status 2>/dev/null | grep -q "MuMuEmulator.app is blocked"; then
  echo "  already applied"
else
  echo "  not applied. Run:  sudo $ROOT/bin/firewall.sh apply"
fi

step "Done"
"$ROOT/bin/status.sh" || true
