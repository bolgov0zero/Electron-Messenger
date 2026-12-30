По умолчанию сервер хранит данные в SQLite: ничего настраивать не нужно. Для больших серверов (миллионы сообщений, много людей одновременно) можно перейти на PostgreSQL 14 или новее на том же сервере. Поиск на PostgreSQL понимает русские окончания.

## Установить PostgreSQL на работающий сервер

Кнопкой «Установить PostgreSQL» в админке или из консоли:

```bash
sudo bash /opt/electron-messenger/server/install.sh --postgres-only
```

## Перенос

Если готовите базу сами, создайте пустую в UTF-8:

```sql
CREATE ROLE electron LOGIN PASSWORD '…';
CREATE DATABASE electron OWNER electron TEMPLATE template0 ENCODING 'UTF8' LC_COLLATE 'C.UTF-8' LC_CTYPE 'C.UTF-8';
```

Затем в админке «Настройки → База данных»: укажите подключение, «Проверить соединение», «Перенести». На время переноса запись останавливается, копия SQLite сохраняется в резервных копиях, после переноса сервер перезапускается. Любая ошибка отменяет перенос, и сервер остаётся на SQLite.

## Из консоли

```bash
electron db status
```

```bash
electron db test postgres://electron:пароль@127.0.0.1:5432/electron
```

```bash
electron db migrate postgres://electron:пароль@127.0.0.1:5432/electron
```

Аварийный возврат на SQLite (записанное в PostgreSQL не переносится):

```bash
electron db sqlite
```
