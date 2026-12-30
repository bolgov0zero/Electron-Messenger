#!/bin/bash
# ipa для установки «в обход» App Store (Sideloadly, AltStore и подобные): без подписи, подписывает программа установки.
#   tool/ipa.sh 4.6.2        → dist/Electron-4.6.2.ipa
#   FLUTTER — flutter на этом Mac (по умолчанию из PATH)
set -eu
cd "$(dirname "$0")/.."
version=${1:?нужна версия, например 4.6.2}
FLUTTER=${FLUTTER:-flutter}
$FLUTTER build ios --release --no-codesign --build-name="$version" --dart-define=VERSION="$version"
stage=$(mktemp -d)
mkdir "$stage/Payload"
ditto build/ios/iphoneos/Runner.app "$stage/Payload/Runner.app"
mkdir -p dist
rm -f "dist/Electron-$version.ipa"
(cd "$stage" && zip -qry ipa.zip Payload)
mv "$stage/ipa.zip" "dist/Electron-$version.ipa"
rm -rf "$stage"
echo "dist/Electron-$version.ipa"
