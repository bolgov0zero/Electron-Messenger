#!/bin/sh
# Пакет deb — замена клиента на Electron: то же имя пакета electron, та же папка /opt/Electron и файл electron,
# поэтому «apt-get install» из обновления прежнего клиента ставит новый поверх, а сам клиент перезапускается.
#   installer/linux.sh 4.0.0     (на Linux, из client-flutter; SMOKE=1 — с проверочным режимом)
# Пакет для людей собирает installer/linux-container.sh: он запускает этот сценарий в Debian 12.
set -eu
version=${1:?нужна версия}
cd "$(dirname "$0")/.."
defines="--build-name=$version --dart-define=VERSION=$version --dart-define=REPLACES_ELECTRON=true"
[ -n "${SMOKE:-}" ] && defines="$defines --dart-define=SMOKE=true"
[ -n "${BETA:-}" ] && defines="$defines --dart-define=BETA=true"
flutter pub get
# shellcheck disable=SC2086
flutter build linux --release $defines

stage=build/installer/deb
rm -rf "$stage"
mkdir -p "$stage/DEBIAN" "$stage/opt/Electron" "$stage/usr/share/applications" "$stage/usr/share/doc/electron"
cp -a build/linux/x64/release/bundle/. "$stage/opt/Electron/"
mv "$stage/opt/Electron/electron_messenger" "$stage/opt/Electron/electron"
for s in 16 32 48 64 128 256 512; do
  mkdir -p "$stage/usr/share/icons/hicolor/${s}x$s/apps"
  cp "installer/icons/$s.png" "$stage/usr/share/icons/hicolor/${s}x$s/apps/electron.png"
done

# Самая старая система — Debian 12 (glibc 2.36): пакет, которому нужно больше, не выпускаем
need=$(find "$stage/opt/Electron" -type f \( -name '*.so*' -o -name electron \) -exec objdump -T {} + 2>/dev/null | grep -o 'GLIBC_2\.[0-9]*' | sort -Vu | tail -1)
if [ "$(printf '%s\nGLIBC_2.36\n' "$need" | sort -V | tail -1)" != GLIBC_2.36 ]; then
  echo "ОШИБКА: пакет требует $need — собирайте через installer/linux-container.sh"; exit 1
fi

cat > "$stage/usr/share/applications/electron.desktop" <<DESKTOP
[Desktop Entry]
Name=Electron
Comment=Corporate Chat Client
Exec=/opt/Electron/electron %U
Icon=electron
Terminal=false
Type=Application
Categories=Network;
MimeType=x-scheme-handler/electron-messenger;
StartupWMClass=com.corpchat.electron_messenger
DESKTOP

# ffmpeg и parecord нужны для записи голосовых, libmpv — для воспроизведения, appindicator — для значка в трее
cat > "$stage/DEBIAN/control" <<CONTROL
Package: electron
Version: $version
Architecture: amd64
Maintainer: bolgov0zero
Installed-Size: $(du -sk "$stage/opt" "$stage/usr" | awk '{ s += $1 } END { print s }')
Depends: libc6 (>= 2.36), libgtk-3-0t64 | libgtk-3-0, libglib2.0-0t64 | libglib2.0-0, libcairo2, libepoxy0, libfontconfig1, libgbm1, libdrm2, libpulse0, libmpv2, libayatana-appindicator3-1, libwayland-client0, libwayland-egl1, libx11-6, libxcomposite1, libxdamage1, libxext6, libxfixes3, libxrandr2, xdg-utils
Recommends: ffmpeg, pulseaudio-utils, libenchant-2-2, hunspell-ru, hunspell-en-us
Section: net
Priority: optional
Homepage: https://github.com/bolgov0zero/Electron-Messenger
Description: Corporate Chat Client
CONTROL

cat > "$stage/DEBIAN/postinst" <<'POSTINST'
#!/bin/sh
set -e
if command -v update-alternatives >/dev/null 2>&1; then
  update-alternatives --install /usr/bin/electron electron /opt/Electron/electron 100 || ln -sf /opt/Electron/electron /usr/bin/electron
else
  ln -sf /opt/Electron/electron /usr/bin/electron
fi
command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database /usr/share/applications || true
POSTINST
cat > "$stage/DEBIAN/postrm" <<'POSTRM'
#!/bin/sh
set -e
if [ "$1" = remove ] || [ "$1" = purge ]; then
  if command -v update-alternatives >/dev/null 2>&1; then
    update-alternatives --remove electron /opt/Electron/electron || true
  else
    rm -f /usr/bin/electron
  fi
fi
POSTRM

chmod -R u=rwX,go=rX "$stage"
chmod 755 "$stage/DEBIAN/postinst" "$stage/DEBIAN/postrm"
out="build/installer/electron_${version}_amd64.deb"
dpkg-deb --root-owner-group -Zxz --build "$stage" "$out" >/dev/null
echo "пакет: $PWD/$out"
