// Чтение localStorage прежнего клиента: это база LevelDB, которую ведёт Chromium (папка «Local Storage/leveldb»).
// Нужно один раз, при переходе: там лежат настройки, которых нет в файлах клиента. Базу не меняем.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Значения localStorage страницы из файла (origin «file://»). Пусто, если базы нет; повреждённые куски пропускаются.
Map<String, String> readLocalStorage(Directory dir, {void Function(String message)? log}) {
  if (!dir.existsSync()) return {};
  // Ключ → самая новая запись: порядок задаёт номер записи, а не файл
  final latest = <String, ({int sequence, Uint8List? value})>{};
  void put(Uint8List key, Uint8List? value, int sequence) {
    final name = latin1.decode(key);
    final found = latest[name];
    if (found == null || found.sequence <= sequence) latest[name] = (sequence: sequence, value: value);
  }

  for (final file in dir.listSync().whereType<File>()) {
    final path = file.path.toLowerCase();
    try {
      if (path.endsWith('.log')) {
        _readLog(file.readAsBytesSync(), put);
      } else if (path.endsWith('.ldb') || path.endsWith('.sst')) {
        _readTable(file.readAsBytesSync(), put);
      }
    } catch (e) {
      log?.call('перенос из Electron: настройки: файл не прочитан ($e)');
    }
  }

  const prefix = '_file://\u0000';
  final out = <String, String>{};
  for (final entry in latest.entries) {
    final value = entry.value.value;
    if (value == null || !entry.key.startsWith(prefix)) continue;
    out[_text(latin1.encode(entry.key.substring(prefix.length)))] = _text(value);
  }
  return out;
}

// Строки Chromium: первый байт 0 — дальше UTF-16, 1 — по байту на знак
String _text(List<int> bytes) {
  if (bytes.isEmpty) return '';
  if (bytes.first != 0) return latin1.decode(bytes.sublist(1));
  return String.fromCharCodes([for (var i = 1; i + 1 < bytes.length; i += 2) bytes[i] | (bytes[i + 1] << 8)]);
}

typedef _Put = void Function(Uint8List key, Uint8List? value, int sequence);

class _Reader {
  _Reader(this.data, [this.at = 0]);

  final Uint8List data;
  int at;

  bool get done => at >= data.length;

  int varint() {
    var result = 0, shift = 0;
    while (true) {
      final byte = data[at++];
      result |= (byte & 0x7f) << shift;
      if (byte < 0x80) return result;
      shift += 7;
    }
  }

  Uint8List take(int count) {
    final out = Uint8List.sublistView(data, at, at + count);
    at += count;
    return out;
  }

  int fixed(int bytes) {
    var result = 0;
    for (var i = 0; i < bytes; i++) {
      result |= data[at++] << (8 * i);
    }
    return result;
  }
}

// Журнал: блоки по 32 КБ, в них куски записей; запись — пачка «положить» и «удалить»
void _readLog(Uint8List data, _Put put) {
  const block = 32768, header = 7;
  final record = BytesBuilder();
  var at = 0;
  while (at + header <= data.length) {
    final left = block - at % block;
    if (left < header) {
      at += left;
      continue;
    }
    final length = data[at + 4] | (data[at + 5] << 8), type = data[at + 6];
    at += header;
    if (type == 0 || at + length > data.length) break; // недописанный хвост
    if (type == 1 || type == 2) record.clear();
    record.add(Uint8List.sublistView(data, at, at + length));
    at += length;
    if (type != 1 && type != 4) continue;
    final batch = _Reader(record.takeBytes());
    var sequence = batch.fixed(8);
    final count = batch.fixed(4);
    for (var i = 0; i < count && !batch.done; i++, sequence++) {
      final kind = batch.data[batch.at++];
      final key = batch.take(batch.varint());
      put(key, kind == 1 ? batch.take(batch.varint()) : null, sequence);
    }
  }
}

// Таблица: в конце — где лежит указатель, указатель перечисляет блоки с записями
void _readTable(Uint8List data, _Put put) {
  if (data.length < 48) return;
  final footer = _Reader(data, data.length - 48);
  footer.varint();
  footer.varint();
  final indexAt = footer.varint(), indexSize = footer.varint();
  for (final pointer in _entries(_block(data, indexAt, indexSize))) {
    final handle = _Reader(pointer.value);
    final offset = handle.varint(), size = handle.varint();
    for (final entry in _entries(_block(data, offset, size))) {
      if (entry.key.length < 8) continue;
      final tail = _Reader(entry.key, entry.key.length - 8).fixed(8);
      put(Uint8List.sublistView(entry.key, 0, entry.key.length - 8), tail & 0xff == 1 ? entry.value : null, tail >> 8);
    }
  }
}

Uint8List _block(Uint8List data, int offset, int size) {
  final body = Uint8List.sublistView(data, offset, offset + size);
  return switch (data[offset + size]) {
    0 => body,
    1 => _unsnappy(body),
    final other => throw FormatException('неизвестное сжатие $other'),
  };
}

Iterable<({Uint8List key, Uint8List value})> _entries(Uint8List block) sync* {
  final restarts = _Reader(block, block.length - 4).fixed(4);
  final end = block.length - 4 - 4 * restarts;
  final reader = _Reader(block);
  var key = Uint8List(0);
  while (reader.at < end) {
    final shared = reader.varint(), own = reader.varint(), length = reader.varint();
    key = Uint8List(shared + own)
      ..setRange(0, shared, key)
      ..setRange(shared, shared + own, reader.take(own));
    yield (key: key, value: reader.take(length));
  }
}

// Snappy: куски «как есть» и повторы уже распакованного
Uint8List _unsnappy(Uint8List packed) {
  final input = _Reader(packed);
  final out = Uint8List(input.varint());
  var at = 0;
  while (!input.done) {
    final tag = input.data[input.at++];
    if (tag & 3 == 0) {
      var length = tag >> 2;
      if (length >= 60) length = input.fixed(length - 59);
      length++;
      out.setRange(at, at + length, input.take(length));
      at += length;
      continue;
    }
    final int length, back;
    if (tag & 3 == 1) {
      length = ((tag >> 2) & 7) + 4;
      back = ((tag >> 5) << 8) | input.data[input.at++];
    } else {
      length = (tag >> 2) + 1;
      back = input.fixed(tag & 3 == 2 ? 2 : 4);
    }
    // По байту: повтор может заходить на то, что сам и пишет
    for (var i = 0; i < length; i++, at++) {
      out[at] = out[at - back];
    }
  }
  return out;
}
