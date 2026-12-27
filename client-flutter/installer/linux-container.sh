#!/bin/sh
# Сборка deb в Debian 12 (нужен podman). Flutter и пакеты pub берутся с этой же машины по тем же путям.
#   installer/linux-container.sh 4.0.0     (на Linux, из client-flutter; SMOKE и BETA — как у linux.sh)
set -eu
version=${1:?нужна версия}
cd "$(dirname "$0")/.."
command -v podman >/dev/null || { echo "нет podman: sudo apt install -y podman"; exit 1; }
# FLUTTER — путь к flutter, если его нет в PATH
flutter=${FLUTTER:-$(command -v flutter || echo "$HOME/development/flutter/bin/flutter")}
flutter=$(dirname "$(dirname "$(readlink -f "$flutter")")")
podman build -q -t electron-deb12 -f installer/linux.Containerfile installer >/dev/null
# Своя папка: кэш сборки этой машины не смешивается с контейнерным
work=$HOME/client-flutter-deb12
mkdir -p "$work"
# Сборка всегда с чистого листа: после прерванной media_kit не пересобирает свой mimalloc («no known rule»)
rm -rf "$work/lib" "$work/assets" "$work/linux" "$work/installer" "$work/build"
tar -cf - --exclude ephemeral lib assets linux installer pubspec.yaml pubspec.lock analysis_options.yaml | tar -xf - -C "$work"
podman run --rm -v "$HOME:$HOME" -e HOME="$HOME" -w "$work" -e SMOKE="${SMOKE:-}" -e BETA="${BETA:-}" \
  -e GIT_CONFIG_COUNT=1 -e GIT_CONFIG_KEY_0=safe.directory -e GIT_CONFIG_VALUE_0='*' \
  electron-deb12 sh -c "PATH='$flutter/bin':\$PATH sh installer/linux.sh $version"
mkdir -p build/installer
cp "$work/build/installer/electron_${version}_amd64.deb" build/installer/
