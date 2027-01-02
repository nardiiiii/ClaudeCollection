#!/bin/zsh
# Crea dist/ClaudeCollection-<versione>.ipa per iPhone e iPad, senza firma: la mette il programma di sideload.
# Con --prova-notifiche ne crea un'altra, da non pubblicare, per la prova P di specs/011-native-ios/quickstart.md.
set -e
cd "$(dirname "$0")/.."
BUILD="iOS/build"
if [[ "$1" == "--prova-notifiche" ]]; then TRIAL=(SWIFT_ACTIVE_COMPILATION_CONDITIONS=NOTICE_TRIAL); BUILD="$BUILD/prova"; SUFFIX="-prova-notifiche"; else TRIAL=(); SUFFIX=""; fi
xcodebuild -project iOS/ClaudeCollection.xcodeproj -scheme ClaudeCollection -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath "$BUILD" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM= "${TRIAL[@]}" -quiet build
# Il telefono è solo un client: ciò che avvia programmi, legge le chat dal disco o serve i telefoni non deve entrare nell'app.
FORBIDDEN='/(LiveChat|ClaudeProcess|ClaudeProtocol|ClaudeLocator|TranscriptReader|GitCommand|GitStore|FileOps|SessionScanner)\.swift$|/Sources/Phone/'
LISTS=("${(@f)$(find "$BUILD/Build/Intermediates.noindex" -name '*.SwiftFileList')}")
[[ -n "$LISTS[1]" ]] || { echo "Manca l'elenco dei file compilati: impossibile controllare l'app." >&2; exit 1 }
if grep -hE "$FORBIDDEN" "${LISTS[@]}" >&2; then echo "Questi file non possono stare nell'app per iPhone." >&2; exit 1; fi
APP="$BUILD/Build/Products/Release-iphoneos/ClaudeCollection.app"
if [[ -n "$SUFFIX" ]]; then
  xcodebuild -project iOS/ClaudeCollection.xcodeproj -target Notice -configuration Release -sdk iphoneos \
    SYMROOT="$PWD/$BUILD/notice" OBJROOT="$PWD/$BUILD/notice" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM= -quiet build
  rm -rf "$APP/PlugIns"; mkdir "$APP/PlugIns"
  cp -R "$BUILD/notice/Release-iphoneos/Notice.appex" "$APP/PlugIns/"
fi
VERSION="$(plutil -extract CFBundleShortVersionString raw "$APP/Info.plist")"
IPA="$PWD/dist/ClaudeCollection-$VERSION$SUFFIX.ipa"
rm -rf "$BUILD/ipa" "$IPA"
mkdir -p dist "$BUILD/ipa/Payload"
cp -R "$APP" "$BUILD/ipa/Payload/"
(cd "$BUILD/ipa" && zip -qry -X "$IPA" Payload)
echo "$IPA"
