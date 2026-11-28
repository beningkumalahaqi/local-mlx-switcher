#!/bin/bash
# Install LocalMLX: build the app, copy it to ~/Applications, link the CLI.
# The venv and models stay in this folder and are never copied or moved.
#
#   ./install.sh            install to ~/Applications
#   ./install.sh --system   install to /Applications (asks for admin rights)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_SRC="$SCRIPT_DIR/build/LocalMLX.app"
APP_NAME="LocalMLX.app"
TARGET_DIR="$HOME/Applications"
CLI_LINK="$HOME/.local/bin/mlxctl"

if [ "${1:-}" = "--system" ]; then
  TARGET_DIR="/Applications"
fi

echo "==> building"
"$SCRIPT_DIR/build.sh"

echo "==> installing app to $TARGET_DIR"
mkdir -p "$TARGET_DIR"
# Quit any running copy so the binary can be replaced cleanly.
pkill -f "$APP_NAME/Contents/MacOS/LocalMLX" 2>/dev/null || true
sleep 1
rm -rf "$TARGET_DIR/$APP_NAME"
cp -R "$APP_SRC" "$TARGET_DIR/$APP_NAME"

echo "==> linking CLI at $CLI_LINK"
mkdir -p "$(dirname "$CLI_LINK")"
ln -sf "$SCRIPT_DIR/mlxctl" "$CLI_LINK"

cat <<EOF

Installed.

  app    : $TARGET_DIR/$APP_NAME
  cli    : $CLI_LINK  ->  $SCRIPT_DIR/mlxctl
  model  : models/ (folder contents, used in place)
  venv   : .venv/ (used in place)

Start it:

  open "$TARGET_DIR/$APP_NAME"

The dot appears in the menu bar: grey = stopped, green = running.
If "$CLI_LINK" is not found by your shell, add ~/.local/bin to PATH:

  echo 'export PATH="\$HOME/.local/bin:\$PATH"' >> ~/.zshrc && source ~/.zshrc

Nothing starts at login. Quitting the app stops the server (toggle that off
in the menu if you want it kept running).
EOF
