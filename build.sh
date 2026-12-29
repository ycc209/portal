#!/bin/sh
# Builds 入口.app in build/. With --install it also replaces the copy in /Applications and opens it.
set -e
cd "$(dirname "$0")"
# The app's id. To build under your own, write PORTAL_BUNDLE_ID=... in a file called local.env here; git leaves that file out.
if [ -f local.env ]; then . ./local.env; fi
id="${PORTAL_BUNDLE_ID:-io.github.ycc209.portal}"
swift build -c release --product Portal
app="build/入口.app"
rm -rf build && mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/Portal" "$app/Contents/MacOS/Portal"
swiftc -o build/icon scripts/icon.swift && build/icon build/icon.iconset
iconutil -c icns build/icon.iconset -o "$app/Contents/Resources/AppIcon.icns"
cat > "$app/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>$id</string>
  <key>CFBundleName</key><string>入口</string>
  <key>CFBundleDisplayName</key><string>入口</string>
  <key>CFBundleExecutable</key><string>Portal</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleDevelopmentRegion</key><string>zh_TW</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
  <key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
</dict></plist>
P
codesign --force --sign - "$app"
echo "做好了：$app"
if [ "$1" = "--install" ]; then
  pkill -x Portal 2>/dev/null && sleep 1 || true
  rm -rf "/Applications/入口.app"
  ditto "$app" "/Applications/入口.app"
  open "/Applications/入口.app"
  echo "裝好了：/Applications/入口.app"
fi
