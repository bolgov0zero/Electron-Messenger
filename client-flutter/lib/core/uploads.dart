// Вложения, приложенные к ещё не отправленному сообщению (uploadFile и renderAttStrip в app.js).
// Список один на учётную запись и переживает переход в другой чат, как в нынешнем клиенте.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

import 'api.dart';

const maxAttach = 10;

/// Откуда брать файл: с диска или из памяти (вставка из буфера).
class UploadSource {
  UploadSource(this.name, {this.path, this.bytes});

  factory UploadSource.file(String path) => UploadSource(path.split(RegExp(r'[\\/]')).last, path: path);

  final String name;
  final String? path;
  final Uint8List? bytes;

  /// null — это не файл (папка) или его уже нет.
  int? get length {
    if (bytes != null) return bytes!.length;
    try {
      return FileSystemEntity.isFileSync(path!) ? File(path!).lengthSync() : null;
    } on FileSystemException {
      return null;
    }
  }

  Stream<List<int>> open() => bytes != null ? Stream.value(bytes!) : File(path!).openRead();

  String get extension => name.contains('.') ? name.split('.').last.toLowerCase() : name.toLowerCase();

  String get mime => _types[extension] ?? 'application/octet-stream';
}

// По расширению сервер решает, чем считать файл: картинкой, видео или просто файлом
const _types = {
  'jpg': 'image/jpeg', 'jpeg': 'image/jpeg', 'png': 'image/png', 'gif': 'image/gif', 'webp': 'image/webp', 'bmp': 'image/bmp',
  'heic': 'image/heic', 'heif': 'image/heif', 'avif': 'image/avif', 'svg': 'image/svg+xml', 'tif': 'image/tiff', 'tiff': 'image/tiff',
  'mp4': 'video/mp4', 'mov': 'video/quicktime', 'm4v': 'video/x-m4v', 'webm': 'video/webm', 'mkv': 'video/x-matroska', 'avi': 'video/x-msvideo',
  'mp3': 'audio/mpeg', 'ogg': 'audio/ogg', 'wav': 'audio/wav', 'm4a': 'audio/mp4',
  'pdf': 'application/pdf', 'zip': 'application/zip', 'txt': 'text/plain', 'csv': 'text/csv', 'json': 'application/json',
  'doc': 'application/msword', 'docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'xls': 'application/vnd.ms-excel', 'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'ppt': 'application/vnd.ms-powerpoint', 'pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
};

/// Что разрешает сервер (GET /upload/settings).
typedef UploadRule = ({int maxMb, List<String> extensions});

enum UploadState { up, processing, done }

class Upload {
  Upload(this.id, this.source);

  final int id;
  final UploadSource source;
  var state = UploadState.up;
  var percent = 0;

  /// Ответ сервера — то, что уходит в сообщении.
  Map<String, dynamic>? data;
  final _abort = Completer<void>();
  var _dead = false;

  String get name => source.name;
  bool get isImage => source.mime.startsWith('image/');
  String get kind => isImage ? 'Изображение' : (source.mime.startsWith('video/') ? 'Видео' : 'Файл');
}

class Uploads extends ChangeNotifier {
  Uploads({required this.request, required this.endpoint, required this.token, http.Client Function()? client}) : _client = client ?? http.Client.new;

  final Future<ApiResult> Function(String method, String path, [Object? body]) request;
  final Uri? Function(String path) endpoint;
  final String? Function() token;
  final http.Client Function() _client;

  final items = <Upload>[];
  Map<String, UploadRule> _rules = {
    'image': (maxMb: 10, extensions: const ['jpeg', 'jpg', 'png', 'gif', 'webp']),
    'video': (maxMb: 50, extensions: const ['mp4', 'mov', 'webm']),
    'file': (maxMb: 50, extensions: const []),
  };
  var _loaded = false;
  var _next = 0;

  bool get empty => items.isEmpty;
  bool get busy => items.any((a) => a.state != UploadState.done);

  /// Вложение сообщения: первый файл и остальные в `more`; null — пусто или ещё грузится.
  Map<String, dynamic>? get attachment {
    if (items.isEmpty || busy) return null;
    final first = items.first.data!;
    return items.length == 1 ? first : {...first, 'more': [for (final a in items.skip(1)) a.data]};
  }

  /// Заголовок полосы.
  String get title {
    if (items.length == 1) return items.single.kind;
    return items.every((a) => a.isImage) ? '${items.length} изображений' : 'Вложений: ${items.length}';
  }

  Future<void> _load() async {
    if (_loaded) return;
    final r = await request('GET', '/upload/settings');
    if (!r.ok) return;
    _loaded = true;
    UploadRule rule(String key) {
      final map = r.map[key] as Map<String, dynamic>? ?? const {};
      return (maxMb: (map['maxSizeMb'] as num?)?.toInt() ?? _rules[key]!.maxMb, extensions: (map['extensions'] as List?)?.cast<String>() ?? _rules[key]!.extensions);
    }

    _rules = {for (final key in _rules.keys) key: rule(key)};
  }

