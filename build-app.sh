#!/bin/zsh
# Build Tomm.app from the SwiftPM executable
# Signs with the Developer ID certificate when it is in the keychain (hardened runtime, needed for notarization),
# ad hoc otherwise. Override with SIGN_ID="..." (or SIGN_ID=- for ad hoc).
set -e
cd "$(dirname "$0")"
VERSION=$(tr -d '[:space:]' < VERSION)
FEED_URL="https://github.com/hamzstramgram/tomm/releases/latest/download/appcast.xml"
SPARKLE_PUBLIC_KEY="5DW6mBDyNLNtZeoUE+GIObZBr986jBWSwU6LYKP8poc="
if [[ -z "${SIGN_ID:-}" ]]; then
    SIGN_ID=$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -1)
    SIGN_ID=${SIGN_ID:--}
fi
swift build -c release --arch arm64 --arch x86_64   # universal: Apple silicon + Intel
APP=Tomm.app
rm -rf $APP && mkdir -p $APP/Contents/MacOS $APP/Contents/Resources $APP/Contents/Frameworks
cp assets/Tomm.icns $APP/Contents/Resources/Tomm.icns
cp .build/apple/Products/Release/Tomm $APP/Contents/MacOS/Tomm
ditto .build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework $APP/Contents/Frameworks/Sparkle.framework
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
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$VERSION</string>
<key>SUFeedURL</key><string>$FEED_URL</string>
<key>SUPublicEDKey</key><string>$SPARKLE_PUBLIC_KEY</string>
<key>SUEnableAutomaticChecks</key><true/>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>LSUIElement</key><true/>
<key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
PL
# Sign inside-out: Sparkle's helpers, the framework, then the app
if [[ "$SIGN_ID" == "-" ]]; then
    codesign --force --deep --sign - $APP
else
    SP=$APP/Contents/Frameworks/Sparkle.framework/Versions/B
    sign() { codesign --force --timestamp --options runtime --sign "$SIGN_ID" "$@"; }
    sign $SP/XPCServices/Installer.xpc
    sign --preserve-metadata=entitlements $SP/XPCServices/Downloader.xpc
    sign $SP/Autoupdate
    sign $SP/Updater.app
    sign $APP/Contents/Frameworks/Sparkle.framework
    sign $APP
fi
codesign --verify --deep --strict $APP
echo "Built $APP $VERSION (signed: $SIGN_ID)"
