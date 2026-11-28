#!/bin/bash
# Build LocalMLX.app from Sources/main.swift. No Xcode project, no dependencies.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP="$SCRIPT_DIR/build/LocalMLX.app"
BIN="$APP/Contents/MacOS/LocalMLX"

command -v swiftc >/dev/null || {
  echo "error: swiftc not found. Install the Xcode Command Line Tools: xcode-select --install" >&2
  exit 1
}

echo "compiling ..."
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O -target arm64-apple-macos13.0 \
  -o "$BIN" \
  "$SCRIPT_DIR/Sources/main.swift"

cp "$SCRIPT_DIR/Info.plist" "$APP/Contents/Info.plist"
chmod +x "$BIN"

# Ad-hoc signature keeps macOS from re-prompting on every launch.
codesign --force --sign - "$APP" >/dev/null 2>&1 || true

echo "built: $APP"
