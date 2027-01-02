#!/bin/zsh
# Manda una notifica di prova a un iPhone con la versione di make_ipa.sh --prova-notifiche.
# Uso: ./scripts/prova-notifica.sh CHIAVE.p8 KEY_ID TEAM_ID
set -e
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TOOL="$(mktemp -d)"
trap 'rm -rf "$TOOL"' EXIT
swiftc -swift-version 5 "$ROOT/Sources/Link/NoticeBox.swift" "$ROOT/scripts/prova-notifica/main.swift" -o "$TOOL/prova"
"$TOOL/prova" "$@"
