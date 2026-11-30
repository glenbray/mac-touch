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
codesign --force --sign "${MAC_TOUCH_SIGN_IDENTITY:--}" "$app"
echo "Built $app"
