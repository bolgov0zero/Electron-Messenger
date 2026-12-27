#!/bin/bash
# Установщики трёх систем в client-flutter/dist/. macOS — здесь, Windows и Linux — на машинах по SSH.
#   tool/package.sh 4.0.0 [mac|win|linux …]          (без списка — все, для которых есть машина)
#   WIN_HOST, LINUX_HOST — как в build_all.sh; WIN_FLUTTER, WIN_MAKENSIS — пути на Windows; на Linux пакет собирается в Debian 12, нужен podman
#   Служба обновления Windows собирается из client/updater (нужен Rust); WIN_UPDATER — путь на Windows к готовой
#   SMOKE=1 — сборка с проверочным режимом (lib/smoke.dart): не для людей
#   BETA=1 — бета-сборка: сразу стоит на канале беты (tool/release_beta.sh)
set -eu
cd "$(dirname "$0")/.."
version=${1:?нужна версия, например 4.0.0}
shift
targets=${*:-mac ${WIN_HOST:+win} ${LINUX_HOST:+linux}}
mkdir -p dist

sources() {
  COPYFILE_DISABLE=1 tar -czf - --exclude ephemeral --exclude .flutter-plugins-dependencies \
    lib assets windows linux installer pubspec.yaml pubspec.lock analysis_options.yaml \
    -C ../client updater/Cargo.toml updater/Cargo.lock updater/src
}

for target in $targets; do
  case $target in
    mac)
      SMOKE=${SMOKE:-} BETA=${BETA:-} installer/macos.sh "$version"
      cp "build/installer/Electron-$version.dmg" dist/ ;;
    win)
      smoke="${SMOKE:+-Smoke} ${BETA:+-Beta}"
      sources | ssh -o BatchMode=yes "$WIN_HOST" "cd /d %USERPROFILE% && (if not exist client-flutter mkdir client-flutter) && cd client-flutter && (if exist lib rmdir /s /q lib) && (if exist installer rmdir /s /q installer) && (if exist updater\\src rmdir /s /q updater\\src) && tar -xzf - && powershell -NoProfile -ExecutionPolicy Bypass -File installer\\windows.ps1 -Version $version $smoke -Flutter ${WIN_FLUTTER:-flutter} -Makensis ${WIN_MAKENSIS:-makensis} -Updater \"${WIN_UPDATER:-}\""
      scp -q -o BatchMode=yes "$WIN_HOST:client-flutter/build/installer/Electron-Setup-$version.exe" dist/ ;;
    linux)
      sources | ssh -o BatchMode=yes "$LINUX_HOST" "mkdir -p client-flutter && cd client-flutter && rm -rf lib installer && tar -xzf - && SMOKE=${SMOKE:-} BETA=${BETA:-} sh installer/linux-container.sh $version"
      scp -q -o BatchMode=yes "$LINUX_HOST:client-flutter/build/installer/electron_${version}_amd64.deb" dist/ ;;
  esac
  echo "$target: готово"
done
ls -l dist
