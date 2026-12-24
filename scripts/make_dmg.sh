#!/bin/zsh
# Crea dist/ClaudeProjects-<versione>-arm64.dmg per Mac con chip Apple (M1, M2, M3…)
set -e
cd "$(dirname "$0")/.."
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Info.plist)
TMP=$(mktemp -d)
APP="$TMP/Claude Projects.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swift build -c release --arch arm64 --product ClaudeProjects
BUILD=$(swift build -c release --arch arm64 --show-bin-path)
cp "$BUILD/ClaudeProjects" "$APP/Contents/MacOS/"
cp .build/checkouts/SwiftTerm/LICENSE "$APP/Contents/Resources/SwiftTerm-LICENSE.txt"
cp Info.plist "$APP/Contents/Info.plist"
cp AppIcon.icns "$APP/Contents/Resources/"
mkdir -p "$APP/Contents/Resources/scripts"
cp scripts/update-mac.sh "$APP/Contents/Resources/scripts/"
codesign --force --deep --sign - "$APP"

# contenuto del DMG: app + collegamento ad Applicazioni + istruzioni
STAGE="$TMP/stage"; mkdir -p "$STAGE"
mv "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applicazioni"
cat > "$STAGE/LEGGIMI.txt" <<'TXT'
Claude Projects
===============

1. Trascina "Claude Projects" nella cartella Applicazioni.
2. Apri l'app. La prima volta macOS la blocca perché non è firmata da uno
   sviluppatore registrato presso Apple:
   - clicca "Fine" nell'avviso;
   - vai in Impostazioni di Sistema → Privacy e sicurezza;
   - scorri in basso e premi "Apri comunque" accanto a Claude Projects.
   (In alternativa, da Terminale:  xattr -cr "/Applications/Claude Projects.app")
3. Al primo avvio scegli la cartella che contiene i tuoi progetti.

Requisiti:
- Mac con chip Apple (M1, M2, M3, M4…) — non funziona sui Mac Intel
- macOS 26 (Tahoe) o successivo
- Claude Code installato (https://claude.com/claude-code): il comando "claude"
  deve funzionare nel Terminale
TXT

mkdir -p dist
rm -f "dist/ClaudeProjects-$VERSION-arm64.dmg"
hdiutil create -volname "Claude Projects" -srcfolder "$STAGE" -ov -format UDZO "dist/ClaudeProjects-$VERSION-arm64.dmg" >/dev/null
rm -rf "$TMP"
echo "Creato dist/ClaudeProjects-$VERSION-arm64.dmg"
