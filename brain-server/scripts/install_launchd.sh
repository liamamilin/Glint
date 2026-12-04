#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLIST_SRC="$SCRIPT_DIR/../com.glint.brain.plist"
LABEL="com.glint.brain"
PLIST_DST="$HOME/Library/LaunchAgents/$LABEL.plist"
DOMAIN="gui/$(id -u)"

if [[ "${1:-}" == "--uninstall" ]]; then
  echo "[Glint] Unloading $LABEL..."
  launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
  rm -f "$PLIST_DST"
  echo "[Glint] Uninstalled $LABEL."
  exit 0
fi

mkdir -p "$HOME/Library/LaunchAgents"

# Unload existing launchd job first so KeepAlive doesn't respawn while we replace the plist.
launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
sleep 0.8

# Stop any remaining manually running brain-server bound to port 18765.
EXISTING_PIDS="$(lsof -ti :18765 2>/dev/null || true)"
if [[ -n "$EXISTING_PIDS" ]]; then
  echo "[Glint] Stopping existing process(es) on port 18765: $EXISTING_PIDS"
  kill $EXISTING_PIDS 2>/dev/null || true
  sleep 0.5
fi

BRAIN_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
if [[ -n "${GLINT_PYTHON:-}" ]]; then
  PYTHON_BIN="$GLINT_PYTHON"
else
  # Resolve real Python binary (avoid pyenv bash shims which fail under launchd TCC on external volumes)
  PYTHON_BIN="$(python3 -c 'import sys; print(sys.executable)' 2>/dev/null || command -v python3 || true)"
fi
if [[ -z "$PYTHON_BIN" ]]; then
  echo "[Glint] Error: python3 not found in PATH. Set GLINT_PYTHON=/path/to/python3 and retry." >&2
  exit 1
fi

cp "$PLIST_SRC" "$PLIST_DST"
/usr/libexec/PlistBuddy -c "Set :ProgramArguments:0 $PYTHON_BIN" "$PLIST_DST"
/usr/libexec/PlistBuddy -c "Set :WorkingDirectory $BRAIN_DIR" "$PLIST_DST"
launchctl bootstrap "$DOMAIN" "$PLIST_DST"
launchctl kickstart -k "$DOMAIN/$LABEL"

echo "[Glint] Installed and started $LABEL ($PLIST_DST)"
echo "[Glint] Python: $PYTHON_BIN | WorkingDirectory: $BRAIN_DIR"
echo "[Glint] Logs: /tmp/com.glint.brain.out.log & /tmp/com.glint.brain.err.log"