  /// Приложить файлы. [complain] — сказать пользователю, почему не взяли.
  Future<void> add(List<UploadSource> files, void Function(String text) complain) async {
    await _load();
    var chosen = files.where((f) => f.length != null).toList();
    final room = maxAttach - items.length;
    if (chosen.length > room) {
      complain('Можно прикрепить не больше $maxAttach файлов');
      chosen = chosen.take(room < 0 ? 0 : room).toList();
    }
    for (final source in chosen) {
      final mime = source.mime;
      final rule = _rules[mime.startsWith('image/') ? 'image' : (mime.startsWith('video/') ? 'video' : 'file')]!;
      if (source.length! > rule.maxMb * 1024 * 1024) {
        complain('Файл слишком большой (макс. ${rule.maxMb} МБ)');
        continue;
      }
      if (!rule.extensions.contains(source.extension)) {
        complain('Расширение .${source.extension} не разрешено');
        continue;
      }
      final upload = Upload(++_next, source);
      items.add(upload);
      notifyListeners();
      unawaited(_send(upload, complain));
    }
  }

  /// Загружает запись голоса и возвращает вложение сообщения; при отказе бросает текст для показа.
  Future<Map<String, dynamic>> voice(String path, {required int seconds, required List<int> wave}) async {
    const fail = 'Не удалось отправить голосовое';
    final bytes = await File(path).readAsBytes();
    for (var attempt = 0;; attempt++) {
      final url = endpoint('/upload?voice=1&dur=$seconds');
      if (url == null) throw fail;
      final request0 = http.MultipartRequest('POST', url)
        ..headers['Authorization'] = 'Bearer ${token() ?? ''}'
        ..files.add(http.MultipartFile.fromBytes('file', bytes, filename: 'voice.m4a', contentType: MediaType('audio', 'mp4')));
      final http.Response response;
      final client = _client();
      try {
        response = await http.Response.fromStream(await client.send(request0).timeout(const Duration(seconds: 60)));
      } catch (_) {
        throw fail;
      } finally {
        client.close();
      }
      if (response.statusCode == 401 && attempt == 0) {
        await request('GET', '/auth/me');
        continue;
      }
      Object? data;
      try {
        data = jsonDecode(utf8.decode(response.bodyBytes));
      } catch (_) {}
      if (response.statusCode != 200 || data is! Map || data['url'] is! String) throw (data is Map ? data['error'] as String? : null) ?? fail;
      final server = (data['voice'] as Map?)?['dur'];
      return {
        'url': data['url'],
        'name': 'voice',
        'size': data['size'],
        'mime': data['mime'],
        'voice': {'dur': server is num && server > 0 ? server : seconds, 'wave': wave},
      };
    }
  }

  Future<void> _send(Upload upload, void Function(String text) complain, {bool retried = false}) async {
    final url = endpoint('/upload');
    final client = _client();
    void fail(String text) {
      if (upload._dead) return;
      complain(text);
      remove(upload.id);
    }

    try {
      if (url == null) return fail('Ошибка загрузки');
      final total = upload.source.length;
      if (total == null) return fail('Ошибка загрузки');
      var sent = 0;
      final body = upload.source.open().map((chunk) {
        sent += chunk.length;
        final percent = total == 0 ? 100 : (sent * 100 / total).round();
        if (!upload._dead && percent != upload.percent) {
          upload.percent = percent;
          // Всё отдано, ответа ещё нет: сервер пережимает ролик или делает миниатюру
          if (sent >= total) upload.state = UploadState.processing;
          notifyListeners();
        }
        return chunk;
      });
      final message = http.AbortableMultipartRequest('POST', url, abortTrigger: upload._abort.future)
        ..headers['Authorization'] = 'Bearer ${token()}'
        ..files.add(http.MultipartFile('file', body, total, filename: upload.name, contentType: MediaType.parse(upload.source.mime)));
      final response = await client.send(message);
      final text = await response.stream.bytesToString();
      if (upload._dead) return;
      Object? data;
      try {
        data = jsonDecode(text);
      } on FormatException {
        data = null;
      }
      if (response.statusCode == 401 && !retried) {
        // Токен устарел: обычный запрос обновит его, и загрузим ещё раз
        await request('GET', '/auth/me');
        if (upload._dead) return;
        upload
          ..percent = 0
          ..state = UploadState.up;
        return await _send(upload, complain, retried: true);
      }
      if (response.statusCode < 200 || response.statusCode >= 300 || data is! Map<String, dynamic> || data['url'] is! String) {
        return fail((data is Map ? data['error'] as String? : null) ?? 'Ошибка загрузки');
      }
      upload
        ..data = data
        ..state = UploadState.done;
      notifyListeners();
    } catch (_) {
      fail('Ошибка загрузки');
    } finally {
      client.close();
    }
  }

  // Остановить загрузку; уже загруженный, но не отправленный файл удаляется и с сервера
  void _drop(Upload upload, {bool keepFile = false}) {
    upload._dead = true;
    if (upload.state != UploadState.done) {
      if (!upload._abort.isCompleted) upload._abort.complete();
    } else if (!keepFile && upload.data?['url'] != null) {
      unawaited(request('DELETE', '/upload', {'url': upload.data!['url'], 'thumb': upload.data!['thumb']}));
    }
  }

  void remove(int id) {
    final i = items.indexWhere((a) => a.id == id);
    if (i < 0) return;
    _drop(items.removeAt(i));
    notifyListeners();
  }

  /// [sent] — файлы уже принадлежат сообщению, с сервера их не трогаем.
  void clear({bool sent = false}) {
    if (items.isEmpty) return;
    for (final upload in items) {
      _drop(upload, keepFile: sent);
    }
    items.clear();
    notifyListeners();
  }

  /// Выход из учётной записи: всё остановить, ничего не запрашивать.
  void forget() {
    for (final upload in items) {
      _drop(upload, keepFile: true);
    }
    items.clear();
    _loaded = false;
    notifyListeners();
  }
}
