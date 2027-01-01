#!/bin/zsh
# Compila ClaudeCollection.app e la installa in /Applications (una sola copia)
set -e
cd "$(dirname "$0")/.."
TMP=$(mktemp -d)
APP="$TMP/ClaudeCollection.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swift build -c release --arch arm64 --product ClaudeCollection
BUILD=$(swift build -c release --arch arm64 --show-bin-path)
cp "$BUILD/ClaudeCollection" "$APP/Contents/MacOS/"
cp .build/checkouts/SwiftTerm/LICENSE "$APP/Contents/Resources/SwiftTerm-LICENSE.txt"
cp -R Resources/web "$APP/Contents/Resources/"
rm -rf "$APP/Contents/Resources/web/phone"   # solo per l'app iPhone
cp Info.plist "$APP/Contents/Info.plist"
[ -f AppIcon.icns ] && cp AppIcon.icns "$APP/Contents/Resources/"
mkdir -p "$APP/Contents/Resources/scripts"
cp scripts/update-mac.sh "$APP/Contents/Resources/scripts/"
codesign --force --deep --sign - "$APP"
pkill -x ClaudeCollection 2>/dev/null || true
pkill -x ClaudeProjects 2>/dev/null || true   # nome precedente dell'app
rm -rf "/Applications/ClaudeCollection.app" ~/Applications/"ClaudeCollection.app" build
rm -rf "/Applications/Claude Projects.app" ~/Applications/"Claude Projects.app"   # nome precedente
mv "$APP" /Applications/
rm -rf "$TMP"
echo "Installata in /Applications/ClaudeCollection.app"
