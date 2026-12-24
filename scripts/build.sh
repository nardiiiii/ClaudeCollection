#!/bin/zsh
# Compila Claude Projects.app e la installa in /Applications (una sola copia)
set -e
cd "$(dirname "$0")/.."
TMP=$(mktemp -d)
APP="$TMP/Claude Projects.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swift build -c release --arch arm64 --product ClaudeProjects
BUILD=$(swift build -c release --arch arm64 --show-bin-path)
cp "$BUILD/ClaudeProjects" "$APP/Contents/MacOS/"
cp .build/checkouts/SwiftTerm/LICENSE "$APP/Contents/Resources/SwiftTerm-LICENSE.txt"
cp Info.plist "$APP/Contents/Info.plist"
[ -f AppIcon.icns ] && cp AppIcon.icns "$APP/Contents/Resources/"
mkdir -p "$APP/Contents/Resources/scripts"
cp scripts/update-mac.sh "$APP/Contents/Resources/scripts/"
codesign --force --deep --sign - "$APP"
pkill -x ClaudeProjects 2>/dev/null || true
rm -rf "/Applications/Claude Projects.app" ~/Applications/"Claude Projects.app" build
mv "$APP" /Applications/
rm -rf "$TMP"
echo "Installata in /Applications/Claude Projects.app"
