#!/bin/zsh
# Builds build/SimpleMath.app (release, ad-hoc signed). Needs only the Xcode Command Line Tools.
set -euo pipefail
cd "${0:A:h}/.."

APP=build/SimpleMath.app
VERSION=${VERSION:-1.0}

swift build -c release
BIN=$(swift build -c release --show-bin-path)/SimpleMath

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/SimpleMath"
strip -x "$APP/Contents/MacOS/SimpleMath"

ICONSET=build/AppIcon.iconset
rm -rf "$ICONSET"
swift scripts/make-icon.swift "$ICONSET"
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>SimpleMath</string>
    <key>CFBundleDisplayName</key><string>SimpleMath</string>
    <key>CFBundleIdentifier</key><string>app.simplemath.SimpleMath</string>
    <key>CFBundleExecutable</key><string>SimpleMath</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$VERSION</string>
    <key>LSMinimumSystemVersion</key><string>15.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.education</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSSupportsAutomaticTermination</key><true/>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP"
echo "Built $APP ($(du -sh "$APP" | cut -f1))"
