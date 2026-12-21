#!/bin/sh
# Builds CopyText.app, installs it to ~/Applications and starts it.
# Run the line-joining checks first: swift run TextCoreCheck
set -e
cd "$(dirname "$0")"

swift build -c release --product CopyText

APP="build/CopyText.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/CopyText "$APP/Contents/MacOS/CopyText"
cat > "$APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>local.copytext</string>
    <key>CFBundleName</key><string>CopyText</string>
    <key>CFBundleExecutable</key><string>CopyText</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSUIElement</key><true/>
</dict>
</plist>
EOF
# Ad-hoc signature: macOS ties the screen recording permission to it, so a rebuild may ask for the permission again.
codesign --force --sign - "$APP"

pkill -x CopyText || true
mkdir -p "$HOME/Applications"
rm -rf "$HOME/Applications/CopyText.app"
cp -R "$APP" "$HOME/Applications/"
open "$HOME/Applications/CopyText.app"
echo "Installed ~/Applications/CopyText.app"
