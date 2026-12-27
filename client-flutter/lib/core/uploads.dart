// Вложения, приложенные к ещё не отправленному сообщению (uploadFile и renderAttStrip в app.js).
// Список один на учётную запись и переживает переход в другой чат, как в нынешнем клиенте.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

import 'api.dart';

const maxAttach = 10;
/// Предел файла в секретном чате: он шифруется целиком на этом компьютере.
const secretMaxMb = 50;

typedef SealFile = Future<({Uint8List data, String fiv})?> Function(Uint8List bytes);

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
  Upload(this.id, this.source, {this.secret = false}) : wire = source;

  final int id;
  /// Что приложили; у переделанного видео — уже готовый файл с расширением .mp4.
  UploadSource source;
  /// Временная папка переделанного видео.
  Directory? temporary;
  /// Файл секретного чата: на сервер уходит [wire] — зашифрованное содержимое.
  final bool secret;
  UploadSource wire;
  String? fiv;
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

/// Переделка видео перед загрузкой (video_prep.dart).
typedef PrepareVideo = Future<({String path, Directory folder})?> Function(String path,
    {required void Function(int percent) progress, required Future<void> cancelled});

class Uploads extends ChangeNotifier {
  Uploads({required this.request, required this.endpoint, required this.token, this.prepare, http.Client Function()? client})
      : _client = client ?? http.Client.new;

  /// null — видео уходит как есть.
  final PrepareVideo? prepare;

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

  /// Секретный чат, ключом которого зашифрованы приложенные файлы; null — обычные вложения.
  int? sealedFor;

  /// Один файл секретного чата: без списка разрешённых расширений, сервер получает только шифротекст.
  Future<void> addSecret(int chatId, List<UploadSource> files, SealFile seal, void Function(String text) complain) async {
    if (sealedFor != chatId) clear();
    var chosen = files.where((f) => f.length != null).toList();
    if (chosen.length > 1 || items.isNotEmpty) {
      if (chosen.isNotEmpty) complain('В секретном чате прикрепляется по одному файлу');
      chosen = items.isNotEmpty ? [] : chosen.take(1).toList();
    }
    if (chosen.isEmpty) return;
    final source = chosen.single;
    if (source.length! > secretMaxMb * 1024 * 1024) return complain('Файл слишком большой (макс. $secretMaxMb МБ)');
    final upload = Upload(++_next, source, secret: true);
    sealedFor = chatId;
    items.add(upload);
    notifyListeners();
    try {
      if (!await _prepareVideo(upload)) return;
      if (upload.source.length! > secretMaxMb * 1024 * 1024) {
        complain('Файл слишком большой (макс. $secretMaxMb МБ)');
        return remove(upload.id);
      }
      final bytes = await upload.source.open().fold(BytesBuilder(copy: false), (b, chunk) => b..add(chunk));
      final sealed = await seal(bytes.takeBytes());
      if (upload._dead) return; // отменили, пока шифровали
      if (sealed == null) {
        complain('Чат не расшифрован на этом устройстве');
        return remove(upload.id);
      }
      upload
        ..wire = UploadSource('enc.bin', bytes: sealed.data)
        ..fiv = sealed.fiv;
      await _send(upload, complain);
    } on FileSystemException {
      complain('Не удалось прочитать файл');
      remove(upload.id);
    }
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
    if (sealedFor != null) clear();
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
      // Размер видео проверяется после переделки: она может уложить ролик в предел
      final video = mime.startsWith('video/');
      if (!video && source.length! > rule.maxMb * 1024 * 1024) {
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
      unawaited(video ? _sendVideo(upload, rule.maxMb, complain) : _send(upload, complain));
    }
  }

  Future<void> _sendVideo(Upload upload, int maxMb, void Function(String text) complain) async {
    if (!await _prepareVideo(upload)) return;
    if (upload.source.length == null || upload.source.length! > maxMb * 1024 * 1024) {
      complain('Файл слишком большой (макс. $maxMb МБ)');
      return remove(upload.id);
    }
    await _send(upload, complain);
  }

  // false — пока переделывали, вложение убрали
  Future<bool> _prepareVideo(Upload upload) async {
    final path = upload.source.path;
    if (prepare == null || path == null || !upload.source.mime.startsWith('video/')) return !upload._dead;
    final ready = await prepare!(path, cancelled: upload._abort.future, progress: (percent) {
      if (upload._dead || percent == upload.percent) return;
      upload.percent = percent;
      notifyListeners();
    });
    if (ready != null) {
      upload.temporary = ready.folder;
      if (upload._dead) {
        _forgetTemporary(upload);
        return false;
      }
      final name = upload.name.contains('.') ? upload.name.substring(0, upload.name.lastIndexOf('.')) : upload.name;
      upload.source = upload.wire = UploadSource('$name.mp4', path: ready.path);
    }
    upload.percent = 0;
    return !upload._dead;
  }

  void _forgetTemporary(Upload upload) {
    final folder = upload.temporary;
    upload.temporary = null;
    if (folder != null) unawaited(folder.delete(recursive: true).then((_) {}, onError: (_) {}));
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
    final url = endpoint(upload.secret ? '/upload?enc=1' : '/upload');
    final client = _client();
    void fail(String text) {
      if (upload._dead) return;
      complain(text);
      remove(upload.id);
    }

    try {
      if (url == null) return fail('Ошибка загрузки');
      final total = upload.wire.length;
      if (total == null) return fail('Ошибка загрузки');
      var sent = 0;
      final body = upload.wire.open().map((chunk) {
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
        ..files.add(http.MultipartFile('file', body, total, filename: upload.wire.name, contentType: MediaType.parse(upload.wire.mime)));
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
        ..data = upload.secret ? {...data, 'enc': 1, 'fiv': upload.fiv, 'name': upload.name, 'mime': upload.source.mime, 'size': upload.source.length} : data
        ..state = UploadState.done;
      _forgetTemporary(upload);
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
    _forgetTemporary(upload);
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
    if (items.isEmpty) sealedFor = null;
    notifyListeners();
  }

  /// [sent] — файлы уже принадлежат сообщению, с сервера их не трогаем.
  void clear({bool sent = false}) {
    if (items.isEmpty) return;
    for (final upload in items) {
      _drop(upload, keepFile: sent);
    }
    items.clear();
    sealedFor = null;
    notifyListeners();
  }

  /// Выход из учётной записи: всё остановить, ничего не запрашивать.
  void forget() {
    for (final upload in items) {
      _drop(upload, keepFile: true);
    }
    items.clear();
    sealedFor = null;
    _loaded = false;
    notifyListeners();
  }
}
