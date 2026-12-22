#!/bin/zsh
# Build Tomm.app from the SwiftPM executable
set -e
cd "$(dirname "$0")"
swift build -c release
APP=Tomm.app
rm -rf $APP && mkdir -p $APP/Contents/MacOS $APP/Contents/Resources
cp assets/Tomm.icns $APP/Contents/Resources/Tomm.icns
cp .build/release/Tomm $APP/Contents/MacOS/Tomm
cat > $APP/Contents/Info.plist <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleURLTypes</key><array><dict><key>CFBundleURLName</key><string>Tomm URL</string><key>CFBundleURLSchemes</key><array><string>tomm</string></array></dict></array>
<key>CFBundleIconFile</key><string>Tomm</string>
<key>CFBundleName</key><string>Tomm</string>
<key>CFBundleIdentifier</key><string>io.github.hamzstramgram.tomm</string>
<key>CFBundleExecutable</key><string>Tomm</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>LSUIElement</key><true/>
<key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
PL
codesign --force --sign - $APP
echo "Built $APP"
