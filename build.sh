#!/bin/sh
# Builds CopyText.app, installs it to ~/Applications and starts it.
# Run the line-joining checks first: swift run TextCoreCheck
set -e
cd "$(dirname "$0")"

# -Osize: optimize for size rather than speed; the app spends its time in Vision, not in its own code.
swift build -c release --product CopyText -Xswiftc -Osize

APP="build/CopyText.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/CopyText "$APP/Contents/MacOS/CopyText"
# Drop local symbols; must happen before signing.
strip -x "$APP/Contents/MacOS/CopyText"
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
# macOS ties the screen recording permission to the signature. With the certificate from make-cert.sh
# it stays the same across rebuilds; an ad-hoc signature changes every build and the permission is lost.
IDENTITY="CopyText Local Signing"
if security find-certificate -c "$IDENTITY" >/dev/null 2>&1; then
    codesign --force --sign "$IDENTITY" "$APP"
else
    echo "warning: '$IDENTITY' not found; signing ad-hoc. Run ./make-cert.sh to keep the permission across rebuilds."
    codesign --force --sign - "$APP"
fi

pkill -x CopyText || true
mkdir -p "$HOME/Applications"
rm -rf "$HOME/Applications/CopyText.app"
# Move rather than copy: two bundles with the same identifier can confuse which one macOS checks.
mv "$APP" "$HOME/Applications/"
open "$HOME/Applications/CopyText.app"
echo "Installed ~/Applications/CopyText.app ($(du -sh "$HOME/Applications/CopyText.app" | cut -f1))"

# The build cache (~450 MB, mostly precompiled system modules) is only needed to rebuild faster.
# Keep it with KEEP_BUILD_CACHE=1 ./build.sh
if [ -z "$KEEP_BUILD_CACHE" ]; then
    swift package reset
fi
