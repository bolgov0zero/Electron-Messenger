#!/usr/bin/env bash
#
# Выносит секрет подписи токенов из файла службы. Файл службы читает любой локальный пользователь, а `systemctl show`
# показывает Environment= и без него; из EnvironmentFile наружу видно только путь. Сам секрет не меняется —
# входы пользователей сохраняются. Повторный запуск ничего не делает. Запускают install.sh и update.sh.
set -euo pipefail

SERVICE="${ELECTRON_SERVICE:-electron}"
UNIT="${ELECTRON_UNIT_FILE:-/etc/systemd/system/$SERVICE.service}"
CONF_DIR="${ELECTRON_CONF_DIR:-/etc/electron}"

[ -f "$UNIT" ] || exit 0

# Данные сервера (база с паролями и ключами, копии, вложения) читает только служба: права снимаются с самих
# файлов и папок сервера, а не с папки целиком — в ней может лежать чужое
DB_PATH="$(grep '^Environment=DB_PATH=' "$UNIT" | head -1 | cut -d= -f3- || true)"
if [ -n "$DB_PATH" ] && [ -f "$DB_PATH" ]; then
  DB_DIR="$(dirname "$DB_PATH")"
  chmod go-rwx "$DB_PATH" 2>/dev/null || true
  for f in "$DB_PATH-wal" "$DB_PATH-shm" "$DB_DIR/backups" "$DB_DIR/files" "$DB_DIR/avatar" "$DB_DIR/linkprev" "$DB_DIR/monitor-history.json" "$DB_DIR/update-status.log"; do
    [ -e "$f" ] && chmod go-rwx "$f" 2>/dev/null || true
  done
fi

changed=0
# Всё, что служба создаёт впредь (копии, вложения), тоже закрыто от остальных
if grep -q '^\[Service\]' "$UNIT" && ! grep -q '^UMask=' "$UNIT"; then
  tmp="$(mktemp)"
  awk '{ print } /^\[Service\]/ { print "UMask=0077" }' "$UNIT" > "$tmp"
  cat "$tmp" > "$UNIT"; rm -f "$tmp"; changed=1
fi
if ! grep -q '^Environment=JWT_SECRET=' "$UNIT"; then
  [ "$changed" = 1 ] && systemctl daemon-reload
  exit 0
fi

mkdir -p "$CONF_DIR"
chmod 700 "$CONF_DIR"
( umask 077; grep '^Environment=JWT_SECRET=' "$UNIT" | head -1 | sed 's/^Environment=//' > "$CONF_DIR/jwt.env" )
chmod 600 "$CONF_DIR/jwt.env"

tmp="$(mktemp)"
awk -v line="EnvironmentFile=$CONF_DIR/jwt.env" '/^Environment=JWT_SECRET=/ { print line; next } { print }' "$UNIT" > "$tmp"
cat "$tmp" > "$UNIT"   # права и владелец файла службы остаются прежними
rm -f "$tmp"
systemctl daemon-reload
echo "[secure] секрет подписи токенов вынесен в $CONF_DIR/jwt.env"
