#!/bin/bash
set -euo pipefail
# Builds MacTouch.app and installs it to /Applications (or ~/Applications if that is not writable).
# MAC_TOUCH_INSTALL_DIR overrides the destination directory.
root="$(dirname "$(cd "$(dirname "$0")" && pwd -P)")"
"$root/Scripts/build-app.sh"
src="$root/.build/MacTouch.app"

dir="${MAC_TOUCH_INSTALL_DIR:-}"
if [ -z "$dir" ]; then
  if [ -w /Applications ]; then
    dir=/Applications
  else
    dir="$HOME/Applications"
  fi
fi
mkdir -p "$dir"
dest="$dir/MacTouch.app"

# Quit only a copy running from the destination bundle.
if pgrep -f "$dest/Contents/MacOS/mac-touch" >/dev/null; then
  echo "Quitting running $dest"
  pkill -TERM -f "$dest/Contents/MacOS/mac-touch" || true
  for _ in $(seq 1 50); do
    pgrep -f "$dest/Contents/MacOS/mac-touch" >/dev/null || break
    sleep 0.1
  done
fi

rm -rf "$dest"
ditto "$src" "$dest"
codesign --verify --strict "$dest"
echo "Installed $dest"
