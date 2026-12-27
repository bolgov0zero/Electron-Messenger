#!/bin/bash
# Выпуск беты: три установщика, ветка beta и pre-release на GitHub.
#   WIN_HOST=… LINUX_HOST=… tool/release_beta.sh 3.99.1 описание.md      (переменные — как у tool/package.sh)
# Тег всегда b<версия>: по нему клиент на канале беты находит релиз. Теги c* и v* запустили бы на GitHub
# сборку прежнего клиента и обычный релиз, который встал бы всем.
set -eu
version=${1:?нужна версия, например 3.99.1}
notes=${2:?нужен файл с описанием релиза}
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "версия — три числа через точку"; exit 1; }
[ -f "$notes" ] || { echo "нет файла $notes"; exit 1; }
notes=$(cd "$(dirname "$notes")" && pwd)/$(basename "$notes")
cd "$(dirname "$0")/.."
: "${WIN_HOST:?нужна машина Windows}" "${LINUX_HOST:?нужна машина Linux}"
git diff --quiet HEAD -- . || { echo "сначала закоммитьте изменения"; exit 1; }
if gh release view "b$version" >/dev/null 2>&1; then echo "релиз b$version уже есть"; exit 1; fi

BETA=1 tool/package.sh "$version"
git push origin HEAD:beta
gh release create "b$version" --prerelease --target "$(git rev-parse HEAD)" --title "Бета $version" --notes-file "$notes" \
  "dist/Electron-$version.dmg" "dist/Electron-Setup-$version.exe" "dist/electron_${version}_amd64.deb"
