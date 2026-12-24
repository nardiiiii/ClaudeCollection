#!/bin/zsh
# Compila Claude Projects.app e la installa in /Applications (una sola copia)
set -e
cd "$(dirname "$0")"
TMP=$(mktemp -d)
APP="$TMP/Claude Projects.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O -parse-as-library -target arm64-apple-macos26.0 Sources/*.swift -o "$APP/Contents/MacOS/ClaudeProjects"
cp Info.plist "$APP/Contents/Info.plist"
[ -f AppIcon.icns ] && cp AppIcon.icns "$APP/Contents/Resources/"
codesign --force --deep --sign - "$APP"
pkill -x ClaudeProjects 2>/dev/null || true
rm -rf "/Applications/Claude Projects.app" ~/Applications/"Claude Projects.app" build
mv "$APP" /Applications/
rm -rf "$TMP"
echo "Installata in /Applications/Claude Projects.app"
