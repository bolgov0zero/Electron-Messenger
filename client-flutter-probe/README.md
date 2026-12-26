# client-flutter-probe — прототип этапа 0

Черновой код для проверок «работает или нет» из [плана миграции](../docs/FLUTTER_MIGRATION_PLAN.md). Это не основа будущего клиента.

## Что нужно

- Flutter 3.50.4 (стоит в `~/development/flutter`, в `PATH` не добавлен), Xcode, CocoaPods
- для звонков — `livekit-server` (`brew install livekit`) и установленные пакеты сервера (`server/node_modules`)

Команды ниже — из корня репозитория.

## Сборка и тесты

```bash
(cd client-flutter-probe && ~/development/flutter/bin/flutter build macos --release)
```

```bash
(cd client-flutter-probe && ~/development/flutter/bin/flutter test)
```

Тесты сверяют шифрование секретных чатов с примерами из нынешнего клиента. Примеры пересоздаются так:

```bash
node client-flutter-probe/tool/make_secret_vectors.mjs
```

## Windows

Flutter не собирает Windows-версию на Mac: нужна машина с Visual Studio Build Tools (C++) и Flutter.

```bash
flutter build windows --release
```

Переменные из таблицы ниже действуют и там. По SSH окна не видны: прототип запускается задачей планировщика в открытом сеансе пользователя.

## Linux

Пакеты для сборки (Ubuntu):

```bash
sudo apt install git curl unzip xz-utils zip clang cmake ninja-build pkg-config g++ libgtk-3-dev liblzma-dev libstdc++-15-dev libpulse-dev libayatana-appindicator3-dev libenchant-2-dev hunspell-ru hunspell-en-us libglu1-mesa
```

```bash
flutter build linux --release
```

Прототип сам запускается через XWayland с `GDK_GL=gles` (см. `linux/runner/main.cc`). `PROBE_SKIA=1` рисует главное окно движком Skia вместо Impeller.

## Шрифты эмодзи

В `assets/fonts` лежат набор COLRv1, распакованный в ttf, и набор OpenType-SVG в woff2. Оба рисуются на macOS и Linux. Windows их не рисует, ему нужен растровый набор в `windows/emoji` (15 МБ, в git не попадает). Он собирается на macOS из `assets/fonts` перед сборкой Windows-версии:

```bash
swiftc -O client-flutter-probe/tool/make_emoji_fonts.swift -o /tmp/emojifonts
```

```bash
/tmp/emojifonts bitmap 96 client-flutter-probe/windows/emoji client-flutter-probe/assets/fonts/noto-emoji-*.ttf
```

Без этих файлов сборка проходит, но эмодзи остаются системными.

## Чтение сохранённого нынешним клиентом (Windows и Linux)

На машине, где клиент на Electron входил под тестовой учётной записью, из папки `client-flutter-probe` (на Windows — в сеансе того же пользователя, не по SSH):

```bash
PROBE_ELECTRON_DATA=<папка профиля> PROBE_SERVER=<адрес сервера> flutter test tool/electron_session_test.dart
```

## Ручная проверка звонка (macOS)

1. Запустить локальный сервер чата и звонков (временная база, выдуманные учётные записи):

```bash
node client-flutter-probe/tool/test_server.mjs
```

2. В браузере открыть http://127.0.0.1:3900/chat и войти как `boris`; пароль в `client-flutter-probe/.testdata/accounts.json`.
3. Открыть прототип. Именно через `open`: при запуске из терминала macOS спросит разрешения для терминала, а не для приложения.

```bash
open client-flutter-probe/build/macos/Build/Products/Release/electron_messenger.app --env PROBE_INDEX=4 --env PROBE_TESTDATA="$PWD/client-flutter-probe/.testdata"
```

4. «Позвонить Борису», в браузере принять. Проверить:

- [ ] звук в обе стороны, нет эха (с колонками и с гарнитурой)
- [ ] камера в обе стороны
- [ ] показ экрана и отдельного окна из прототипа (macOS спросит «Запись экрана»)
- [ ] показ экрана из браузера виден в прототипе

## Переменные для замеров без участия человека

| Переменная | Что делает |
|---|---|
| `PROBE_INDEX` | какую пробу открыть: 0 поле ввода, 1 эмодзи, 2 лента, 3 окна, 4 звонок |
| `PROBE_T0` | время запуска в мс — печатает время до первого кадра |
| `PROBE_SHOT` | путь к PNG: снять окно и выйти |
| `PROBE_AUTO=1` | лента: прокрутить и замерить кадры |
| `PROBE_STEADY=1` | лента: 9 секунд с постоянной скоростью — для сравнения с нынешним клиентом |
| `PROBE_WIDTH` | Linux: ширина окна |
| `PROBE_WINDOW=1` | окна: показать «входящий звонок» |
| `PROBE_CALL=1` | звонок: автопроверки соединения (нужен тестовый сервер) |
| `PROBE_GROUP=1`, `PROBE_NAME` | общий звонок нескольких машин в одной комнате (сервер звонков на `127.0.0.1:7880`) |
| `PROBE_SHARE=1` | в общем звонке сразу показывать экран |
| `PROBE_SHOTS_DIR` | сохранять по два кадра полученного видео |
