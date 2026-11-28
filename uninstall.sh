#!/bin/bash
# Remove LocalMLX: stop the server, quit the app, delete what install.sh added.
# Keeps this folder, .venv/ and models/ intact.
#
#   ./uninstall.sh           remove app + CLI link, stop the server
#   ./uninstall.sh --purge   also delete build artifacts, logs and settings here

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_NAME="LocalMLX.app"
CLI_LINK="$HOME/.local/bin/mlxctl"

echo "==> stopping server"
"$SCRIPT_DIR/mlxctl" off 2>/dev/null || true

echo "==> quitting the app"
pkill -f "$APP_NAME/Contents/MacOS/LocalMLX" 2>/dev/null || true
sleep 1

for dir in "$HOME/Applications" "/Applications"; do
  if [ -d "$dir/$APP_NAME" ]; then
    echo "==> removing $dir/$APP_NAME"
    rm -rf "$dir/$APP_NAME"
  fi
done

if [ -L "$CLI_LINK" ]; then
  echo "==> removing $CLI_LINK"
  rm -f "$CLI_LINK"
fi

if [ "${1:-}" = "--purge" ]; then
  echo "==> removing runtime state and build output"
  rm -rf "$SCRIPT_DIR/.run" "$SCRIPT_DIR/build"
fi

cat <<EOF

Uninstalled. The server is stopped and no login item was ever created.

Left in place on purpose:
  $SCRIPT_DIR        this project (delete it yourself if you want)
  .venv/             Python environment (490 MB)
  models/            model weights (3.3 GB)
EOF
