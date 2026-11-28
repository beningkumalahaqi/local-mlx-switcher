#!/bin/bash
# Clean up runtime leftovers without uninstalling: stop the server and drop
# logs, the pid file, saved settings and compiled output.
#
#   ./cleanup.sh            stop server, clear .run/, remove build/
#   ./cleanup.sh --keep-app keep build/LocalMLX.app, only clear .run/

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo "==> stopping server (if running)"
"$SCRIPT_DIR/mlxctl" off 2>/dev/null || true

SIZE="$(du -sh "$SCRIPT_DIR/.run" 2>/dev/null | awk '{print $1}' || true)"
echo "==> removing runtime state${SIZE:+ ($SIZE)}: logs, pid, settings"
rm -rf "$SCRIPT_DIR/.run"

if [ "${1:-}" != "--keep-app" ]; then
  SIZE="$(du -sh "$SCRIPT_DIR/build" 2>/dev/null | awk '{print $1}' || true)"
  echo "==> removing build output${SIZE:+ ($SIZE)}"
  rm -rf "$SCRIPT_DIR/build"
fi

echo "clean"
