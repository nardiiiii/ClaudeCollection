#!/bin/zsh
# Crea dist/ClaudeCollection-<versione>.ipa per iPhone e iPad, senza firma: la mette il programma di sideload.
set -e
cd "$(dirname "$0")/.."
BUILD="iOS/build"
xcodebuild -project iOS/ClaudeCollection.xcodeproj -scheme ClaudeCollection -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath "$BUILD" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM= -quiet build
APP="$BUILD/Build/Products/Release-iphoneos/ClaudeCollection.app"
VERSION="$(plutil -extract CFBundleShortVersionString raw "$APP/Info.plist")"
IPA="$PWD/dist/ClaudeCollection-$VERSION.ipa"
rm -rf "$BUILD/ipa" "$IPA"
mkdir -p dist "$BUILD/ipa/Payload"
cp -R "$APP" "$BUILD/ipa/Payload/"
(cd "$BUILD/ipa" && zip -qry -X "$IPA" Payload)
echo "$IPA"
