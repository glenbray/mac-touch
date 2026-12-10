#!/bin/bash
set -euo pipefail
root="$(dirname "$(cd "$(dirname "$0")" && pwd -P)")"
swift build --package-path "$root" -c release --product mac-touch
app="$root/.build/MacTouch.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/Profiles"
cp "$root/.build/release/mac-touch" "$app/Contents/MacOS/mac-touch"
cp "$root"/Profiles/*.json "$app/Contents/Resources/Profiles/"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>mac-touch</string>
<key>CFBundleIdentifier</key><string>org.mactouch.app</string>
<key>CFBundleName</key><string>mac-touch</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>0.1</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
identity="${MAC_TOUCH_SIGN_IDENTITY:-}"
if [ -z "$identity" ] && security find-identity -v -p codesigning | grep -q '"mac-touch dev"'; then
  identity="mac-touch dev"
fi
if [ -z "$identity" ]; then
  identity="-"
  echo "warning: ad-hoc signing, so macOS permissions must be granted again after every rebuild. To keep them, create a local code-signing identity named 'mac-touch dev' (see README, Build and use)." >&2
fi
codesign --force --identifier org.mactouch.app --sign "$identity" "$app"
echo "Built $app"
