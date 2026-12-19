#!/bin/zsh
# Builds Pedals.app and installs it in ~/Applications. Needs only Xcode's command-line tools.
set -euo pipefail
cd "$(dirname "$0")"

APP=build/Pedals.app
rm -rf build && mkdir -p $APP/Contents/MacOS $APP/Contents/Resources
cp Resources/AppIcon.icns $APP/Contents/Resources/

swiftc -O -swift-version 5 -parse-as-library -module-name Pedals \
  -target arm64-apple-macos14.0 Sources/Pedals.swift -o $APP/Contents/MacOS/Pedals

cat > $APP/Contents/Info.plist <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>local.pedals</string>
  <key>CFBundleName</key><string>Pedals</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleExecutable</key><string>Pedals</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>Pedals reads the front browser tab's address to pick the shortcuts for that site.</string>
</dict></plist>
EOF

# Sign with the stable local identity (see setup-signing.sh) so macOS keeps the app's permissions
# across rebuilds; without it, fall back to an ad-hoc signature that needs re-granting each build.
KC=~/Library/Keychains/pedals-signing.keychain-db
if [ -f $KC ] && security unlock-keychain -p pedals-local-signing $KC 2>/dev/null; then
  codesign --force --keychain $KC --sign "Pedals Local Signing" $APP
else
  codesign --force --sign - $APP
fi

pkill -x Pedals 2>/dev/null || true
mkdir -p ~/Applications
rm -rf ~/Applications/Pedals.app
cp -R $APP ~/Applications/
echo "Installed ~/Applications/Pedals.app"
