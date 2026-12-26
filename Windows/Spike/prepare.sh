#!/bin/bash
# Copia in Windows/Spike la logica dell'app che non dipende dai sistemi Apple. Non modifica gli originali.
# La cartella Spike è una prova: si elimina quando la logica comune è pronta (specs/003-windows-port, T036).
set -euo pipefail
cd "$(dirname "$0")"
root=../..
out=Sources/ClaudeCollection
tests=Tests
rm -rf "$out" "$tests"
mkdir -p "$out" "$tests"

fail() { echo "prepare.sh: $1" >&2; exit 1; }

for f in ClaudeProtocol LiveChat FileDiff ToolDetails TranscriptReader ClaudeLocator PromptHistory; do
  cp "$root/Sources/Chat/$f.swift" "$out/"
done
cp "$root/Sources/Limits/Forecast.swift" "$root/Sources/Limits/LimitStore.swift" "$out/"
cp "$root/Sources/Git/GitGraph.swift" "$root/Sources/Git/GitParser.swift" "$out/"

# Prende un blocco dalla riga che corrisponde a $2 fino alla prima "}" a inizio riga.
block() {
  local text
  text="$(awk -v start="$2" '$0 ~ start { on = 1 } on { print } on && /^}/ { exit }' "$1")"
  [ -n "$text" ] || fail "in $1 non c'è più '$2'"
  printf '%s\n\n' "$text"
}

{
  echo "import Foundation"
  sed -n '1,/^\/\/ MARK: - Launcher/p' "$root/Sources/App.swift" | grep -vE '^import (SwiftUI|AppKit)'
  block "$root/Sources/Chat/Attachments.swift" '^enum MessageAttachments'
  echo "/// The app's own list is for macOS."
  echo "enum Launcher {"
  echo "    static let knownBinaries = [\"~/.local/bin/claude\"].map { NSString(string: \$0).expandingTildeInPath }"
  grep 'static func shellQuote' "$root/Sources/App.swift" || fail "App.swift non ha più shellQuote"
  echo "}"
  block "$root/Sources/Chat/MessageViews.swift" '^struct ToolDescription'
} > "$out/FromApp.swift"

{
  echo "import Foundation"
  awk '/: View/ { exit } { print }' "$root/Sources/Chat/SlashCommands.swift" | grep -v '^import SwiftUI'
} > "$out/SlashSearch.swift"

{
  echo "import Foundation"
  block "$root/Sources/Chat/ClaudeProcess.swift" '^struct ProcessExit'
  echo "@MainActor"
  block "$root/Sources/Chat/ClaudeProcess.swift" '^protocol ClaudeTransport'
  block "$root/Sources/Chat/ClaudeProcess.swift" '^final class LineBuffer'
  echo "extension ClaudeTerminal {"
  awk '/static func titleShowsWork/ { on = 1 } on { print } on && /^    }/ { exit }' "$root/Sources/Chat/EmbeddedTerminal.swift"
  echo "}"
} > "$out/ProcessTypes.swift"

{
  echo "import Foundation"
  grep -v '^import AppKit' "$root/Sources/Chat/ChatManager.swift"
} > "$out/ChatManager.swift"

# Sostituite da Support/: Combine e CryptoKit esistono solo sui sistemi Apple.
for f in "$out"/*.swift; do
  grep -vE '^import (Combine|CryptoKit)$' "$f" > "$f.tmp"
  mv "$f.tmp" "$f"
done

for t in Support ChatManagerTests ClaudeLocatorTests ClaudeProtocolTests FileDiffTests ForecastTests \
         LimitStoreTests LiveChatTests SessionScannerTests TranscriptReaderTests GitGraphTests; do
  cp "$root/Tests/$t.swift" "$tests/"
done
# Le notifiche appartengono all'interfaccia.
awk '/@Test func notifiesOnlyWhatIsNotOnScreen/ { skip = 1 } !skip { print } skip && /^    }/ { skip = 0 }' \
  "$root/Tests/ChatManagerTests.swift" > "$tests/ChatManagerTests.swift"
cp -R "$root/Tests/Fixtures" "$tests/Fixtures"
# Solo sul Mac /tmp è un collegamento a /private/tmp.
awk '/"\/private\/tmp\/a.swift"/ { print "        #if os(macOS)"; print; print "        #endif"; next } { print }' \
  "$tests/SessionScannerTests.swift" > "$tests/x" && mv "$tests/x" "$tests/SessionScannerTests.swift"
# Il finto Claude dei test deve essere un programma che esiste, o l'installazione ricordata viene scartata.
for f in ChatManagerTests ClaudeLocatorTests; do
  sed 's#"/bin/echo"#existingProgram#g' "$tests/$f.swift" > "$tests/x" && mv "$tests/x" "$tests/$f.swift"
done
cat >> "$tests/Support.swift" <<'SWIFT'

#if os(Windows)
let existingProgram = #"C:\Windows\System32\cmd.exe"#
#else
let existingProgram = "/bin/echo"
#endif
SWIFT
echo "Pronto: $(cat "$out"/*.swift | wc -l | tr -d ' ') righe di logica in $out"
