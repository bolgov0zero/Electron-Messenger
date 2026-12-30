Нужен сервер на Linux с доступом root: Debian 11 и новее, Ubuntu 20.04 и новее, RHEL и Rocky Linux 9 и новее или Arch Linux. Свободного места не меньше 1 ГБ.

## Установка

Скачайте проект на сервер:

```bash
git clone https://github.com/bolgov0zero/Electron-Messenger.git /opt/electron-messenger
```

Запустите установщик:

```bash
sudo bash /opt/electron-messenger/server/install.sh
```

На чистом сервере установщик сначала спросит, какую базу данных использовать: SQLite (по умолчанию) или PostgreSQL, затем порт (по умолчанию 3000) и проверит, что он свободен. Оба ответа можно задать заранее: `sudo DB=postgres PORT=8443 bash install.sh`.

## Что делает установщик

- Ставит Node.js 24, если его нет или стоит более старый (на системах с компилятором старее g++ 10, например Ubuntu 20.04, ставится Node.js 22).
- Ставит зависимости и ffmpeg для превью и перекодирования видео.
- Создаёт папку данных `electron_db` рядом с папкой `server`, а для PostgreSQL ставит пакет, пользователя и базу.
- Создаёт и запускает службу systemd `electron` и регистрирует команду `electron`.

Подробный вывод пишется в журнал `/var/log/electron-install.log`. На последнем экране установщик показывает пароль администратора.

## Адреса после установки

| Адрес | Что там |
|---|---|
| `/chat` | Веб-версия |
| `/m` | Мобильная версия |
| `/admin` | Панель администратора |

## Открыть порт

Если на сервере включён файрвол, откройте порт. Ubuntu и Debian:

```bash
sudo ufw allow 3000/tcp
```

RHEL и Rocky:

```bash
sudo firewall-cmd --permanent --add-port=3000/tcp && sudo firewall-cmd --reload
```

Дальше настройте [HTTPS](https.md) и пройдите [первые шаги](first-steps.md).
