#!/bin/sh
# Образ dmg — замена клиента на Electron: приложение Electron.app с исполняемым файлом Electron, потому что
# обновление прежнего клиента копирует первый *.app из образа в /Applications/Electron.app и запускает
# Contents/MacOS/Electron. Подпись — «на этой машине» (ad-hoc), как у нынешних сборок без сертификата.
#   installer/macos.sh 4.0.0     (на Mac, из client-flutter; SMOKE=1 — с проверочным режимом)
set -eu
version=${1:?нужна версия}
cd "$(dirname "$0")/.."
defines="--build-name=$version --dart-define=VERSION=$version --dart-define=REPLACES_ELECTRON=true"
[ -n "${SMOKE:-}" ] && defines="$defines --dart-define=SMOKE=true"
[ -n "${BETA:-}" ] && defines="$defines --dart-define=BETA=true"
# shellcheck disable=SC2086
flutter build macos --release $defines

stage=build/installer/dmg
app=$stage/Electron.app
rm -rf "$stage"
mkdir -p "$stage"
ditto build/macos/Build/Products/Release/electron_messenger.app "$app"
mv "$app/Contents/MacOS/electron_messenger" "$app/Contents/MacOS/Electron"
plist=$app/Contents/Info.plist
pb() { /usr/libexec/PlistBuddy -c "$1" "$plist"; }
pb "Set :CFBundleExecutable Electron"
pb "Set :CFBundleName Electron"
pb "Add :CFBundleDisplayName string Electron"
# Ссылки electron-messenger:// открывают звонок
pb "Add :CFBundleURLTypes array"
pb "Add :CFBundleURLTypes:0 dict"
pb "Add :CFBundleURLTypes:0:CFBundleURLName string Electron"
pb "Add :CFBundleURLTypes:0:CFBundleURLSchemes array"
pb "Add :CFBundleURLTypes:0:CFBundleURLSchemes:0 string electron-messenger"

# Список своих файлов: всё остальное, оставшееся в пакете от прежнего клиента, приложение удалит при запуске
(cd "$app/Contents" && find . \( -type f -o -type l \) | sed 's|^\./||' >Resources/bundle.lst && echo Resources/bundle.lst >>Resources/bundle.lst)

# Сначала вложенные библиотеки, потом само приложение с его правами
codesign --force --deep --sign - "$app"
codesign --force --sign - --entitlements macos/Runner/Release.entitlements "$app"
codesign --verify --deep --strict "$app"

ln -s /Applications "$stage/Applications"
out=build/installer/Electron-$version.dmg
rm -f "$out"
hdiutil create -quiet -volname "Electron $version" -srcfolder "$stage" -fs HFS+ -format UDZO "$out"
# Приложение из образа на этой машине не оставляется: запущенное отсюда, оно забрало бы вход у прежнего клиента
rm -rf "$stage" build/macos/Build/Products/Release/electron_messenger.app
echo "образ: $PWD/$out"
