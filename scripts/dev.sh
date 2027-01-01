#!/bin/zsh
# Sviluppo: ricompila e riavvia l'app a ogni salvataggio. Ctrl+C per uscire.
# Usa una copia separata in .dev/ e non tocca quella in /Applications.
cd "$(dirname "$0")/.." || exit 1
APP=".dev/ClaudeCollection Dev.app"
BIN="$APP/Contents/MacOS/ClaudeCollectionDev"
PID=""

stop_app() {
  [ -n "$PID" ] || return 0
  kill "$PID" 2>/dev/null
  wait "$PID" 2>/dev/null
  PID=""
}

snapshot() { stat -f '%Fm %z %N' Sources/**/*.swift(N) Resources/web/**/*(.N) Package.swift Info.plist AppIcon.icns(N) 2>/dev/null }

build() {
  local out
  swift build --product ClaudeCollection && out="$(swift build --show-bin-path)" || return 1
  # Da qui si modifica il bundle: l'app in esecuzione va chiusa prima
  stop_app
  mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" &&
  rm -f "$BIN" &&
  cp "$out/ClaudeCollection" "$BIN" &&
  rm -rf "$APP/Contents/Resources/web" &&
  cp -R Resources/web "$APP/Contents/Resources/" &&
  rm -rf "$APP/Contents/Resources/web/phone" &&
  cp Info.plist "$APP/Contents/Info.plist" || return 1
  # Identità diversa: impostazioni separate e nessun conflitto con l'app installata
  local key value
  for key value in CFBundleIdentifier local.claudeprojects.dev \
                   CFBundleExecutable ClaudeCollectionDev \
                   CFBundleName "ClaudeCollection Dev" \
                   CFBundleDisplayName "ClaudeCollection Dev"; do
    plutil -replace "$key" -string "$value" "$APP/Contents/Info.plist" || return 1
  done
  [ ! -f AppIcon.icns ] || cp AppIcon.icns "$APP/Contents/Resources/"
  codesign --force --sign - "$APP" 2>/dev/null
}

trap stop_app EXIT
trap 'exit 0' INT TERM

mkdir -p .dev
LAST=""
while true; do
  NOW="$(snapshot)"
  if [ "$NOW" != "$LAST" ]; then
    LAST="$NOW"
    echo "[$(date +%T)] Compilo..."
    if build; then
      "$BIN" &
      PID=$!
      echo "[$(date +%T)] App avviata, in attesa di modifiche"
    else
      echo "[$(date +%T)] Build fallita, in attesa di modifiche"
    fi
  fi
  sleep 0.5
done
