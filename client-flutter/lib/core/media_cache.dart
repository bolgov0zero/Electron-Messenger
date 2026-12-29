// Кэш медиа на диске: фото, превью, видео, GIF, голосовые и аватарки, чтобы не скачивать их заново.
// Один на приложение; файлы секретных чатов сюда не попадают. При переполнении уходит то, что дольше всего не открывали.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

enum MediaKind { photo, video, gif, audio, other }

/// Очередь на вытеснение: сначала картинки из панели GIF, в последнюю очередь мелочь — аватарки и превью.
enum MediaTier { passing, normal, small }

/// Что на диске сейчас. Без папки (тесты) всё просто скачивается.
var media = MediaCache(null);

class _Entry {
  _Entry(this.url, this.file, this.kind, this.tier, this.size, this.used);

  final String url, file;
  final MediaKind kind;
  final MediaTier tier;
  final int size;
  /// Когда открывали в последний раз, микросекунды.
  int used;

  Map<String, dynamic> toJson() => {'url': url, 'file': file, 'kind': kind.name, 'tier': tier.name, 'size': size, 'used': used};
}

class MediaCache extends ChangeNotifier {
  MediaCache(this.dir, {http.Client Function()? client, this.stall = const Duration(seconds: 30)}) : client = client ?? http.Client.new {
    _load();
  }

  static const limits = [500 * 1024 * 1024, 1024 * 1024 * 1024, 3 * 1024 * 1024 * 1024];
  static const defaultLimit = 1024 * 1024 * 1024;

  final Directory? dir;
  final http.Client Function() client;
  final Duration stall;

  var _limit = defaultLimit;
  final _entries = <String, _Entry>{};
  final _loading = <String, Future<Uint8List>>{};
  Timer? _write;

  /// Растёт при очистке: то, что качалось в этот момент, на диск не ложится.
  int get generation => _generation;
  var _generation = 0;

  int get limit => _limit;

  set limit(int value) {
    _limit = value;
    _evict();
    _changed();
  }

  int get total => _entries.values.fold(0, (n, e) => n + e.size);

  /// Сколько занимает вид: [files] — без мелочи (превью, аватарок), [small] — только она.
  ({int files, int small, int bytes}) stats(MediaKind kind) {
    var files = 0, small = 0, bytes = 0;
    for (final e in _entries.values.where((e) => e.kind == kind)) {
      e.tier == MediaTier.small ? small++ : files++;
      bytes += e.size;
    }
    return (files: files, small: small, bytes: bytes);
  }

  String pathFor(Uri url) {
    final last = url.pathSegments.isEmpty ? '' : url.pathSegments.last;
    final dot = last.lastIndexOf('.');
    final extension = dot < 0 ? '' : last.substring(dot).toLowerCase().replaceAll(RegExp(r'[^a-z0-9.]'), '');
    return '${dir!.path}${Platform.pathSeparator}${sha256.convert(utf8.encode('$url'))}${extension.length > 8 ? '' : extension}';
  }

  /// Файл из кэша; null — его там нет.
  File? cached(Uri url) {
    final entry = _entries['$url'];
    if (entry == null) return null;
    final file = File(entry.file);
    if (!file.existsSync()) {
      _entries.remove('$url');
      _changed();
      return null;
    }
    entry.used = DateTime.now().microsecondsSinceEpoch;
    _saveSoon();
    return file;
  }

  /// Содержимое картинки: с диска, а если его там нет — с сервера, заодно сохранив. [from] — качать по другому
  /// адресу, а помнить всё равно под [url].
  Future<Uint8List> bytes(Uri url, MediaKind kind, [MediaTier tier = MediaTier.normal, Uri? from]) {
    final file = cached(url);
    if (file != null) return file.readAsBytes();
    final source = from ?? url;
    return _loading['$source'] ??= _download(url, source, kind, tier).whenComplete(() {
      _loading.remove('$source');
    });
  }

