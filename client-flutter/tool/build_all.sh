#!/bin/bash
# Сборка клиента на трёх системах параллельно, без git: macOS здесь, Windows и Linux — на машинах по SSH.
#   WIN_HOST=user@host LINUX_HOST=user@host tool/build_all.sh [--smoke]
# Без переменной соответствующая система пропускается. --smoke включает проверку без участия человека (lib/smoke.dart).
#   FLUTTER      — flutter на этом Mac (по умолчанию из PATH)
#   WIN_FLUTTER  — flutter.bat на Windows; LINUX_WRAP — команда-обёртка на Linux, в которой виден flutter
# На удалённых машинах код лежит в папке client-flutter домашнего каталога.
set -u
cd "$(dirname "$0")/.." || exit 1
FLUTTER=${FLUTTER:-flutter}
WIN_FLUTTER=${WIN_FLUTTER:-flutter}
LINUX_WRAP=${LINUX_WRAP:-}
defines=""
[ "${1:-}" = "--smoke" ] && defines="--dart-define=SMOKE=true"
logs=$(mktemp -d)

sources() {
  COPYFILE_DISABLE=1 tar -czf - --exclude ephemeral --exclude .flutter-plugins-dependencies \
    lib assets windows linux pubspec.yaml pubspec.lock analysis_options.yaml
}

build_mac() { "$FLUTTER" build macos --release $defines; }

build_windows() {
  # lib удаляется, чтобы на машине не оставались удалённые здесь файлы
  sources | ssh -o BatchMode=yes "$WIN_HOST" "cd /d %USERPROFILE% && (if not exist client-flutter mkdir client-flutter) && cd client-flutter && (if exist lib rmdir /s /q lib) && tar -xzf - && $WIN_FLUTTER build windows --release $defines"
}

build_linux() {
  sources | ssh -o BatchMode=yes "$LINUX_HOST" "mkdir -p client-flutter && cd client-flutter && rm -rf lib && tar -xzf - && $LINUX_WRAP sh -c 'flutter pub get && flutter build linux --release $defines'"
}

names="mac"
build_mac > "$logs/mac.log" 2>&1 & pids="$!"
if [ -n "${WIN_HOST:-}" ]; then build_windows > "$logs/windows.log" 2>&1 & pids="$pids $!"; names="$names windows"; fi
if [ -n "${LINUX_HOST:-}" ]; then build_linux > "$logs/linux.log" 2>&1 & pids="$pids $!"; names="$names linux"; fi

failed=0
set -- $names
for pid in $pids; do
  if wait "$pid"; then echo "$1: собрано"; else echo "$1: ОШИБКА"; tail -20 "$logs/$1.log"; failed=1; fi
  shift
done
echo "журналы: $logs"
exit $failed
