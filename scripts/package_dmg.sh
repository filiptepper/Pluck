#!/bin/bash
set -euo pipefail

if [ "$#" -ne 2 ]; then
    echo "Usage: $0 <path/to/Pluck.app> <path/to/output.dmg>" >&2
    exit 1
fi

APP_PATH="$1"
OUTPUT_DMG="$2"
STAGE_DIR="$(mktemp -d)"
trap 'rm -rf "$STAGE_DIR"' EXIT

cp -R "$APP_PATH" "$STAGE_DIR/"
ln -s /Applications "$STAGE_DIR/Applications"
hdiutil create -volname "Pluck" -srcfolder "$STAGE_DIR" -ov -format UDZO "$OUTPUT_DMG"