  Future<Uint8List> _download(Uri url, Uri source, MediaKind kind, MediaTier tier) async {
    final started = _generation;
    final connection = client();
    try {
      final response = await connection.get(source).timeout(stall);
      if (response.statusCode != 200) throw HttpException('ответ ${response.statusCode}', uri: url);
      final bytes = response.bodyBytes;
      if (dir != null && bytes.isNotEmpty && bytes.length <= _limit && started == _generation) {
        try {
          await dir!.create(recursive: true);
          final path = pathFor(url);
          final part = File('$path.part');
          await part.writeAsBytes(bytes);
          await part.rename(path);
          adopt(url, path, kind, tier, bytes.length, started);
        } on FileSystemException {
          // диск недоступен — картинка всё равно показывается
        }
      }
      return bytes;
    } finally {
      connection.close();
    }
  }

  /// Учесть уже записанный файл. false — пока качали, кэш очистили, или файл больше всего предела.
  bool adopt(Uri url, String path, MediaKind kind, MediaTier tier, int size, int started) {
    if (started != _generation || size > _limit) return false;
    _entries['$url'] = _Entry('$url', path, kind, tier, size, DateTime.now().microsecondsSinceEpoch);
    _evict();
    _changed();
    return true;
  }

  void _evict() {
    var sum = total;
    if (sum <= _limit) return;
    final order = _entries.values.toList()..sort((a, b) => a.tier != b.tier ? a.tier.index - b.tier.index : a.used - b.used);
    for (final entry in order) {
      if (sum <= _limit) break;
      sum -= entry.size;
      _drop(entry);
    }
  }

  void _drop(_Entry entry) {
    _entries.remove(entry.url);
    try {
      File(entry.file).deleteSync();
    } on FileSystemException {
      // занят проигрывателем — уберётся при следующем запуске
    }
  }

  /// Очистить всё или один вид.
  void clear([MediaKind? kind]) {
    _generation++;
    for (final entry in [..._entries.values]) {
      if (kind == null || entry.kind == kind) _drop(entry);
    }
    _changed();
  }

  /// Выход из учётной записи: убрать всё, что скачано с этого сервера.
  void forgetServer(Uri server) {
    _generation++;
    for (final entry in [..._entries.values]) {
      if (Uri.tryParse(entry.url)?.authority == server.authority) _drop(entry);
    }
    _changed();
  }

  void _changed() {
    _saveSoon();
    notifyListeners();
  }

  File get _index => File('${dir!.path}${Platform.pathSeparator}index.json');

  void _load() {
    final folder = dir;
    if (folder == null) return;
    try {
      final json = jsonDecode(_index.readAsStringSync()) as Map<String, dynamic>;
      _limit = (json['limit'] as num?)?.toInt() ?? defaultLimit;
      for (final x in (json['files'] as List).cast<Map<String, dynamic>>()) {
        final entry = _Entry(x['url'] as String, x['file'] as String, MediaKind.values.byName(x['kind'] as String), MediaTier.values.byName(x['tier'] as String),
            x['size'] as int, x['used'] as int);
        final file = File(entry.file);
        if (file.existsSync() && file.lengthSync() == entry.size) _entries[entry.url] = entry;
      }
    } catch (_) {
      // описи ещё нет или она испорчена
    }
    // Недокачанное и то, чего нет в описи, не занимает место впустую
    try {
      if (!folder.existsSync()) return;
      final known = {for (final e in _entries.values) File(e.file).uri.pathSegments.last, 'index.json'};
      for (final file in folder.listSync().whereType<File>()) {
        if (!known.contains(file.uri.pathSegments.last)) file.deleteSync();
      }
    } on FileSystemException {
      // уберётся в другой раз
    }
  }

  // Открытий много (прокрутка ленты): опись пишется не чаще раза в несколько секунд
  void _saveSoon() {
    if (dir != null) _write ??= Timer(const Duration(seconds: 3), flush);
  }

  /// Записать опись сейчас.
  void flush() {
    _write?.cancel();
    _write = null;
    if (dir == null) return;
    try {
      dir!.createSync(recursive: true);
      final temp = File('${_index.path}.tmp')..writeAsStringSync(jsonEncode({'limit': _limit, 'files': [for (final e in _entries.values) e.toJson()]}));
      temp.renameSync(_index.path);
    } on FileSystemException {
      // кэш не обязателен
    }
  }
}
