#!/bin/zsh
# Builds Shiplane.app into ~/Applications and restarts it.
set -euo pipefail
cd "${0:A:h}"
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
APP="$HOME/Applications/Shiplane.app"
swift build -c release --arch "$(uname -m)"
rm -rf build && mkdir -p build/Shiplane.app/Contents/MacOS
cp ".build/release/Shiplane" build/Shiplane.app/Contents/MacOS/Shiplane
cat > build/Shiplane.app/Contents/Info.plist <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.benesatay.shiplane</string>
<key>CFBundleName</key><string>Shiplane</string>
<key>CFBundleExecutable</key><string>Shiplane</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
codesign --force -s - build/Shiplane.app
pkill -x Shiplane || true
mkdir -p "$HOME/Applications"
rm -rf "$APP" && cp -R build/Shiplane.app "$APP"
open "$APP"
echo "installed: $APP"
